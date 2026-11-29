#!/usr/bin/env python3
"""Summarise a profiler's output as the small table the performance analysis cites (plan szaghi/BARUCH#5, D3).

Usage: python3 -I scripts/profile/summarise.py --tool TOOL --bytes N [--top K] [--minus BASE] [--meta KEY=VALUE]...
       [--phase LABEL=REGEX]... [--group LABEL=REGEX]... [--count LABEL=CALLER>CALLEE]... [--depth D] INPUT OUTPUT
       python3 -I scripts/profile/summarise.py --tool callers --bytes N [--entry LABEL=REGEX]... INPUT OUTPUT
       python3 -I scripts/profile/summarise.py --tool match --bytes N --label NAME... INPUT... OUTPUT
       python3 -I scripts/profile/summarise.py --tool tree --bytes N --root REGEX [--min PCT] [--levels L] --depth D INPUT
       OUTPUT

Every table has header lines (`# key: value`: the --meta pairs, the tool, the totals and the totals per input byte,
N being the bytes of the input document), then a header row and one row per entry, the top K (default 40) and a row
"other" for the rest. The output depends on the inputs alone, so a second run writes the same bytes. Exit status: 0,
1 when the table does not add up (or nothing was collected), 2 on a usage or format error.

callgrind (`valgrind --tool=callgrind`): one row per function, ranked by exclusive instructions, with the columns

    function  object  exclusive  inclusive  calls  exclusive/byte  inclusive/byte  calls/byte

exclusive: the instructions (Ir) executed in the function itself; inclusive: those and the instructions of the calls
it makes (a self-recursive call counted once; a cycle of mutual recursion counts its members' cost more than once, as
callgrind_annotate --inclusive does); calls: the calls of the function from inside the collected region. The
exclusive column sums to the collected total (checked within 0.1 %).

cachegrind (callgrind with --cache-sim=yes --branch-sim=yes: cachegrind's cache and branch simulation, restricted to
a stage): one row per function, ranked by exclusive instructions, with its data references, first-level data (D1)
misses, last-level (LL) misses (instruction and data), conditional and indirect branches, mispredicted branches and
the rates (D1 and LL misses per data reference, mispredictions per branch, in %).

dhat (`valgrind --tool=dhat`, its JSON): one row per allocation site, the first frame of a stack that is not an
allocator or a compiler runtime (malloc, _gfortran_*, pgf90*, for_*...): the top K sites by bytes allocated and the
top K by blocks, ranked by bytes, with their blocks, bytes, the mean block size, the mean lifetime in instructions,
and the blocks at sites whose mean lifetime is under DHAT's short-lived threshold (`tuth`, 500 instructions). With
--minus BASE (the same run with one repetition less) every count is the difference of the two runs: one repetition
of the stage, its setup cancelled out. With --within REGEX only the blocks allocated with a function matching REGEX
(whole) on their stack count (a stage of a program that runs it once: cmark).

massif (`valgrind --tool=massif`): the peak snapshot (heap bytes, the allocator's extra bytes), and one row per
allocation site of the heap tree at the peak (the first frame that is not an allocator or a runtime), ranked by
bytes; the sites below massif's threshold form one row.

nsys (`nsys profile --sample=cpu`, exported with `nsys export --type sqlite`): one row per function, ranked by the
samples in which it is the innermost frame (self), with its share and the samples holding it anywhere on the stack
(inclusive); with --within SYMBOL only the samples with SYMBOL on their stack count (the stage's procedure: what the
toggle of callgrind does). vtune (`vtune -report hotspots -format csv -csv-delimiter tab`): the same by CPU time,
self only.

phases (`valgrind --tool=callgrind --separate-callers=DEPTH`: every function is profiled separately for each chain of
its callers, DEPTH deep): the stage's instructions attributed to phases. A phase is given by `--phase LABEL=REGEX`,
the regular expression matching (whole) the symbols of its root procedures; the instructions executed in a function
go to the phase of the innermost root on its chain of callers, the function itself included (so a root called from
inside another phase's root counts for its own phase: the buffer of the renderer, called from the walk, is the
buffer). Instructions with no root on their chain are the row `rest` (the stage's procedure itself and what it calls
outside every phase); a chain cut at DEPTH with no root on it is counted apart (`truncated`, to be 0). With
`--group LABEL=REGEX` a row sums the exclusive instructions of the functions whose `SYMBOL [OBJECT]` the expression
matches (searched, not whole: the accessors, the compiler's runtime, libc), whatever their phase; with
`--count LABEL=CALLER>CALLEE` a row counts the calls from a function matching CALLER to one matching CALLEE (whole
symbols). The table:

    kind  name  Ir  share %  Ir/byte  calls  calls/byte  definition

kind `phase` (the phase rows and `rest` add up to the total collected: checked), `group` or `count` (Ir empty, calls
the number of calls).

callers (`valgrind --tool=callgrind`, its call graph): one row per function of the compiled code (a function with a
Fortran source file, --compiled), ranked by the instructions it owns: its exclusive instructions and the inclusive
instructions of its calls of runtime and libc functions (charged), so that a compiled function pays for the
allocations, the copies and the intrinsics it asks for. With `--entry LABEL=REGEX` a column counts its calls of the
runtime entry points the expression matches (whole): the allocations and the copies by caller. The owned
instructions add up to the total collected (checked within 0.1 %: a runtime function calling compiled code would
count twice).

    function  object  exclusive  charged  own  own %  calls  LABEL calls...  own/byte  calls/byte  own/call

tree (the run of phases, `--separate-callers=DEPTH`): the stage's call tree, for an icicle chart. Each function
context's chain of callers, from the stage's procedure (`--root REGEX`, matched whole: the outermost match on the
chain) down to the function, is a path; a path's exclusive instructions add up into every prefix, so that a node's
inclusive instructions are those of its subtree (exact to DEPTH frames: a chain cut there with no root on it is
counted apart, `truncated`, to be 0). The nodes holding at least `--min` % of the stage (default 0.5) and at most
`--levels` deep (default 12) are listed, in depth-first order, the larger child first:

    path  depth  inclusive  exclusive  share %  inclusive/byte

path: the symbols from the root, joined by `;`; exclusive: the instructions of the node's own contexts. The root's
inclusive is the total collected (checked).

match (several callgrind outputs of the same stage and input, one per compiler, each named by --label, the first
the reference): the instructions each procedure owns (as callers counts them) matched by procedure name across the
compilers (gfortran's __MODULE_MOD_PROC[.clone], ifx's MODULE_MP_PROC_ and nvfortran's MODULE_PROC_ reduced to one
key), with the calls, the instructions per call and the calls per input byte of each compiler, and the difference
of each compiler from the reference; the header line `gap` gives each compiler's difference in total and how many
procedures, the largest differences first, explain 80 % of it.
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import sqlite3
import sys
from dataclasses import dataclass, field
from pathlib import Path

COMPRESSED = re.compile(r'^\((\d+)\)(?: (.*))?$')


class FormatError(Exception):
    """The input is not the profiler output the tool expects."""


@dataclass
class Function:
    """One function's costs, by event."""

    name: str
    path: str
    exclusive: list[int] = field(default_factory=list)
    inclusive_calls: list[int] = field(default_factory=list)
    calls: int = 0
    file: str = ''

    @property
    def obj(self) -> str:
        """The basename of the shared object or executable, '?' when unknown."""
        return Path(self.path).name if self.path else '?'


def add(into: list[int], values: list[int]) -> None:
    """Add a cost vector to another, element by element, growing the target as needed."""
    if len(into) < len(values):
        into.extend([0] * (len(values) - len(into)))
    for i, v in enumerate(values):
        into[i] += v


class Names:
    """callgrind's name compression: `(id) name` defines, `(id)` refers back."""

    def __init__(self) -> None:
        self.table: dict[str, str] = {}

    def resolve(self, text: str) -> str:
        m = COMPRESSED.match(text)
        if not m:
            return text
        ident, name = m.group(1), m.group(2)
        if name is not None:
            self.table[ident] = name
            return name
        if ident not in self.table:
            raise FormatError(f'name id ({ident}) used before its definition')
        return self.table[ident]


def costs(line: str, nevents: int) -> list[int]:
    """The event costs of a cost line (its first field is the position, possibly relative)."""
    parts = line.split()
    values = [int(v) for v in parts[1:]]
    if len(values) > nevents:
        raise FormatError(f'cost line with more values than events: {line!r}')
    return values + [0] * (nevents - len(values))


Edges = dict[tuple[tuple[str, str], tuple[str, str]], list[int]]


def read_callgrind(path: Path, edges: Edges | None = None
                   ) -> tuple[list[str], list[int], dict[tuple[str, str], Function]]:
    """Read a callgrind output: the events, the totals and every function's costs.

    With `edges`, also fill it with the calls between functions: (caller, callee) keys ((object, name) each) to the
    calls' inclusive cost, the number of calls appended as a last element.
    """
    files, objs, fns = Names(), Names(), Names()
    events: list[str] = []
    totals: list[int] | None = None
    summary: list[int] | None = None
    functions: dict[tuple[str, str], Function] = {}
    ob = ''
    fl = ''
    current: Function | None = None
    cob: str | None = None
    cfn: str | None = None
    pending_call = 0
    in_call = False
    with path.open(encoding='utf-8', errors='replace') as f:
        for raw in f:
            line = raw.rstrip('\n')
            if not line or line.startswith('#'):
                continue
            head = line[0]
            if head.isdigit() or head in '+-*':
                if not events:
                    raise FormatError('a cost line before the events line')
                values = costs(line, len(events))
                if current is None:
                    raise FormatError('a cost line outside a function')
                if in_call:
                    target = (cob if cob is not None else ob, cfn or '')
                    callee = functions.setdefault(target, Function(target[1], target[0]))
                    callee.calls += pending_call
                    if target != (current.path, current.name):
                        add(current.inclusive_calls, values)
                    if edges is not None:
                        add(edges.setdefault(((current.path, current.name), target), [0] * (len(events) + 1)),
                            values + [0] * (len(events) - len(values)) + [pending_call])
                    in_call = False
                    cob = cfn = None
                else:
                    add(current.exclusive, values)
                continue
            key, _, value = line.partition('=')
            if key == 'ob':
                ob = objs.resolve(value)
            elif key == 'cob':
                cob = objs.resolve(value)
            elif key == 'fl':
                fl = files.resolve(value)
            elif key in ('fi', 'fe', 'cfi', 'cfl'):
                files.resolve(value)
            elif key == 'fn':
                name = fns.resolve(value)
                current = functions.setdefault((ob, name), Function(name, ob))
                if not current.file:
                    current.file = fl
            elif key == 'cfn':
                cfn = fns.resolve(value)
            elif key == 'calls':
                pending_call = int(value.split()[0])
                in_call = True
            elif line.startswith('events:'):
                events = line.split(':', 1)[1].split()
            elif line.startswith('totals:'):
                totals = [int(v) for v in line.split(':', 1)[1].split()]
            elif line.startswith('summary:'):
                summary = [int(v) for v in line.split(':', 1)[1].split()]
    if not events:
        raise FormatError(f'{path}: no events line (not a callgrind output?)')
    total = totals if totals is not None else summary
    if total is None:
        raise FormatError(f'{path}: no totals or summary line')
    for fn in functions.values():
        add(fn.exclusive, [0] * len(events))
        add(fn.inclusive_calls, [0] * len(events))
    return events, total + [0] * (len(events) - len(total)), functions


def per_byte(value: float, nbytes: int) -> str:
    """A count over the input bytes, four significant digits."""
    return f'{value / nbytes:.4g}'


def summarise_callgrind(args: argparse.Namespace) -> int:
    """Write the callgrind summary; return the exit status."""
    events, total, functions = read_callgrind(args.input)
    k = 0  # the first event (Ir by default) ranks and fills the table
    rows = sorted(
        (fn for fn in functions.values() if fn.exclusive[k] or fn.calls),
        key=lambda fn: (-fn.exclusive[k], fn.name, fn.obj),
    )
    top, rest = rows[: args.top], rows[args.top :]
    excl_sum = sum(fn.exclusive[k] for fn in rows)
    nbytes = args.bytes
    lines = [f'# {key}: {value}' for key, value in args.meta]
    lines.append(f'# tool: callgrind, event {events[k]}, top {args.top} functions by exclusive {events[k]}')
    lines.append(f'# total: {total[k]} {events[k]} collected, {per_byte(total[k], nbytes)} per input byte '
                 f'({nbytes} bytes)')
    lines.append('function\tobject\texclusive\tinclusive\tcalls\texclusive/byte\tinclusive/byte\tcalls/byte')
    for fn in top:
        inclusive = fn.exclusive[k] + fn.inclusive_calls[k]
        lines.append('\t'.join((fn.name, fn.obj, str(fn.exclusive[k]), str(inclusive), str(fn.calls),
                                per_byte(fn.exclusive[k], nbytes), per_byte(inclusive, nbytes),
                                per_byte(fn.calls, nbytes))))
    other = sum(fn.exclusive[k] for fn in rest)
    calls = sum(fn.calls for fn in rest)
    lines.append('\t'.join((f'other ({len(rest)} functions)', '-', str(other), '-', str(calls),
                            per_byte(other, nbytes), '-', per_byte(calls, nbytes))))
    args.output.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    gap = abs(excl_sum - total[k]) / total[k] if total[k] else (0.0 if excl_sum == 0 else 1.0)
    print(f'summarise.py: {args.output}: {total[k]} {events[k]} collected, exclusive column {excl_sum} '
          f'({100 * gap:.4f} % off), {len(rows)} functions')
    if total[k] == 0:
        print('summarise.py: nothing collected (does the symbol map resolve?)', file=sys.stderr)
        return 1
    if gap > 1e-3:
        print('summarise.py: the exclusive column does not add up to the total', file=sys.stderr)
        return 1
    return 0

RUNTIME = re.compile(
    r'^(malloc|calloc|realloc|free|memalign|posix_memalign|aligned_alloc|operator new.*|_gfortran_.*|pgf90.*|'
    r'pghpf.*|f90_.*|__fort_.*|fort_.*|for_.*|__intel_.*|_intel_.*|\?\?\?)$'
)
FRAME = re.compile(r'^(?:0x[0-9A-Fa-f]+: )?(?P<fn>.*?) \((?P<where>[^()]*)\)$')


def site_of(frames: list[str]) -> str:
    """The allocation site of a stack (innermost frame first): the first frame neither allocator nor runtime."""
    for frame in frames:
        m = FRAME.match(frame.strip())
        fn, where = (m.group('fn'), m.group('where')) if m else (frame.strip(), '')
        if fn == '[root]' or RUNTIME.match(fn) or where.startswith('in /'):
            continue
        return f'{fn} ({where})' if where else fn
    return '(allocator or runtime only)'


def header(args: argparse.Namespace, tool: str, totals: str) -> list[str]:
    """The header lines of a table."""
    return [f'# {key}: {value}' for key, value in args.meta] + [f'# tool: {tool}', f'# total: {totals}']


def write_table(args: argparse.Namespace, lines: list[str]) -> None:
    args.output.write_text('\n'.join(lines) + '\n', encoding='utf-8')


def summarise_cachegrind(args: argparse.Namespace) -> int:
    """Write the cache and branch simulation summary (callgrind --cache-sim --branch-sim); return the exit status."""
    events, total, functions = read_callgrind(args.input)
    need = ('Ir', 'Dr', 'Dw', 'I1mr', 'D1mr', 'D1mw', 'ILmr', 'DLmr', 'DLmw', 'Bc', 'Bcm', 'Bi', 'Bim')
    missing = [e for e in need if e not in events]
    if missing:
        raise FormatError(f'{args.input}: no event {", ".join(missing)} (run with --cache-sim=yes --branch-sim=yes)')
    ix = {e: events.index(e) for e in need}

    def derived(v: list[int]) -> tuple[int, int, int, int, int, int]:
        refs = v[ix['Dr']] + v[ix['Dw']]
        d1 = v[ix['D1mr']] + v[ix['D1mw']]
        ll = v[ix['ILmr']] + v[ix['DLmr']] + v[ix['DLmw']]
        br = v[ix['Bc']] + v[ix['Bi']]
        bm = v[ix['Bcm']] + v[ix['Bim']]
        return v[ix['Ir']], refs, d1, ll, br, bm

    def pct(a: int, b: int) -> str:
        return f'{100 * a / b:.3g}' if b else '-'

    rows = sorted((fn for fn in functions.values() if fn.exclusive[ix['Ir']]),
                  key=lambda fn: (-fn.exclusive[ix['Ir']], fn.name, fn.obj))
    top, rest = rows[: args.top], rows[args.top :]
    ir, refs, d1, ll, br, bm = derived(total)
    nbytes = args.bytes
    lines = header(args, f'cachegrind (callgrind --cache-sim=yes --branch-sim=yes), top {args.top} functions by '
                         'exclusive Ir',
                   f'{ir} Ir, {refs} data references, {d1} D1 misses ({pct(d1, refs)} %), {ll} LL misses '
                   f'({pct(ll, ir + refs)} % of all references), {br} branches, {bm} mispredicted ({pct(bm, br)} %); '
                   f'per input byte ({nbytes} bytes): {per_byte(ir, nbytes)} Ir, {per_byte(d1, nbytes)} D1 misses, '
                   f'{per_byte(ll, nbytes)} LL misses, {per_byte(bm, nbytes)} mispredicted')
    lines.append('function\tobject\tIr\tdata refs\tD1 misses\tLL misses\tbranches\tmispredicted\t'
                 'D1 miss %\tLL miss %\tmispredict %\tD1 misses/byte')
    for fn in top:
        i, r, d, l2, b, m = derived(fn.exclusive)
        lines.append('\t'.join((fn.name, fn.obj, str(i), str(r), str(d), str(l2), str(b), str(m), pct(d, r),
                                pct(l2, i + r), pct(m, b), per_byte(d, nbytes))))
    acc = [0] * len(events)
    for fn in rest:
        add(acc, fn.exclusive)
    i, r, d, l2, b, m = derived(acc)
    lines.append('\t'.join((f'other ({len(rest)} functions)', '-', str(i), str(r), str(d), str(l2), str(b), str(m),
                            pct(d, r), pct(l2, i + r), pct(m, b), per_byte(d, nbytes))))
    write_table(args, lines)
    col = sum(fn.exclusive[ix['Ir']] for fn in rows)
    gap = abs(col - ir) / ir if ir else 1.0
    print(f'summarise.py: {args.output}: {ir} Ir, {d1} D1 misses, {ll} LL misses, {bm} mispredicted branches '
          f'(Ir column {100 * gap:.4f} % off)')
    if ir == 0 or gap > 1e-3:
        print('summarise.py: nothing collected, or the Ir column does not add up', file=sys.stderr)
        return 1
    return 0


@dataclass
class Site:
    """One allocation site's counts (DHAT)."""

    blocks: int = 0
    nbytes: int = 0
    lifetime: int = 0
    short: int = 0


def read_dhat(path: Path, within: str | None = None) -> tuple[dict[str, Site], int, dict[str, int]]:
    """Read a DHAT JSON output: the counts by site, the short-lived threshold, the totals; with `within`, only the
    allocation points with a frame whose function the expression matches (whole) on their stack."""
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
        ftbl, pps = data['ftbl'], data['pps']
        tuth = int(data.get('tuth', 500))
    except (KeyError, TypeError, json.JSONDecodeError) as e:
        raise FormatError(f'{path}: not a DHAT output ({e})') from e
    sites: dict[str, Site] = {}
    totals = {'blocks': 0, 'bytes': 0, 'gmax_bytes': 0, 'gmax_blocks': 0, 'reads': 0, 'writes': 0}
    keep = re.compile(within) if within else None
    for pp in pps:  # DHAT's keys: tb bytes, tbk blocks, tl lifetimes summed, gb/gbk at the global maximum
        frames = [ftbl[i] for i in pp['fs']]
        if keep is not None and not any(keep.fullmatch(m.group('fn')) for m in (FRAME.match(f.strip()) for f in frames)
                                        if m):
            continue
        site = sites.setdefault(site_of(frames), Site())
        site.blocks += pp['tbk']
        site.nbytes += pp['tb']
        site.lifetime += pp['tl']
        if pp['tbk'] and pp['tl'] / pp['tbk'] < tuth:
            site.short += pp['tbk']
        totals['blocks'] += pp['tbk']
        totals['bytes'] += pp['tb']
        totals['gmax_bytes'] += pp.get('gb', 0)
        totals['gmax_blocks'] += pp.get('gbk', 0)
        totals['reads'] += pp.get('rb', 0)
        totals['writes'] += pp.get('wb', 0)
    return sites, tuth, totals


def summarise_dhat(args: argparse.Namespace) -> int:
    """Write the allocation summary (DHAT), a difference of two runs with --minus; return the exit status."""
    sites, tuth, totals = read_dhat(args.input, args.within)
    if args.minus is not None:
        base, _, base_totals = read_dhat(args.minus)
        for key, b in base.items():
            s = sites.setdefault(key, Site())
            s.blocks -= b.blocks
            s.nbytes -= b.nbytes
            s.lifetime -= b.lifetime
            s.short -= b.short
        for key in totals:
            totals[key] -= base_totals[key]
        totals['gmax_bytes'] = totals['gmax_blocks'] = 0  # a peak is not a difference
    rows = sorted((s for s in sites.items() if s[1].blocks or s[1].nbytes), key=lambda kv: (-kv[1].nbytes, kv[0]))
    # the top K sites by bytes and the top K by blocks (many small blocks cost the allocator more than a few large)
    keep = {kv[0] for kv in rows[: args.top]}
    keep |= {kv[0] for kv in sorted(rows, key=lambda kv: (-kv[1].blocks, kv[0]))[: args.top]}
    top, rest = [kv for kv in rows if kv[0] in keep], [kv for kv in rows if kv[0] not in keep]
    nbytes = args.bytes
    short = sum(s.short for _, s in rows)
    what = ('one repetition of the stage: this run minus ' + args.minus.name) if args.minus is not None else 'the run'
    if args.within:
        what += f', the blocks allocated with a function matching {args.within} on their stack'
    lines = header(args, f'dhat, {what}; the top {args.top} allocation sites by bytes allocated and the top '
                         f'{args.top} by blocks, by bytes',
                   f'{totals["bytes"]} bytes allocated in {totals["blocks"]} blocks, '
                   f'{per_byte(totals["blocks"], nbytes)} blocks and {per_byte(totals["bytes"], nbytes)} bytes '
                   f'per input byte ({nbytes} bytes); '
                   f'{short} blocks at short-lived sites (mean lifetime under {tuth} instructions); '
                   f'{totals["reads"]} bytes read and {totals["writes"]} written in heap blocks')
    lines.append('site\tblocks\tbytes\tmean size\tmean lifetime\tshort-lived blocks\tblocks/byte\tbytes/byte')
    for key, s in top:
        lines.append('\t'.join((key, str(s.blocks), str(s.nbytes), f'{s.nbytes / s.blocks:.4g}' if s.blocks else '-',
                                f'{s.lifetime / s.blocks:.4g}' if s.blocks else '-', str(s.short),
                                per_byte(s.blocks, nbytes), per_byte(s.nbytes, nbytes))))
    ob = sum(s.blocks for _, s in rest)
    oy = sum(s.nbytes for _, s in rest)
    osh = sum(s.short for _, s in rest)
    lines.append('\t'.join((f'other ({len(rest)} sites)', str(ob), str(oy), '-', '-', str(osh),
                            per_byte(ob, nbytes), per_byte(oy, nbytes))))
    write_table(args, lines)
    col = sum(s.nbytes for _, s in rows)
    print(f'summarise.py: {args.output}: {totals["bytes"]} bytes allocated in {totals["blocks"]} blocks '
          f'({totals["bytes"] / 2**20:.2f} MiB, {per_byte(totals["bytes"], nbytes)} bytes per input byte)')
    if totals['blocks'] <= 0 or col != totals['bytes']:
        print('summarise.py: nothing allocated, or the bytes column does not add up', file=sys.stderr)
        return 1
    return 0


MASSIF_NODE = re.compile(r'^(?P<indent> *)n(?P<n>\d+): (?P<bytes>\d+) (?P<rest>.*)$')


def summarise_massif(args: argparse.Namespace) -> int:
    """Write the heap peak summary (massif); return the exit status."""
    snapshot: dict[str, str] = {}
    peak: dict[str, str] | None = None
    tree: list[str] = []
    collecting = False
    with args.input.open(encoding='utf-8', errors='replace') as f:
        for raw in f:
            line = raw.rstrip('\n')
            if line.startswith('snapshot='):
                if collecting:
                    break
                snapshot = {}
            elif line.startswith('heap_tree='):
                if line == 'heap_tree=peak':
                    peak, collecting = snapshot, True
            elif collecting:
                tree.append(line)
            elif '=' in line and not line.startswith('#'):
                key, _, value = line.partition('=')
                snapshot[key] = value
    if peak is None or not tree:
        raise FormatError(f'{args.input}: no peak snapshot (not a massif output?)')
    nodes = []
    for line in tree:
        m = MASSIF_NODE.match(line)
        if m:
            nodes.append((len(m.group('indent')), int(m.group('n')), int(m.group('bytes')), m.group('rest')))
    sites: dict[str, int] = {}
    below = 0

    def walk(i: int) -> int:
        """Attribute the node i (and its children when it is an allocator or a runtime); return the next index."""
        nonlocal below
        _, nchild, nb, rest = nodes[i]
        j = i + 1
        children = []
        for _ in range(nchild):
            children.append(j)
            j = skip(j)
        if rest.startswith('in ') and 'places' in rest:
            below += nb
            return j
        m = re.match(r'^0x[0-9A-Fa-f]+: (?P<fn>.*?)(?: \((?P<where>[^()]*)\))?$', rest)
        fn = m.group('fn') if m else rest
        where = (m.group('where') or '') if m else ''
        if i == 0 or RUNTIME.match(fn) or where.startswith('in /'):
            if not children:
                key = '(allocator or runtime only)'
                sites[key] = sites.get(key, 0) + nb
            for c in children:
                walk(c)
        else:
            key = f'{fn} ({where})' if where else fn
            sites[key] = sites.get(key, 0) + nb
        return j

    def skip(i: int) -> int:
        """The index after the subtree of node i."""
        j = i + 1
        for _ in range(nodes[i][1]):
            j = skip(j)
        return j

    walk(0)
    heap = int(peak.get('mem_heap_B', 0))
    extra = int(peak.get('mem_heap_extra_B', 0))
    rows = sorted(sites.items(), key=lambda kv: (-kv[1], kv[0]))
    top, rest = rows[: args.top], rows[args.top :]
    nbytes = args.bytes
    lines = header(args, f'massif, the peak snapshot; top {args.top} allocation sites of its heap tree',
                   f'peak heap {heap} bytes ({heap / 2**20:.2f} MiB) and {extra} bytes of allocator overhead, at '
                   f'{peak.get("time", "?")} instructions; {per_byte(heap, nbytes)} bytes per input byte '
                   f'({nbytes} bytes)')
    lines.append('site\tbytes at the peak\tshare %\tbytes/byte')
    for key, nb in top:
        lines.append('\t'.join((key, str(nb), f'{100 * nb / heap:.3g}' if heap else '-', per_byte(nb, nbytes))))
    other = sum(nb for _, nb in rest)
    lines.append('\t'.join((f'other ({len(rest)} sites)', str(other), f'{100 * other / heap:.3g}' if heap else '-',
                            per_byte(other, nbytes))))
    lines.append('\t'.join(('below the threshold', str(below), f'{100 * below / heap:.3g}' if heap else '-',
                            per_byte(below, nbytes))))
    write_table(args, lines)
    col = sum(nb for _, nb in rows) + below
    print(f'summarise.py: {args.output}: peak heap {heap} bytes ({heap / 2**20:.2f} MiB), +{extra} bytes overhead '
          f'(sites {col} bytes)')
    if heap <= 0 or col != heap:
        print('summarise.py: no heap at the peak, or the sites do not add up to it', file=sys.stderr)
        return 1
    return 0


def number(text: str) -> float:
    """A number of a CSV report, '' or '-' as 0."""
    text = text.strip().rstrip('s').replace(',', '')
    return float(text) if text and text != '-' else 0.0


def sampling_table(args: argparse.Namespace, tool: str, unit: str, self_: dict[tuple[str, str], float],
                   incl: dict[tuple[str, str], float], total: float, note: str) -> int:
    """Write a sampled-time table (self and inclusive, by function); return the exit status."""
    rows = sorted(self_.items(), key=lambda kv: (-kv[1], kv[0]))
    top, rest = rows[: args.top], rows[args.top :]

    def share(v: float) -> str:
        return f'{100 * v / total:.3g}' if total else '-'

    lines = header(args, f'{tool}, {note}; top {args.top} functions by self {unit}',
                   f'{total:.6g} {unit} in {len(rows)} functions')
    lines.append(f'function\tmodule\tself {unit}\tself %\tinclusive {unit}\tinclusive %')
    for key, v in top:
        inc = incl.get(key)
        lines.append('\t'.join((key[0], key[1], f'{v:.6g}', share(v), '-' if inc is None else f'{inc:.6g}',
                                '-' if inc is None else share(inc))))
    other = sum(v for _, v in rest)
    lines.append('\t'.join((f'other ({len(rest)} functions)', '-', f'{other:.6g}', share(other), '-', '-')))
    write_table(args, lines)
    col = sum(v for _, v in rows)
    print(f'summarise.py: {args.output}: {total:.6g} {unit} in {len(rows)} functions')
    if total <= 0 or abs(col - total) > 1e-6 * total:
        print('summarise.py: no sample, or the self column does not add up', file=sys.stderr)
        return 1
    return 0


def summarise_vtune(args: argparse.Namespace) -> int:
    """Write the sampled time summary of a VTune hotspots report (CSV); return the exit status."""
    lines_in = [ln for ln in args.input.read_text(encoding='utf-8', errors='replace').splitlines() if ln.strip()
                and not ln.startswith('vtune:')]
    if not lines_in:
        raise FormatError(f'{args.input}: empty report')
    reader = csv.DictReader(lines_in, delimiter='\t' if '\t' in lines_in[0] else ',')
    fields = reader.fieldnames or []
    fcol = next((c for c in fields if c.strip().lower() == 'function'), None)
    tcol = next((c for c in fields if c.strip().lower().startswith('cpu time')), None)
    mcol = next((c for c in fields if c.strip().lower() == 'module'), None)
    if fcol is None or tcol is None:
        raise FormatError(f'{args.input}: no Function or CPU Time column in {fields}')
    acc: dict[tuple[str, str], float] = {}
    for row in reader:
        key = (row[fcol].strip(), row[mcol].strip() if mcol else '?')
        acc[key] = acc.get(key, 0.0) + number(row[tcol] or '')
    return sampling_table(args, 'vtune', 's', acc, {}, sum(acc.values()), f'column "{tcol}"')


def summarise_nsys(args: argparse.Namespace) -> int:
    """Write the sampled time summary of an nsys CPU-sampling run (its SQLite export); return the exit status."""
    try:
        con = sqlite3.connect(f'file:{args.input}?mode=ro', uri=True)
        names = dict(con.execute('select id, value from StringIds'))
        chains: dict[int, list[tuple[int, str, str]]] = {}
        for sid, sym, mod, depth in con.execute('select id, symbol, module, stackDepth from SAMPLING_CALLCHAINS'):
            chains.setdefault(sid, []).append((depth, names.get(sym, '?'), Path(names.get(mod, '?')).name))
        con.close()
    except sqlite3.Error as e:
        raise FormatError(f'{args.input}: not an nsys SQLite export with CPU samples ({e})') from e
    self_: dict[tuple[str, str], float] = {}
    incl: dict[tuple[str, str], float] = {}
    kept = 0
    for frames in chains.values():
        frames.sort()
        if args.within and not any(fn == args.within for _, fn, _ in frames):
            continue
        kept += 1
        key = (frames[0][1], frames[0][2])
        self_[key] = self_.get(key, 0.0) + 1
        for k in {(fn, mod) for _, fn, mod in frames}:
            incl[k] = incl.get(k, 0.0) + 1
    note = f'{len(chains)} samples' + (f', the {kept} with {args.within} on their stack' if args.within else '')
    return sampling_table(args, 'nsys CPU sampling', 'samples', self_, incl, float(kept), note)


def labelled(text: str) -> tuple[str, str]:
    """A LABEL=VALUE pair of --phase, --group or --count."""
    key, sep, value = text.partition('=')
    if not sep or not key or not value:
        raise argparse.ArgumentTypeError(f'needs LABEL=VALUE, not {text!r}')
    return key, value


def summarise_phases(args: argparse.Namespace) -> int:
    """Write the phase attribution of a callgrind run with --separate-callers; return the exit status."""
    events, total, functions = read_callgrind(args.input)
    k = 0
    try:
        phases = [(label, re.compile(rx)) for label, rx in args.phase]
        groups = [(label, re.compile(rx)) for label, rx in args.group]
        counts = []
        for label, pair in args.count:
            caller, sep, callee = pair.partition('>')
            if not sep:
                raise FormatError(f'--count {label}: needs CALLER>CALLEE, not {pair!r}')
            counts.append((label, re.compile(caller), re.compile(callee)))
    except re.error as e:
        raise FormatError(f'a bad regular expression: {e}') from e
    if not phases:
        raise FormatError('no --phase given')
    cost = {label: 0 for label, _ in phases}
    cost['rest'] = 0
    truncated = 0
    gcost = {label: 0 for label, _ in groups}
    ccount = {label: 0 for label, _, _ in counts}
    for fn in functions.values():
        chain = fn.name.split("'")
        excl = fn.exclusive[k]
        if excl:
            phase = None
            for frame in chain:
                phase = next((label for label, rx in phases if rx.fullmatch(frame)), None)
                if phase is not None:
                    break
            if phase is None:
                if len(chain) > args.depth:
                    truncated += excl
                else:
                    cost['rest'] += excl
            else:
                cost[phase] += excl
            subject = f'{chain[0]} [{fn.obj}]'
            for label, rx in groups:
                if rx.search(subject):
                    gcost[label] += excl
    # the calls: a callee context's calls, its caller the next frame of its chain
    for fn in functions.values():
        if not fn.calls:
            continue
        chain = fn.name.split("'")
        if len(chain) < 2:
            continue
        for label, caller, callee in counts:
            if callee.fullmatch(chain[0]) and caller.fullmatch(chain[1]):
                ccount[label] += fn.calls
    nbytes = args.bytes
    attributed = sum(v for key, v in cost.items() if key != 'rest')

    def share(v: int) -> str:
        return f'{100 * v / total[k]:.4g}' if total[k] else '-'

    lines = header(args, f'phases (callgrind --separate-callers={args.depth}), event {events[k]}; the instructions of '
                         'a function go to the innermost phase root on its chain of callers',
                   f'{total[k]} {events[k]} collected, {per_byte(total[k], nbytes)} per input byte ({nbytes} bytes); '
                   f'{attributed} in the phases ({share(attributed)} %), {cost["rest"]} in no phase, {truncated} on '
                   'truncated chains')
    lines.append('kind\tname\tIr\tshare %\tIr/byte\tcalls\tcalls/byte\tdefinition')
    for label, rx in phases:
        lines.append('\t'.join(('phase', label, str(cost[label]), share(cost[label]), per_byte(cost[label], nbytes),
                                '-', '-', rx.pattern)))
    lines.append('\t'.join(('phase', 'rest', str(cost['rest']), share(cost['rest']), per_byte(cost['rest'], nbytes),
                            '-', '-', 'no phase root on the chain')))
    lines.append('\t'.join(('phase', 'truncated', str(truncated), share(truncated), per_byte(truncated, nbytes), '-',
                            '-', f'chains cut at {args.depth} frames with no root')))
    for label, rx in groups:
        lines.append('\t'.join(('group', label, str(gcost[label]), share(gcost[label]),
                                per_byte(gcost[label], nbytes), '-', '-', rx.pattern)))
    for label, caller, callee in counts:
        lines.append('\t'.join(('count', label, '-', '-', '-', str(ccount[label]), per_byte(ccount[label], nbytes),
                                f'{caller.pattern}>{callee.pattern}')))
    write_table(args, lines)
    col = attributed + cost['rest'] + truncated
    print(f'summarise.py: {args.output}: {total[k]} {events[k]}, {share(attributed)} % in the phases, '
          f'{share(cost["rest"])} % rest, {truncated} truncated')
    for label, _ in phases:
        print(f'  {label:24s} {cost[label]:>14d} {share(cost[label]):>7s} % {per_byte(cost[label], nbytes):>9s} Ir/B')
    if total[k] == 0 or col != total[k]:
        print('summarise.py: nothing collected, or the phases do not add up to the total', file=sys.stderr)
        return 1
    return 0


def summarise_tree(args: argparse.Namespace) -> int:
    """Write the stage's call tree from a callgrind run with --separate-callers; return the exit status."""
    events, total, functions = read_callgrind(args.input)
    k = 0
    if not args.root:
        raise FormatError('tree needs --root')
    root = re.compile(args.root)
    inclusive: dict[tuple[str, ...], int] = {}
    exclusive: dict[tuple[str, ...], int] = {}
    truncated = outside = 0
    for fn in functions.values():
        excl = fn.exclusive[k]
        if not excl:
            continue
        chain = list(reversed(fn.name.split("'")))  # outermost first
        start = next((i for i, frame in enumerate(chain) if root.fullmatch(frame)), None)
        if start is None:
            if len(chain) > args.depth:
                truncated += excl
            else:
                outside += excl
            continue
        path = tuple(chain[start:])
        exclusive[path] = exclusive.get(path, 0) + excl
        for i in range(1, len(path) + 1):
            inclusive[path[:i]] = inclusive.get(path[:i], 0) + excl
    roots = [p for p in inclusive if len(p) == 1]
    nbytes = args.bytes
    floor = args.min / 100 * total[k]
    lines = header(args, f'tree (callgrind --separate-callers={args.depth}), event {events[k]}; the call tree of the '
                         f'stage from {args.root}, nodes of at least {args.min:g} % to {args.levels} levels',
                   f'{total[k]} {events[k]} collected, {per_byte(total[k], nbytes)} per input byte ({nbytes} bytes); '
                   f'{sum(inclusive[r] for r in roots)} under the root, {outside} outside it, {truncated} on '
                   'truncated chains')
    lines.append('path\tdepth\tinclusive\texclusive\tshare %\tinclusive/byte')
    children: dict[tuple[str, ...], list[tuple[str, ...]]] = {}
    for p in inclusive:
        if len(p) > 1:
            children.setdefault(p[:-1], []).append(p)

    def visit(p: tuple[str, ...]) -> None:
        if inclusive[p] < floor or len(p) > args.levels:
            return
        lines.append('\t'.join((';'.join(p), str(len(p)), str(inclusive[p]), str(exclusive.get(p, 0)),
                                f'{100 * inclusive[p] / total[k]:.4g}', per_byte(inclusive[p], nbytes))))
        for c in sorted(children.get(p, []), key=lambda c: (-inclusive[c], c)):
            visit(c)

    for r in sorted(roots, key=lambda r: -inclusive[r]):
        visit(r)
    write_table(args, lines)
    under = sum(inclusive[r] for r in roots)
    print(f'summarise.py: {args.output}: {total[k]} {events[k]}, {under} under the root, {outside} outside, '
          f'{truncated} truncated, {len(lines) - len(args.meta) - 3} nodes listed')
    if total[k] == 0 or under + outside + truncated != total[k] or len(roots) != 1 or outside or truncated:
        print('summarise.py: nothing collected, not one root, or instructions outside the root', file=sys.stderr)
        return 1
    return 0


def owned(path: Path, compiled_rx: str, entries: list[tuple[str, re.Pattern[str]]]
          ) -> tuple[list[str], list[int], dict[tuple[str, str], Function], dict[tuple[str, str], int],
                     dict[tuple[str, str], int], dict[tuple[str, str], dict[str, int]]]:
    """A callgrind output's compiled functions, each owning its exclusive instructions and the inclusive instructions
    of the runtime and libc functions it calls: the events, the totals, the functions, the owned and the charged
    instructions (first event) and the calls of each entry point, by compiled function."""
    edges: Edges = {}
    events, total, functions = read_callgrind(path, edges)
    k = 0
    try:
        compiled = re.compile(compiled_rx)
    except re.error as e:
        raise FormatError(f'a bad regular expression: {e}') from e

    def is_runtime(key: tuple[str, str]) -> bool:
        # compiled code is what has a Fortran source file; valgrind's frame above main (libc's start, whose inclusive
        # cost holds the toggled stage) is libc's
        return key[1] == '(below main)' or not compiled.search(functions[key].file)

    charged: dict[tuple[str, str], int] = {}
    entry_calls: dict[tuple[str, str], dict[str, int]] = {}
    for (caller, callee), v in edges.items():
        if is_runtime(caller):
            continue
        if is_runtime(callee):
            charged[caller] = charged.get(caller, 0) + v[k]
            for label, rx in entries:
                if rx.fullmatch(callee[1]):
                    d = entry_calls.setdefault(caller, {})
                    d[label] = d.get(label, 0) + v[-1]
    own = {key: fn.exclusive[k] + charged.get(key, 0) for key, fn in functions.items() if not is_runtime(key)}
    return events, total, functions, own, charged, entry_calls


def summarise_callers(args: argparse.Namespace) -> int:
    """Write the instructions of the compiled code's functions with the runtime's they call; return the exit status."""
    try:
        entries = [(label, re.compile(rx)) for label, rx in args.entry]
    except re.error as e:
        raise FormatError(f'a bad regular expression: {e}') from e
    events, total, functions, own, charged, entry_calls = owned(args.input, args.compiled, entries)
    k = 0
    compiled = re.compile(args.compiled)
    rows = sorted((key for key in own if own[key] or functions[key].calls),
                  key=lambda key: (-own[key], key[1], key[0]))
    top, rest = rows[: args.top], rows[args.top :]
    col = sum(own[key] for key in rows)
    unowned = total[k] - col  # runtime instructions no compiled function called (or counted twice: a callback)
    nbytes = args.bytes
    labels = [label for label, _ in entries]

    def share(v: int) -> str:
        return f'{100 * v / total[k]:.4g}' if total[k] else '-'

    lines = header(args, f'callers (callgrind, event {events[k]}): the compiled code\'s functions, each with the '
                         'inclusive instructions of the runtime and libc functions it calls (charged); compiled = a source '
                         f'file matching {compiled.pattern}; entries ' + ', '.join(f'{lb} = {rx.pattern}' for lb, rx in entries),
                   f'{total[k]} {events[k]} collected, {per_byte(total[k], nbytes)} per input byte ({nbytes} bytes); '
                   f'{col} owned by {len(rows)} compiled functions ({share(col)} %), {unowned} not owned')
    lines.append('\t'.join(['function', 'object', 'exclusive', 'charged', 'own', 'own %', 'calls',
                            *[f'{lb} calls' for lb in labels], 'own/byte', 'calls/byte', 'own/call']))
    for key in top:
        fn = functions[key]
        ec = entry_calls.get(key, {})
        lines.append('\t'.join([key[1], fn.obj, str(fn.exclusive[k]), str(charged.get(key, 0)), str(own[key]),
                                share(own[key]), str(fn.calls), *[str(ec.get(lb, 0)) for lb in labels],
                                per_byte(own[key], nbytes), per_byte(fn.calls, nbytes),
                                f'{own[key] / fn.calls:.4g}' if fn.calls else '-']))
    o = sum(own[key] for key in rest)
    oc = sum(functions[key].calls for key in rest)
    oe = {lb: sum(entry_calls.get(key, {}).get(lb, 0) for key in rest) for lb in labels}
    lines.append('\t'.join([f'other ({len(rest)} functions)', '-', str(sum(functions[key].exclusive[k] for key in rest)),
                            str(sum(charged.get(key, 0) for key in rest)), str(o), share(o), str(oc),
                            *[str(oe[lb]) for lb in labels], per_byte(o, nbytes), per_byte(oc, nbytes), '-']))
    lines.append('\t'.join(['not owned', '-', '-', '-', str(unowned), share(unowned), '-', *['-' for _ in labels],
                            per_byte(unowned, nbytes), '-', '-']))
    write_table(args, lines)
    gap = abs(unowned) / total[k] if total[k] else 1.0
    print(f'summarise.py: {args.output}: {total[k]} {events[k]}, {share(col)} % owned by {len(rows)} compiled '
          f'functions, {unowned} not owned ({100 * gap:.4f} %)')
    if total[k] == 0 or gap > 1e-3:
        print('summarise.py: nothing collected, or the owned instructions miss the total by more than 0.1 %',
              file=sys.stderr)
        return 1
    return 0


GFORTRAN_MOD = re.compile(r'^__(?P<module>\w+?)_MOD_(?P<proc>\w+?)(?:\.\w+)*$')
IFX_MP = re.compile(r'^(?P<module>\w+?)_MP_(?P<proc>\w+?)_?$')


def procedure(name: str) -> tuple[str, str]:
    """A symbol's procedure, the same whatever compiler named it: the key `module_procedure` (nvfortran's scheme, to
    which gfortran's __MODULE_MOD_PROC[.clone] and ifx's MODULE_MP_PROC_ are reduced, lower case) and a label
    `module::procedure` where the compiler says where the module name ends (the key otherwise)."""
    m = GFORTRAN_MOD.match(name)
    if m:
        module, proc = m.group('module').lower(), m.group('proc').lower()
        return f'{module}_{proc}', f'{module}::{proc}'
    m = IFX_MP.match(name)
    if m:
        module, proc = m.group('module').lower(), m.group('proc').lower()
        return f'{module}_{proc}', f'{module}::{proc}'
    base = re.sub(r'(\.\w+)+$', '', name)  # a gfortran clone or internal procedure (PROC.constprop.0, PROC.4)
    key = base.lower().rstrip('_') if base.endswith('_') else base.lower()
    return key, key


def summarise_match(args: argparse.Namespace) -> int:
    """Write the procedures of the same stage built by several compilers, matched by name; return the exit status."""
    if len(args.inputs) != len(args.label) or len(args.inputs) < 2:
        raise FormatError('--tool match needs two or more inputs, each with its --label, the first the reference')
    per: list[dict[str, int]] = []
    calls: list[dict[str, int]] = []
    totals: list[int] = []
    labels: dict[str, str] = {}
    for path in args.inputs:
        events, total, functions, own, _, _ = owned(path, args.compiled, [])
        o: dict[str, int] = {}
        c: dict[str, int] = {}
        for key, v in own.items():
            proc, label = procedure(key[1])
            o[proc] = o.get(proc, 0) + v
            c[proc] = c.get(proc, 0) + functions[key].calls
            if '::' in label or proc not in labels:
                labels[proc] = label
        unowned = total[0] - sum(o.values())
        if total[0] == 0 or abs(unowned) > 1e-3 * total[0]:
            raise FormatError(f'{path}: the owned instructions miss the total ({unowned} of {total[0]})')
        per.append(o)
        calls.append(c)
        totals.append(total[0])
    names = args.label
    procs = sorted(set().union(*per), key=lambda p: (-max(o.get(p, 0) for o in per), p))
    nbytes = args.bytes
    # the gap of each compiler over the reference (the first), and the procedures explaining 80 % of it: the largest
    # positive differences first
    cover = []
    for j in range(1, len(per)):
        gap = totals[j] - totals[0]
        deltas = sorted(((per[j].get(p, 0) - per[0].get(p, 0), p) for p in procs), reverse=True)
        acc, n = 0, 0
        for d, _ in deltas:
            if gap <= 0 or acc >= 0.8 * gap or d <= 0:
                break
            acc += d
            n += 1
        cover.append(f'{names[j]} - {names[0]}: {gap} Ir ({per_byte(gap, nbytes)} per input byte); the {n} '
                     f'procedures of largest difference explain {100 * acc / gap if gap else 0:.4g} %')
    top, rest = procs[: args.top], procs[args.top :]
    lines = header(args, f'match (callgrind, the instructions each compiled procedure owns: its own and those of the '
                         f'runtime and libc functions it calls), {", ".join(names)} matched by procedure name; top '
                         f'{args.top} procedures by their largest cost',
                   '; '.join(f'{nm} {t} Ir ({per_byte(t, nbytes)} per input byte)' for nm, t in zip(names, totals,
                                                                                                strict=True))
                   + f' ({nbytes} bytes)')
    lines.append('# gap: ' + '; '.join(cover))
    cols = ['procedure', 'key']
    for nm in names:
        cols += [f'{nm} own', f'{nm} calls', f'{nm} own/call', f'{nm} calls/byte']
    cols += [f'{nm} - {names[0]}' for nm in names[1:]]
    lines.append('\t'.join(cols))

    def cells(p: str | None, j: int, own: int, nc: int) -> list[str]:
        return [str(own), str(nc), f'{own / nc:.4g}' if nc else '-', per_byte(nc, nbytes)]

    for p in top:
        row = [labels[p], p]
        for j in range(len(per)):
            row += cells(p, j, per[j].get(p, 0), calls[j].get(p, 0))
        row += [str(per[j].get(p, 0) - per[0].get(p, 0)) for j in range(1, len(per))]
        lines.append('\t'.join(row))
    row = [f'other ({len(rest)} procedures)', '-']
    for j in range(len(per)):
        o = sum(per[j].get(p, 0) for p in rest)
        row += [str(o), '-', '-', '-']
    row += [str(sum(per[j].get(p, 0) - per[0].get(p, 0) for p in rest)) for j in range(1, len(per))]
    lines.append('\t'.join(row))
    write_table(args, lines)
    print(f'summarise.py: {args.output}: {len(procs)} procedures; ' + '; '.join(cover))
    return 0


def meta(text: str) -> tuple[str, str]:
    """A KEY=VALUE pair of --meta."""
    key, sep, value = text.partition('=')
    if not sep or not key:
        raise argparse.ArgumentTypeError(f'--meta needs KEY=VALUE, not {text!r}')
    return key, value


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--tool', required=True,
                    choices=('callgrind', 'cachegrind', 'dhat', 'massif', 'vtune', 'nsys', 'phases', 'callers',
                             'match', 'tree'))
    ap.add_argument('--bytes', required=True, type=int, help='bytes of the input document')
    ap.add_argument('--top', type=int, default=40, help='functions listed before "other" (default 40)')
    ap.add_argument('--minus', type=Path, help='dhat: the run to subtract (one repetition less)')
    ap.add_argument('--within', help='nsys: keep the samples with this function on their stack (the stage); dhat: '
                                     'the allocations with a function matching this expression on their stack')
    ap.add_argument('--meta', type=meta, action='append', default=[], help='a KEY=VALUE header line')
    ap.add_argument('--phase', type=labelled, action='append', default=[], help='phases: LABEL=REGEX of its roots')
    ap.add_argument('--group', type=labelled, action='append', default=[],
                    help='phases: LABEL=REGEX searched in "SYMBOL [OBJECT]", exclusive instructions summed')
    ap.add_argument('--count', type=labelled, action='append', default=[],
                    help='phases: LABEL=CALLER>CALLEE, the calls between functions matching them')
    ap.add_argument('--compiled', default=r'\.[fF](90|95|03|08|18)?$',
                    help='callers: REGEX searched in the source file of the compiled code (the rest is the runtime)')
    ap.add_argument('--entry', type=labelled, action='append', default=[],
                    help='callers: LABEL=REGEX of runtime entry points whose calls are counted per caller')
    ap.add_argument('--depth', type=int, default=30, help='phases: the --separate-callers depth of the run')
    ap.add_argument('--label', action='append', default=[], help='match: the name of each input, in order')
    ap.add_argument('--root', help='tree: REGEX of the stage procedure (whole symbol), the root of the tree')
    ap.add_argument('--min', type=float, default=0.5, help='tree: the smallest node listed, %% of the stage')
    ap.add_argument('--levels', type=int, default=12, help='tree: the deepest node listed (the root is 1)')
    ap.add_argument('paths', type=Path, nargs='+', metavar='INPUT... OUTPUT',
                    help='the profile (several for match, the first the reference) and the summary to write')
    args = ap.parse_args()
    if len(args.paths) < 2 or (args.tool != 'match' and len(args.paths) != 2):
        ap.error('one INPUT and the OUTPUT (match: two or more INPUTs)')
    args.inputs, args.output = args.paths[:-1], args.paths[-1]
    args.input = args.inputs[0]
    if args.bytes < 1 or args.top < 1:
        ap.error('--bytes and --top must be positive')
    try:
        tools = {'callgrind': summarise_callgrind, 'cachegrind': summarise_cachegrind, 'dhat': summarise_dhat,
                 'massif': summarise_massif, 'vtune': summarise_vtune, 'nsys': summarise_nsys,
                 'phases': summarise_phases, 'callers': summarise_callers, 'match': summarise_match,
                 'tree': summarise_tree}
        return tools[args.tool](args)
    except (OSError, FormatError, ValueError) as e:
        print(f'summarise.py: {e}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
