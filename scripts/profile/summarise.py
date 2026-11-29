#!/usr/bin/env python3
"""Summarise a profiler's output as the small table the performance analysis cites (plan szaghi/BARUCH#5, D3).

Usage: python3 -I scripts/profile/summarise.py --tool TOOL --bytes N [--top K] [--minus BASE] [--meta KEY=VALUE]...
       [--phase LABEL=REGEX]... [--group LABEL=REGEX]... [--count LABEL=CALLER>CALLEE]... [--depth D] INPUT OUTPUT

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
allocator or a compiler runtime (malloc, _gfortran_*, pgf90*, for_*...), ranked by bytes allocated: blocks, bytes,
the mean block size, the mean lifetime in instructions, and the blocks at sites whose mean lifetime is under DHAT's
short-lived threshold (`tuth`, 500 instructions). With --minus BASE (the same run with one repetition less) every
count is the difference of the two runs: one repetition of the stage, its setup cancelled out.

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


def read_callgrind(path: Path) -> tuple[list[str], list[int], dict[tuple[str, str], Function]]:
    """Read a callgrind output: the events, the totals and every function's costs."""
    files, objs, fns = Names(), Names(), Names()
    events: list[str] = []
    totals: list[int] | None = None
    summary: list[int] | None = None
    functions: dict[tuple[str, str], Function] = {}
    ob = ''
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
            elif key in ('fl', 'fi', 'fe', 'cfi', 'cfl'):
                files.resolve(value)
            elif key == 'fn':
                name = fns.resolve(value)
                current = functions.setdefault((ob, name), Function(name, ob))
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


def read_dhat(path: Path) -> tuple[dict[str, Site], int, dict[str, int]]:
    """Read a DHAT JSON output: the counts by site, the short-lived threshold, the totals."""
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
        ftbl, pps = data['ftbl'], data['pps']
        tuth = int(data.get('tuth', 500))
    except (KeyError, TypeError, json.JSONDecodeError) as e:
        raise FormatError(f'{path}: not a DHAT output ({e})') from e
    sites: dict[str, Site] = {}
    totals = {'blocks': 0, 'bytes': 0, 'gmax_bytes': 0, 'gmax_blocks': 0, 'reads': 0, 'writes': 0}
    for pp in pps:  # DHAT's keys: tb bytes, tbk blocks, tl lifetimes summed, gb/gbk at the global maximum
        site = sites.setdefault(site_of([ftbl[i] for i in pp['fs']]), Site())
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
    sites, tuth, totals = read_dhat(args.input)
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
    top, rest = rows[: args.top], rows[args.top :]
    nbytes = args.bytes
    short = sum(s.short for _, s in rows)
    what = ('one repetition of the stage: this run minus ' + args.minus.name) if args.minus is not None else 'the run'
    lines = header(args, f'dhat, {what}; top {args.top} allocation sites by bytes allocated',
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


def meta(text: str) -> tuple[str, str]:
    """A KEY=VALUE pair of --meta."""
    key, sep, value = text.partition('=')
    if not sep or not key:
        raise argparse.ArgumentTypeError(f'--meta needs KEY=VALUE, not {text!r}')
    return key, value


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--tool', required=True,
                    choices=('callgrind', 'cachegrind', 'dhat', 'massif', 'vtune', 'nsys', 'phases'))
    ap.add_argument('--bytes', required=True, type=int, help='bytes of the input document')
    ap.add_argument('--top', type=int, default=40, help='functions listed before "other" (default 40)')
    ap.add_argument('--minus', type=Path, help='dhat: the run to subtract (one repetition less)')
    ap.add_argument('--within', help='nsys: keep the samples with this function on their stack (the stage)')
    ap.add_argument('--meta', type=meta, action='append', default=[], help='a KEY=VALUE header line')
    ap.add_argument('--phase', type=labelled, action='append', default=[], help='phases: LABEL=REGEX of its roots')
    ap.add_argument('--group', type=labelled, action='append', default=[],
                    help='phases: LABEL=REGEX searched in "SYMBOL [OBJECT]", exclusive instructions summed')
    ap.add_argument('--count', type=labelled, action='append', default=[],
                    help='phases: LABEL=CALLER>CALLEE, the calls between functions matching them')
    ap.add_argument('--depth', type=int, default=30, help='phases: the --separate-callers depth of the run')
    ap.add_argument('input', type=Path)
    ap.add_argument('output', type=Path)
    args = ap.parse_args()
    if args.bytes < 1 or args.top < 1:
        ap.error('--bytes and --top must be positive')
    try:
        tools = {'callgrind': summarise_callgrind, 'cachegrind': summarise_cachegrind, 'dhat': summarise_dhat,
                 'massif': summarise_massif, 'vtune': summarise_vtune, 'nsys': summarise_nsys,
                 'phases': summarise_phases}
        return tools[args.tool](args)
    except (OSError, FormatError, ValueError) as e:
        print(f'summarise.py: {e}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
