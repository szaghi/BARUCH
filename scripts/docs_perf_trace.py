#!/usr/bin/env python3
"""Trace every number of the performance analysis page to the committed data it comes from (plan szaghi/BARUCH#5,
step 3.2).

Usage: python3 -I scripts/docs_perf_trace.py [--page PATH] [--verbose]

The page (default docs/reference/performance-analysis.md) is read as its prose and its tables: code blocks, inline
code, the script block, HTML tags and link targets are left out (symbols, commands, flags and file names are not
results), and so are the dates (YYYY-MM-DD). Each remaining number is looked up, at the precision it is printed with,
in the committed data:

- the summaries (scripts/bench/profiles/*.tsv), the baselines (scripts/bench/baselines/*.tsv) and the experiments
  (scripts/bench/experiments/*.tsv), every numeric field;
- the tables that scripts/docs_perf_figures.py --tables computes from them (shares, ratios, per-byte values): what the
  page derives, traced through the script that derives it.

A number is traced when a data value printed with the same decimals (or the same significant digits, for a number in
exponent notation or with four significant digits) gives the same text; its sign and a thousands separator are
ignored. The few numbers that describe the method rather than a measurement (the versions of the tools, the
thresholds of the plan's gates, the parameters of a run) are listed in CONSTANTS below, each with its reason. The
script prints the counts and every untraced number with its line; exit status 0 when none is untraced, 1 otherwise.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PAGE = ROOT / 'docs' / 'reference' / 'performance-analysis.md'
DATA = [ROOT / 'scripts' / 'bench' / d for d in ('profiles', 'baselines', 'experiments')]

# numbers of the page that describe the method, not a measurement: value -> reason
CONSTANTS = {
    '16.2': 'gfortran version', '26.9': 'nvfortran version', '2026.2': 'ifx version', '0.31.2': 'cmark version',
    '3.22': 'valgrind version', '2026.6': 'VTune version', '13900': 'CPU model (i9-13900KF)', '2': 'a count in words',
    '95': 'attribution threshold of the plan (95 %)', '80': 'gap-explanation threshold of the plan (80 %)',
    '5': 'repeat threshold of D4 (5 %)', '3': 'backlog threshold of the plan (3 %)', '0.5': 'smallest node of a call tree (%)',
    '40': 'summary rows and --separate-callers depth', '500': "DHAT's short-lived threshold (instructions)",
    '0.1': 'massif threshold (%) / a size of the scaling run (MB)', '10': 'sizes of the scaling run (MB) / repetitions',
    '100': 'a size of the scaling run (MB) / a percentage base', '8': 'scaling linearity bounds (8-12)',
    '12': 'scaling linearity bounds (8-12) / tree levels', '48': 'simulated D1 size (KiB)', '36': 'simulated LL size (MiB)',
    '43': 'memory WSL2 gives (GB)', '652': 'CommonMark examples', '15': 'built-in extensions', '20': 'top rows listed',
    '0.9': 'regression band of the plan (0.90-1.10)', '1.1': 'regression band of the plan (0.90-1.10)',
    '6': 'corpus sizes of D4 (6-10 MB)', '256': 'initial writer buffer (bytes)', '1': 'a count in words',
    '0': 'a count in words', '4': 'runs at a time / a count in words', '9': 'tree depth drawn', '99.5': 'pass-through node of '
    'an icicle (%)', '7': 'a count in words', '11': 'Latin-1 bytes of the docs corpus, counted in 2.1 (block B2 log)',
    '168129': 'offset of the Latin-1 bytes, measured in 2.1 (block B2 log)', '2.6': 'cmark time ratio of 7.1 '
    '(docs/reference/performance.md)', '3.2': 'cmark time ratio of 7.1 (docs/reference/performance.md)',
}
DATE = re.compile(r'\b\d{4}-\d{2}-\d{2}(-\d+)?\b')
NUMBER = re.compile(r'(?<![\w.])(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?(?:e[-+]?\d+)?)(?![\w.]*\w)')


def page_text(path: Path) -> list[tuple[int, str]]:
    """The page's lines of prose and tables, with what is not a result removed."""
    out: list[tuple[int, str]] = []
    fence = False
    script = False
    for n, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
        if line.startswith('```'):
            fence = not fence
            continue
        if line.startswith('<script'):
            script = True
        if fence or script:
            if line.startswith('</script>'):
                script = False
            continue
        line = re.sub(r'\bin 10<sup>\d+</sup>', ' ', line)  # a ratio's unit: 3 in 10<sup>7</sup>
        line = re.sub(r'`[^`]*`', ' ', line)
        line = re.sub(r'<[^>]*>', ' ', line)
        line = re.sub(r'\]\([^)]*\)', '] ', line)
        line = re.sub(r'^#+ .*', ' ', line)  # headings: names, not results
        line = DATE.sub(' ', line)
        out.append((n, line))
    return out


def forms(value: str) -> set[str]:
    """The texts a data value can be printed as: 0 to 4 decimals, 2 to 4 significant digits."""
    try:
        v = float(value)
    except ValueError:
        return set()
    v = abs(v)
    if v != v or v == float('inf'):
        return set()
    out = {value.lstrip('+-')}
    for d in range(5):
        out.add(f'{v:.{d}f}')
    for g in (2, 3, 4):
        out.add(f'{v:.{g}g}')
    if v == int(v) and v < 1e15:
        out.add(str(int(v)))
    return out


def data_values(tables_text: str) -> set[str]:
    """Every printed form of every number of the committed data and of the generated tables."""
    values: set[str] = set()
    token = re.compile(r'[-+]?\d+(?:\.\d+)?(?:e[-+]?\d+)?')
    for d in DATA:
        for path in sorted(d.glob('*.tsv')) if d.is_dir() else []:
            for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
                for t in token.findall(line):
                    values |= forms(t)
    for t in token.findall(tables_text):
        values |= forms(t)
    return values


def main() -> int:
    """Trace the numbers of the page; print the untraced ones."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--page', type=Path, default=PAGE)
    parser.add_argument('--verbose', action='store_true', help='print every number with how it is traced')
    args = parser.parse_args()
    tables = subprocess.run([sys.executable, '-I', str(ROOT / 'scripts' / 'docs_perf_figures.py'), '--tables',
                             '--check'], capture_output=True, text=True, check=False, cwd=ROOT).stdout
    values = data_values(tables)
    counts = {'data': 0, 'constant': 0}
    untraced: list[tuple[int, str, str]] = []
    for n, line in page_text(args.page):
        for m in NUMBER.finditer(line):
            text = m.group(1).replace(',', '')
            if text in values:
                counts['data'] += 1
                how = 'data'
            elif text in CONSTANTS:
                counts['constant'] += 1
                how = f'constant: {CONSTANTS[text]}'
            else:
                untraced.append((n, text, line.strip()))
                how = 'UNTRACED'
            if args.verbose:
                print(f'{n:5d} {text:>14s}  {how}')
    for n, text, line in untraced:
        print(f'untraced: line {n}: {text}  | {line[:150]}')
    total = counts['data'] + counts['constant'] + len(untraced)
    shown = args.page.relative_to(ROOT) if args.page.resolve().is_relative_to(ROOT) else args.page
    print(f'docs_perf_trace: {total} numbers on {shown}: {counts["data"]} traced to the data '
          f'(summaries, baselines, experiments and the tables derived from them), {counts["constant"]} constants of '
          f'the method, {len(untraced)} untraced')
    return 1 if untraced else 0


if __name__ == '__main__':
    sys.exit(main())
