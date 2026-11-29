#!/usr/bin/env python3
"""Summarise a profiler's output as the small table the performance analysis cites (plan szaghi/BARUCH#5, D3).

Usage: python3 -I scripts/profile/summarise.py --tool TOOL --bytes N [--top K] [--meta KEY=VALUE]... INPUT OUTPUT

callgrind (an output of `valgrind --tool=callgrind`): one row per function, the top K by exclusive instructions
(default 40), then one row "other" for the rest, with the columns

    function  object  exclusive  inclusive  calls  exclusive/byte  inclusive/byte  calls/byte

exclusive: the instructions (Ir) executed in the function itself; inclusive: those and the instructions of the calls
it makes (a self-recursive call counted once; a cycle of mutual recursion counts its members' cost more than once, as
callgrind_annotate --inclusive does); calls: the calls of the function from inside the collected region; the
per-byte columns divide by N, the bytes of the input document. The header lines (`# key: value`) hold the --meta
pairs, the event, the collected total and the total per input byte. The exclusive column sums to the collected
total; the script checks it (within 0.1 %) and exits 1 when it does not.

The output depends on the input alone, so a second run on the same profile writes the same bytes. Exit status: 0,
1 when the table does not add up, 2 on a usage or format error.
"""

from __future__ import annotations

import argparse
import re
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


def meta(text: str) -> tuple[str, str]:
    """A KEY=VALUE pair of --meta."""
    key, sep, value = text.partition('=')
    if not sep or not key:
        raise argparse.ArgumentTypeError(f'--meta needs KEY=VALUE, not {text!r}')
    return key, value


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--tool', required=True, choices=('callgrind',))
    ap.add_argument('--bytes', required=True, type=int, help='bytes of the input document')
    ap.add_argument('--top', type=int, default=40, help='functions listed before "other" (default 40)')
    ap.add_argument('--meta', type=meta, action='append', default=[], help='a KEY=VALUE header line')
    ap.add_argument('input', type=Path)
    ap.add_argument('output', type=Path)
    args = ap.parse_args()
    if args.bytes < 1 or args.top < 1:
        ap.error('--bytes and --top must be positive')
    try:
        return summarise_callgrind(args)
    except (OSError, FormatError, ValueError) as e:
        print(f'summarise.py: {e}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
