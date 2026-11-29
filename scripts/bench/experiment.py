#!/usr/bin/env python3
"""The table of a what-if experiment, from its patched copy and the reference copy (plan szaghi/BARUCH#5, step 3.1).

Usage: python3 -I scripts/bench/experiment.py --dir DIR --name NAME --ref REF --out TSV --bench-out TXT

DIR is the scratch directory of scripts/bench/experiment.sh: DIR/exp-NAME/experiment/ holds the conformance
(spec.txt) and the instruction counts (count.tsv: mode, corpus, stage, instructions, bytes) of the patched copy,
DIR/exp-REF/experiment/count.tsv those of the reference, DIR/rounds/ROUND-NAME.tsv and ROUND-REF.tsv the results of
scripts/bench.sh in each round of timing (the reference timed just before the patched copy), ROUND-NAME.txt the
output of the patched copy's run, with its `--compare` over the reference.

The table has header lines (`# key: value`), then one row per measure:

    measure  compiler  corpus  stage  reference  patched  speedup  reference/B  patched/B  rounds  repeat  claim

`Ir` rows: the instructions of one repetition of the stage (callgrind, exact), the speedup is reference over patched,
the per-byte columns divide by the input's bytes; the stage `load+parse` is the sum of `load` and `parse`, the
benchmark's parse column. `time` rows: MB/s, best of N in each run; the speedup is the patched rate over the
reference's of the same round; of the rounds, the pair whose two speedups differ the least is kept (`rounds`), the
rates and the speedup are the means of the pair, `repeat` the difference of its two speedups over the smaller (D4: a
timing claim needs it within 5 %), and `claim` says whether the row can be read: `yes` (repeat within 5 % on a
corpus of 6-10 MB), `no` (repeat above 5 %) or `small` (the specification, 0.2 MB: timed, never claimed). The
experiment's bench.sh outputs are copied, round by round, into TXT (the scratch directory written DIR). Exit
status: 0, 1 when an input is missing, 2 on a usage error.
"""

from __future__ import annotations

import argparse
import hashlib
import re
import sys
from pathlib import Path

COMPILER = {'gnu': 'gfortran', 'nvf': 'nvfortran', 'intel': 'ifx'}
STAGE = {'parse': 'load+parse', 'render': 'render', 'write': 'write'}
LARGE = {'generated', 'docs', 'docs+ext', 'report', 'report+null'}


def compiler_of(mode: str) -> str:
    """Return the compiler of a fobos mode (profile-gnu, tests-nvf...)."""
    return COMPILER[mode.split('-')[-1]]


def read_counts(path: Path) -> dict[tuple[str, str, str], tuple[int, int]]:
    """Read a count.tsv: (compiler, corpus, stage) to (instructions, bytes), with load+parse added."""
    counts: dict[tuple[str, str, str], tuple[int, int]] = {}
    for line in path.read_text().splitlines():
        cols = line.split('\t')
        mode, corpus, stage, ir = cols[:4]
        if len(cols) > 4:
            nbytes = int(cols[4])
        else:  # a count.tsv of the first version: the bytes from profile.sh's total line in the run's log
            log = (path.parent / f'count-{mode}-{stage}.log').read_text()
            m = re.search(r'\((\d+) bytes\)', log)
            if not m:
                raise ValueError(f'no input size in the log of {mode} {stage}')
            nbytes = int(m.group(1))
        counts[(compiler_of(mode), corpus, stage)] = (int(ir), nbytes)
    for (comp, corpus, stage), (ir, nbytes) in list(counts.items()):
        if stage == 'load' and (comp, corpus, 'parse') in counts:
            counts[(comp, corpus, 'load+parse')] = (ir + counts[(comp, corpus, 'parse')][0], nbytes)
    return counts


def read_rates(path: Path) -> dict[tuple[str, str, str], float]:
    """Read a bench.sh results file: (compiler, corpus, stage) to MB/s."""
    rates: dict[tuple[str, str, str], float] = {}
    for line in path.read_text().splitlines():
        if line.startswith('#') or line.startswith('tool\t'):
            continue
        cols = line.split('\t')
        tool, corpus = cols[0].split(), cols[1]
        if tool[0] != 'BARUCH' or len(tool) != 2:
            continue
        comp = compiler_of(tool[1])
        if corpus in ('stream', 'stream-null'):
            rates[(comp, 'report' if corpus == 'stream' else 'report+null', 'stream')] = float(cols[5])
            continue
        for k, stage in ((3, 'parse'), (4, 'render'), (5, 'write')):
            if cols[k] != '-':
                rates[(comp, corpus, STAGE[stage])] = float(cols[k])
    return rates


def header_value(path: Path, key: str) -> str:
    """Return the value of a `# key: value` header line of a bench.sh results file ('' when absent)."""
    for line in path.read_text().splitlines():
        if line.startswith(f'# {key}: '):
            return line[len(key) + 4 :]
    return ''


def main() -> int:
    """Write the experiment's table and its bench.sh outputs."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--dir', type=Path, required=True)
    parser.add_argument('--name', required=True)
    parser.add_argument('--ref', required=True)
    parser.add_argument('--time-ref', help='the copy the rounds of timing ran as reference (default --ref)')
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--bench-out', type=Path, required=True)
    args = parser.parse_args()
    exp, ref = args.dir / f'exp-{args.name}', args.dir / f'exp-{args.ref}'
    tref = args.time_ref or args.ref
    whole = any(exp.joinpath('experiment').glob('count-*-1.log'))
    needed = [exp / 'experiment' / 'spec.txt', exp / 'experiment' / 'count.tsv', ref / 'experiment' / 'count.tsv']
    for path in needed:
        if not path.is_file():
            print(f'experiment.py: no {path}', file=sys.stderr)
            return 1
    spec = '; '.join(exp.joinpath('experiment', 'spec.txt').read_text().split('\n')).strip('; ')
    patched, reference = read_counts(needed[1]), read_counts(needed[2])
    rounds = sorted(p.name[: -len(f'-{args.name}.tsv')] for p in (args.dir / 'rounds').glob(f'*-{args.name}.tsv'))
    timed: dict[str, tuple[dict[tuple[str, str, str], float], dict[tuple[str, str, str], float]]] = {}
    for r in rounds:
        ref_file = args.dir / 'rounds' / f'{r}-{tref}.tsv'
        if ref_file.is_file():
            timed[r] = (read_rates(ref_file), read_rates(args.dir / 'rounds' / f'{r}-{args.name}.tsv'))
    patch = Path('scripts/bench/experiments') / f'{args.name}.patch'
    digest = hashlib.sha256(patch.read_bytes()).hexdigest()[:16] if patch.is_file() else 'none'
    out = [
        f'# experiment: {args.name}, {patch} (sha256 {digest})',
        f'# reference: {args.ref} (instructions) and {tref} (time), the repository unpatched; copies made by '
        'scripts/bench/experiment.sh',
        f'# conformance: {spec}',
        '# instructions: callgrind (scripts/profile.sh), one repetition of each stage of the generated document and '
        "of the streaming writer's report, exact" + (
            '; each the difference of two whole runs of the driver (--repeat 2 minus --repeat 1: the stage procedures '
            'are inlined, no symbol to collect inside), in both copies' if whole else ''),
    ]
    if timed:
        first = args.dir / 'rounds' / f'{next(iter(timed))}-{args.name}.tsv'
        out.append(
            f'# time: scripts/bench.sh, {header_value(first, "repeat").split(";")[0]}, bound to CPU '
            f'{header_value(first, "load").split("bound to CPU: ")[-1]}; rounds {", ".join(timed)}, each the '
            'patched copy over the reference timed just before it'
        )
    out.append('measure\tcompiler\tcorpus\tstage\treference\tpatched\tspeedup\treference/B\tpatched/B\trounds\trepeat\tclaim')
    order = ['load', 'parse', 'load+parse', 'render', 'write', 'stream']
    for key in sorted(patched, key=lambda k: (k[0], order.index(k[2]))):
        if key not in reference:
            continue
        (p_ir, nbytes), (r_ir, _) = patched[key], reference[key]
        out.append(
            f'Ir\t{key[0]}\t{key[1]}\t{key[2]}\t{r_ir}\t{p_ir}\t{r_ir / p_ir:.3f}\t{r_ir / nbytes:.1f}\t'
            f'{p_ir / nbytes:.1f}\t-\t-\t-'
        )
    keys = sorted({k for ref_rates, _ in timed.values() for k in ref_rates})
    corpora = ['spec', 'generated', 'docs', 'docs+ext', 'report', 'report+null']
    for key in sorted(keys, key=lambda k: (k[0], corpora.index(k[1]), order.index(k[2]))):
        runs = [(r, rr[key], pr[key], pr[key] / rr[key]) for r, (rr, pr) in timed.items() if key in rr and key in pr]
        if not runs:
            continue
        if len(runs) == 1:
            r, a, b, s = runs[0]
            out.append(f'time\t{key[0]}\t{key[1]}\t{key[2]}\t{a:.1f}\t{b:.1f}\t{s:.3f}\t-\t-\t{r}\t-\tno')
            continue
        best = min(
            ((x, y) for i, x in enumerate(runs) for y in runs[i + 1 :]),
            key=lambda xy: abs(xy[0][3] - xy[1][3]) / min(xy[0][3], xy[1][3]),
        )
        (r1, a1, b1, s1), (r2, a2, b2, s2) = best
        repeat = abs(s1 - s2) / min(s1, s2) * 100
        claim = 'small' if key[1] not in LARGE else ('yes' if repeat <= 5 else 'no')
        out.append(
            f'time\t{key[0]}\t{key[1]}\t{key[2]}\t{(a1 + a2) / 2:.1f}\t{(b1 + b2) / 2:.1f}\t{(s1 + s2) / 2:.3f}\t-\t-\t'
            f'{r1},{r2}\t{repeat:.1f} %\t{claim}'
        )
    args.out.write_text('\n'.join(out) + '\n')
    text = []
    for r in timed:
        text.append(f'## round {r}: scripts/bench.sh in the copy {args.name}, --compare over {r}-{tref}.tsv\n')
        text.append((args.dir / 'rounds' / f'{r}-{args.name}.txt').read_text().replace(str(args.dir), 'DIR'))
    args.bench_out.write_text('\n'.join(text))
    print(f'wrote {args.out} and {args.bench_out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
