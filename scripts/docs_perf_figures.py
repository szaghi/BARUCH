#!/usr/bin/env python3
"""Draw the figures of the performance analysis from the committed profile summaries, and check them.

Usage: python3 -I scripts/docs_perf_figures.py [--check] [--tables] [--inventory]

The data are the summaries under scripts/bench/profiles/ (written by scripts/profile.sh --save, plan szaghi/BARUCH#5,
D3): for each compiler, corpus, stage and tool the latest one (by date, then by its -N suffix). Every figure is drawn
in the Rinko palette of docs/brand/tokens.json, twice, into docs/public/infographics/: NAME.svg on the day ground and
NAME-dark.svg on the night one (the page shows one of them, .baruch-day / .baruch-night), as
scripts/docs_infographics.py draws the other figures of the site.

Each figure belongs to a section of docs/reference/performance-analysis.md and attributes the instructions of a stage
to its parts; the section's attribution criterion is checked here too: --check exits 1 when a figure on disk differs
from what the data draw, when a summary the figure needs is missing, or when the parts attribute less than 95 % of the
stage's instructions on a corpus and compiler. --tables prints the tables of the page (Markdown), from the same data.
The output depends on the summaries alone: a second run changes nothing.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
TOKENS = ROOT / 'docs' / 'brand' / 'tokens.json'
OUT = ROOT / 'docs' / 'public' / 'infographics'
PROFILES = ROOT / 'scripts' / 'bench' / 'profiles'
BASELINES = ROOT / 'scripts' / 'bench' / 'baselines'
EXPERIMENTS = ROOT / 'scripts' / 'bench' / 'experiments'

SANS = "'IBM Plex Sans Variable', 'IBM Plex Sans', 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"
MONO = "'IBM Plex Mono', 'DejaVu Sans Mono', Menlo, Consolas, monospace"
SANS_EM = 0.56  # mean advance of a sans character, in em: for sizing boxes around labels, generously

COMPILERS = ('gfortran', 'nvfortran', 'ifx')
CORPORA = ('spec', 'generated', 'docs')
STAGES = ('load', 'parse', 'render', 'write', 'stream', 'all')
TOOLS = ('cachegrind', 'dhat', 'massif', 'nsys', 'vtune', 'phases', 'callers', 'tree')
NAME = re.compile(r'^(?P<date>\d{4}-\d{2}-\d{2})-(?P<compiler>gfortran|nvfortran|ifx|cmark|match)-(?P<corpus>.+?)-'
                  rf'(?P<stage>{"|".join(STAGES)})(?:-(?P<tool>{"|".join(TOOLS)}))?(?:-(?P<n>\d+))?\.tsv$')
THRESHOLD = 95.0  # % of a stage's instructions its parts must attribute (plan szaghi/BARUCH#5, phase 2)


class DataError(Exception):
    """A summary is missing or does not hold what a figure needs."""


@dataclass
class Table:
    """A summary: its header lines and its rows."""

    path: Path
    meta: dict[str, str] = field(default_factory=dict)
    columns: list[str] = field(default_factory=list)
    rows: list[dict[str, str]] = field(default_factory=list)

    @property
    def total(self) -> int:
        """The instructions collected (the first number of the total line)."""
        m = re.match(r'(\d+) ', self.meta.get('total', ''))
        if not m:
            raise DataError(f'{self.path.name}: no total')
        return int(m.group(1))

    def number(self, pattern: str) -> int:
        """A number of the total line, by a regular expression with one group."""
        m = re.search(pattern, self.meta.get('total', ''))
        if not m:
            raise DataError(f'{self.path.name}: no {pattern!r} in the total line')
        return int(m.group(1))

    @property
    def nbytes(self) -> int:
        """The bytes of the input document."""
        m = re.search(r', (\d+) bytes', self.meta.get('corpus', ''))
        if not m:
            raise DataError(f'{self.path.name}: no corpus size')
        return int(m.group(1))

    def driver(self, key: str) -> int:
        """A count of the driver's line in the header (`driver: stage ... KEY N ...`)."""
        words = self.meta.get('driver', '').split()
        for k, w in enumerate(words[:-1]):
            if w == key:
                return int(words[k + 1])
        raise DataError(f'{self.path.name}: no {key} in the driver line')

    def calls(self, name: str) -> int:
        """The calls of a count row of a phases table."""
        return int(self.row('count', name)['calls'])

    def row(self, kind: str, name: str) -> dict[str, str]:
        """The row of a phases table with this kind and name."""
        for r in self.rows:
            if r.get('kind') == kind and r.get('name') == name:
                return r
        raise DataError(f'{self.path.name}: no {kind} row {name}')

    def ir(self, kind: str, name: str) -> int:
        """The instructions of a phase or group row."""
        return int(self.row(kind, name)['Ir'])


def read_table(path: Path) -> Table:
    """Read a summary."""
    t = Table(path)
    for line in path.read_text(encoding='utf-8').splitlines():
        if line.startswith('# '):
            key, _, value = line[2:].partition(': ')
            t.meta[key] = value
        elif not t.columns:
            t.columns = line.split('\t')
        elif line:
            t.rows.append(dict(zip(t.columns, line.split('\t'), strict=False)))
    return t


def latest() -> dict[tuple[str, str, str, str], Path]:
    """The latest summary of each (compiler, corpus, stage, tool); tool '' for callgrind."""
    found: dict[tuple[str, str, str, str], tuple[tuple[str, int], Path]] = {}
    for path in sorted(PROFILES.glob('*.tsv')) if PROFILES.is_dir() else []:
        m = NAME.match(path.name)
        if not m:
            continue
        key = (m.group('compiler'), m.group('corpus'), m.group('stage'), m.group('tool') or '')
        order = (m.group('date'), int(m.group('n') or 1))
        if key not in found or order > found[key][0]:
            found[key] = (order, path)
    return {k: v[1] for k, v in found.items()}


class Data:
    """The summaries, read on demand."""

    def __init__(self) -> None:
        self.paths = latest()
        self.cache: dict[Path, Table] = {}
        self.used: set[Path] = set()

    def get(self, compiler: str, corpus: str, stage: str, tool: str = '') -> Table:
        """The summary of a run."""
        key = (compiler, corpus, stage, tool)
        if key not in self.paths:
            raise DataError(f'no summary {compiler}-{corpus}-{stage}{"-" + tool if tool else ""} in '
                            f'{PROFILES.relative_to(ROOT)}')
        path = self.paths[key]
        self.used.add(path)
        if path not in self.cache:
            self.cache[path] = read_table(path)
        return self.cache[path]


def attr(value: str) -> str:
    """An attribute value, escaped."""
    return escape(value, {'"': '&quot;'})


class Svg:
    """An SVG document under construction, in one palette."""

    def __init__(self, width: int, height: int, colors: dict[str, str], label: str) -> None:
        self.width, self.height, self.c = width, height, colors
        self.parts: list[str] = [
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}" '
            f'role="img" aria-label="{attr(label)}">',
            f'<title>{escape(label)}</title>',
            f'<rect width="{width}" height="{height}" rx="14" fill="{colors["ground"]}"/>',
        ]

    def rect(self, x: float, y: float, w: float, h: float, fill: str, opacity: float = 1.0,
             stroke: str | None = None, rx: float = 0) -> None:
        """A rectangle in a palette role, with an opacity."""
        s = f' stroke="{self.c[stroke]}" stroke-width="1"' if stroke else ''
        o = f' fill-opacity="{opacity:g}"' if opacity < 1 else ''
        self.parts.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="{rx:g}" '
                          f'fill="{self.c[fill]}"{o}{s}/>')

    def text(self, x: float, y: float, content: str, size: float = 13, color: str = 'ink', weight: int = 400,
             anchor: str = 'start', mono: bool = False) -> None:
        """A line of text."""
        family = MONO if mono else SANS
        self.parts.append(f'<text x="{x:.1f}" y="{y:.1f}" font-family="{attr(family)}" font-size="{size:g}" '
                          f'font-weight="{weight}" text-anchor="{anchor}" fill="{self.c[color]}">'
                          f'{escape(content)}</text>')

    def line(self, x1: float, y1: float, x2: float, y2: float, color: str = 'line', width: float = 1.0) -> None:
        """A straight line."""
        self.parts.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="{self.c[color]}" '
                          f'stroke-width="{width:g}"/>')

    def render(self) -> str:
        """The document."""
        return '\n'.join(self.parts) + '\n</svg>\n'


def sans_width(text: str, size: float) -> float:
    """An upper estimate of the width of a sans run."""
    return len(text) * SANS_EM * size


# the fills of the parts of a stacked bar, in order: palette role and opacity
FILLS = (('acc', 1.0), ('mesh', 1.0), ('link', 0.45), ('ink', 0.85), ('muted', 0.55), ('acc', 0.3), ('line', 1.0),
         ('mesh', 0.45))


@dataclass
class Bar:
    """One stacked bar: a label and the values of its parts."""

    label: str
    values: list[float]
    note: str = ''


def stacked(colors: dict[str, str], title: str, label: str, parts: list[str], bars: list[Bar], unit: str,
            groups: int = 3, total_w: int = 96) -> str:
    """Horizontal stacked bars, one per row, a gap after every `groups` rows; the legend above, totals (and the bars'
    notes) at the right, in `total_w` pixels."""
    margin, width_all, label_w, bar_h, row_gap, group_gap = 24, 840, 150, 20, 8, 14
    legend_y = margin + 34
    # the legend, wrapped
    x, y, items = margin, legend_y, []
    for k, name in enumerate(parts):
        w = 18 + sans_width(name, 12) + 18
        if x + w > width_all - margin:
            x, y = margin, y + 22
        items.append((x, y, k, name))
        x += w
    top = y + 26
    height_all = round(top + len(bars) * (bar_h + row_gap) + (len(bars) - 1) // groups * group_gap + 40)
    svg = Svg(width_all, height_all, colors, label)
    svg.text(margin, margin + 12, title, size=12, color='muted', weight=600)
    for x, y, k, name in items:
        role, op = FILLS[k % len(FILLS)]
        svg.rect(x, y - 10, 12, 12, role, op, rx=2)
        svg.text(x + 18, y, name, size=12, color='ink')
    scale_max = max(sum(b.values) for b in bars) or 1.0
    x0, x1 = margin + label_w, width_all - margin - total_w
    per = (x1 - x0) / scale_max
    y = top
    for i, b in enumerate(bars):
        if i and i % groups == 0:
            y += group_gap
        svg.text(x0 - 10, y + bar_h * 0.72, b.label, size=12.5, color='ink', anchor='end')
        x = x0
        for k, v in enumerate(b.values):
            w = v * per
            if w <= 0:
                continue
            role, op = FILLS[k % len(FILLS)]
            svg.rect(x, y, w, bar_h, role, op, stroke="ground")
            x += w
        total = sum(b.values)
        svg.text(x + 8, y + bar_h * 0.72, f'{total:.4g} {unit}' + (f'  {b.note}' if b.note else ''), size=12,
                 color='muted')
        y += bar_h + row_gap
    # the axis: 0 and the scale's maximum
    svg.line(x0, top - 6, x0, y - row_gap + 4, 'line')
    svg.text(x0, y + 14, '0', size=11, color='muted', anchor='middle')
    return svg.render()


# the parse (step 2.1): the load stage whole, then the phases of the parse stage
PARSE_PHASES = ('blocks', 'inlines', 'references', 'post_process', 'compaction')
PARSE_PARTS = ('load', 'blocks', 'inlines', 'references', 'compaction', 'other (post-process, setup, rest)')


def parse_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus and compiler: the instructions of the load and of each phase of the parse, and the attribution."""
    rows = []
    for corpus in CORPORA:
        for compiler in COMPILERS:
            load = data.get(compiler, corpus, 'load', 'phases')
            parse = data.get(compiler, corpus, 'parse', 'phases')
            if load.nbytes != parse.nbytes:
                raise DataError(f'{compiler} {corpus}: the load and the parse were run on different inputs')
            phases = {p: parse.ir('phase', p) for p in PARSE_PHASES}
            other = parse.total - sum(phases.values())
            total = load.total + parse.total
            named = load.total + sum(phases.values())
            rows.append({
                'corpus': corpus, 'compiler': compiler, 'bytes': parse.nbytes, 'load': load.total,
                'sanitize': load.ir('phase', 'sanitize'), 'index_lines': load.ir('phase', 'index_lines'),
                **phases, 'setup': parse.ir('phase', 'setup'), 'rest': parse.ir('phase', 'rest'), 'other': other,
                'total': total, 'attributed': 100.0 * named / total,
                'validation': load.ir('group', 'validation') + parse.ir('group', 'validation'),
                'accessors': load.ir('group', 'accessors') + parse.ir('group', 'accessors'),
                'runtime': load.ir('group', 'runtime') + parse.ir('group', 'runtime'),
                'libc': load.ir('group', 'libc') + parse.ir('group', 'libc'),
                'allocator': load.ir('group', 'allocator') + parse.ir('group', 'allocator'),
                'copies': load.ir('group', 'copies') + parse.ir('group', 'copies'),
            })
    return rows


def parse_figure(data: Data, colors: dict[str, str]) -> str:
    """The parse by phase, instructions per input byte, per corpus and compiler."""
    bars = []
    for r in parse_rows(data):
        n = float(r['bytes'])
        values = [r['load'] / n] + [r[p] / n for p in ('blocks', 'inlines', 'references', 'compaction')]
        values.append((r['post_process'] + r['other']) / n)
        bars.append(Bar(f'{r["corpus"]} · {r["compiler"]}', values))
    return stacked(colors, 'THE PARSE (LOAD + PARSE), BY PHASE: INSTRUCTIONS PER INPUT BYTE', 'The parse of each '
                   'corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: load, block '
                   'parsing, inline parsing, references, compaction, other', list(PARSE_PARTS), bars, 'Ir/B')


def parse_tables(data: Data) -> str:
    """The tables of the section "The parse"."""
    rows = parse_rows(data)
    out = ['| Corpus | Compiler | Ir/B | load | blocks | inlines | references | post-process | compaction | '
           'attributed |', '|---|---|--:|--:|--:|--:|--:|--:|--:|--:|']
    for r in rows:
        n = float(r['bytes'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["total"] / n:.1f} | ' + ' | '.join(
            f'{r[p] / n:.1f}' for p in ('load', 'blocks', 'inlines', 'references', 'post_process', 'compaction'))
            + f' | {r["attributed"]:.2f} % |')
    out += ['', '| Corpus | Compiler | sanitise | index_lines | validation | accessors | runtime | libc | allocator | '
            'copies |', '|---|---|--:|--:|--:|--:|--:|--:|--:|--:|']
    for r in rows:
        t = float(r['total'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | ' + ' | '.join(
            f'{100 * r[p] / t:.1f} %' for p in ('sanitize', 'index_lines', 'validation', 'accessors', 'runtime',
                                                 'libc', 'allocator', 'copies')) + ' |')
    for compiler in COMPILERS:
        out += ['', top_table(data, compiler, 'generated', 'parse')]
    return '\n'.join(out)


def top_table(data: Data, compiler: str, corpus: str, stage: str, k: int = 20) -> str:
    """The k functions of a stage with the most exclusive instructions (its callgrind summary)."""
    t = data.get(compiler, corpus, stage)
    out = [f'| # | Function ({compiler}) | Object | Exclusive | Ir/B | Calls/B |', '|--:|---|---|--:|--:|--:|']
    for i, r in enumerate([r for r in t.rows if not r['function'].startswith('other (')][:k], 1):
        out.append(f'| {i} | `{r["function"]}` | {r["object"]} | {100 * int(r["exclusive"]) / t.total:.2f} % | '
                   f'{float(r["exclusive/byte"]):.4g} | {float(r["calls/byte"]):.3g} |')
    return '\n'.join(out)


def parse_check(data: Data) -> list[str]:
    """The rows whose phases attribute less than the threshold."""
    return [f'parse {r["corpus"]} {r["compiler"]}: {r["attributed"]:.2f} %' for r in parse_rows(data)
            if float(r['attributed']) < THRESHOLD]


GROUPS = ('validation', 'accessors', 'runtime', 'libc', 'allocator', 'copies')


def group_table(rows: list[dict[str, object]], first: tuple[str, ...] = ()) -> list[str]:
    """The groups of each row as shares of its total (and the shares of the phases named in `first`)."""
    names = first + GROUPS
    out = ['| Corpus | Compiler | ' + ' | '.join(names) + ' |', '|---|---|' + '--:|' * len(names)]
    for r in rows:
        t = float(r['total'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | ' + ' | '.join(f'{100 * r[p] / t:.1f} %' for p in names)
                   + ' |')
    return out


# rendering (step 2.2): the phases of the render stage
RENDER_PHASES = ('walk', 'nodes', 'escaping', 'buffer', 'hooks', 'document')
RENDER_PARTS = ('walk (walk_step)', 'nodes (render_core)', 'escaping', 'buffer (put)', 'hooks', 'other (result, rest)')


def render_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus and compiler: the instructions of each phase of the render, the counts, the attribution."""
    rows = []
    for corpus in CORPORA:
        for compiler in COMPILERS:
            t = data.get(compiler, corpus, 'render', 'phases')
            phases = {p: t.ir('phase', p) for p in RENDER_PHASES}
            named = sum(phases[p] for p in ('walk', 'nodes', 'escaping', 'buffer', 'hooks'))
            rows.append({
                'corpus': corpus, 'compiler': compiler, 'bytes': t.nbytes, 'total': t.total, **phases,
                'other': t.total - named, 'attributed': 100.0 * named / t.total,
                'output': t.driver('output'), 'nodes_n': t.driver('nodes'),
                'allocations': t.calls('buffer_allocations'), 'events': t.calls('events'),
                **{g: t.ir('group', g) for g in GROUPS},
            })
    return rows


def render_figure(data: Data, colors: dict[str, str]) -> str:
    """The render by phase, instructions per input byte, per corpus and compiler."""
    bars = []
    for r in render_rows(data):
        n = float(r['bytes'])
        bars.append(Bar(f'{r["corpus"]} · {r["compiler"]}',
                        [r[p] / n for p in ('walk', 'nodes', 'escaping', 'buffer', 'hooks')] + [r['other'] / n]))
    return stacked(colors, 'RENDERING (THE TREE TO HTML), BY PHASE: INSTRUCTIONS PER INPUT BYTE', 'The rendering of '
                   'each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: the walk, the '
                   'per-node code, escaping, the output buffer, the extension hooks, other', list(RENDER_PARTS), bars,
                   'Ir/B')


def render_tables(data: Data) -> str:
    """The tables of the section "Rendering"."""
    rows = render_rows(data)
    out = ['| Corpus | Compiler | Ir/B | walk | nodes | escaping | buffer | hooks | other | attributed | events/B | '
           'Ir/event | buffer allocations | per MB of output |', '|---|---|' + '--:|' * 12]
    for r in rows:
        n = float(r['bytes'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["total"] / n:.1f} | ' + ' | '.join(
            f'{r[p] / n:.1f}' for p in ('walk', 'nodes', 'escaping', 'buffer', 'hooks', 'other'))
            + f' | {r["attributed"]:.2f} % | {r["events"] / n:.4f} | {r["total"] / r["events"]:.0f} | '
              f'{r["allocations"]} | {r["allocations"] / (r["output"] / 1e6):.2f} |')
    out += [''] + group_table(rows)
    for compiler in COMPILERS:
        out += ['', top_table(data, compiler, 'generated', 'render', 10)]
    return '\n'.join(out)


def render_check(data: Data) -> list[str]:
    """The rows whose phases attribute less than the threshold."""
    return [f'render {r["corpus"]} {r["compiler"]}: {r["attributed"]:.2f} %' for r in render_rows(data)
            if float(r['attributed']) < THRESHOLD]


# writing (step 2.3): the tree writer's phases, and the streaming writer's by block kind
WRITE_PHASES = ('traversal', 'escaping', 'read_back', 'output', 'style', 'hooks')
WRITE_PARTS = ('traversal', 'escaping (escape_text...)', 'read-back checks', 'output (put, emit)', 'style',
               'hooks (offer)', 'other')


def write_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus and compiler: the instructions of each phase of the tree writer, the counts, the attribution."""
    rows = []
    for corpus in CORPORA:
        for compiler in COMPILERS:
            t = data.get(compiler, corpus, 'write', 'phases')
            phases = {p: t.ir('phase', p) for p in WRITE_PHASES}
            named = sum(phases.values())
            rows.append({
                'corpus': corpus, 'compiler': compiler, 'bytes': t.nbytes, 'total': t.total, **phases,
                'other': t.total - named, 'attributed': 100.0 * named / t.total,
                'text': t.driver('text'), 'output_bytes': t.driver('output'),
                'allocations': t.calls('buffer_allocations'), 'retries': t.calls('retries'),
                'first_passes': t.calls('first_passes'),
                **{g: t.ir('group', g) for g in GROUPS},
            })
    return rows


def write_figure(data: Data, colors: dict[str, str]) -> str:
    """The tree writer by phase, instructions per input byte, per corpus and compiler."""
    bars = []
    for r in write_rows(data):
        n = float(r['bytes'])
        bars.append(Bar(f'{r["corpus"]} · {r["compiler"]}', [r[p] / n for p in WRITE_PHASES] + [r['other'] / n]))
    return stacked(colors, 'THE TREE WRITER (THE TREE TO MARKDOWN), BY PHASE: INSTRUCTIONS PER INPUT BYTE', 'The '
                   'tree writer on each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: '
                   'traversal, escaping, read-back checks, output, style, hooks, other', list(WRITE_PARTS), bars,
                   'Ir/B')


STREAM_PHASES = ('heading', 'paragraph', 'list', 'code_block', 'table', 'flush', 'session')
# the blocks each phase writes, by the counts of the summary: list = the lists and their items
STREAM_BLOCKS = {'heading': ('heading',), 'paragraph': ('paragraph',), 'list': ('begin_list', 'item'),
                 'code_block': ('code_block',), 'table': ('table_row',), 'flush': ('flushes',)}


def stream_rows(data: Data) -> list[dict[str, object]]:
    """Per compiler and sink: the instructions of each phase of the streaming writer and its block counts."""
    rows = []
    # the flushes that write: gfortran calls `output` only then (the test of an empty buffer inlined), nvfortran and ifx
    # also for the closing calls with nothing to write; the same report has the same writes, the fewest calls counted
    writes = min(data.get(c, k, 'stream', 'phases').calls('flushes') for c in COMPILERS for k in ('report', 'report+null'))
    for compiler in COMPILERS:
        for sink, corpus in (('file', 'report'), ('null', 'report+null')):
            t = data.get(compiler, corpus, 'stream', 'phases')
            phases = {p: t.ir('phase', p) for p in STREAM_PHASES}
            blocks = {p: sum(t.calls(c) for c in cs) for p, cs in STREAM_BLOCKS.items()}
            blocks['flush'] = writes
            named = sum(phases.values())
            rows.append({'compiler': compiler, 'sink': sink, 'bytes': t.nbytes, 'total': t.total, **phases,
                         'blocks': blocks, 'other': t.total - named, 'attributed': 100.0 * named / t.total,
                         **{g: t.ir('group', g) for g in GROUPS + ('escaping', 'lines', 'buffer')}})
    return rows


def stream_figure(data: Data, colors: dict[str, str]) -> str:
    """The streaming writer by phase, instructions per byte of the report, per compiler and sink."""
    bars = []
    for r in stream_rows(data):
        n = float(r['bytes'])
        bars.append(Bar(f'{r["compiler"]} · {r["sink"]}', [r[p] / n for p in STREAM_PHASES[:-1]]
                        + [(r['session'] + r['other']) / n]))
    return stacked(colors, 'THE STREAMING WRITER (THE 9.5 MB REPORT), BY BLOCK KIND: INSTRUCTIONS PER BYTE WRITTEN',
                   'The streaming writer writing its report by block kind, instructions per byte written, for '
                   'gfortran, nvfortran and ifx, into a file and into /dev/null: headings, paragraphs, lists, code '
                   'blocks, the table, the flushes, other', ['heading', 'paragraph', 'list', 'code block', 'table',
                                                             'flush', 'other'], bars, 'Ir/B', groups=2)


def write_tables(data: Data) -> str:
    """The tables of the section "Writing"."""
    rows = write_rows(data)
    out = ['| Corpus | Compiler | Ir/B | traversal | escaping | read-back | output | style | hooks | other | '
           'attributed | escaping Ir per text byte | retries | buffer allocations per MB |', '|---|---|' + '--:|' * 12]
    for r in rows:
        n = float(r['bytes'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["total"] / n:.1f} | ' + ' | '.join(
            f'{r[p] / n:.1f}' for p in WRITE_PHASES + ('other',))
            + f' | {r["attributed"]:.2f} % | {(r["escaping"] + r["read_back"]) / r["text"]:.1f} | {r["retries"]} | '
              f'{r["allocations"] / (r["output_bytes"] / 1e6):.0f} |')
    out += [''] + group_table(rows)
    for compiler in COMPILERS:
        out += ['', top_table(data, compiler, 'generated', 'write', 10)]
    srows = stream_rows(data)
    out += ['', '| Compiler | Sink | Ir/B | ' + ' | '.join(STREAM_PHASES) + ' | attributed |',
            '|---|---|' + '--:|' * (len(STREAM_PHASES) + 2)]
    for r in srows:
        n = float(r['bytes'])
        out.append(f'| {r["compiler"]} | {r["sink"]} | {r["total"] / n:.1f} | '
                   + ' | '.join(f'{r[p] / n:.2f}' for p in STREAM_PHASES) + f' | {r["attributed"]:.2f} % |')
    kinds = [k for k in STREAM_BLOCKS]
    label = {'heading': 'heading', 'paragraph': 'paragraph', 'list': 'list or item', 'code_block': 'code block',
             'table': 'table row', 'flush': 'flush'}
    out += ['', '| Compiler | Sink | ' + ' | '.join(f'Ir per {label[k]}' for k in kinds) + ' |',
            '|---|---|' + '--:|' * len(kinds)]
    for r in srows:
        out.append(f'| {r["compiler"]} | {r["sink"]} | '
                   + ' | '.join(f'{r[k] / r["blocks"][k]:.0f}' for k in kinds) + ' |')
    out += [''] + ['| Compiler | Sink | ' + ' | '.join(GROUPS + ('escaping', 'lines', 'buffer')) + ' |',
                   '|---|---|' + '--:|' * (len(GROUPS) + 3)]
    for r in srows:
        t = float(r['total'])
        out.append(f'| {r["compiler"]} | {r["sink"]} | '
                   + ' | '.join(f'{100 * r[g] / t:.1f} %' for g in GROUPS + ('escaping', 'lines', 'buffer')) + ' |')
    return '\n'.join(out)


def write_check(data: Data) -> list[str]:
    """The rows whose phases attribute less than the threshold (the tree writer and the streaming writer)."""
    short = [f'write {r["corpus"]} {r["compiler"]}: {r["attributed"]:.2f} %' for r in write_rows(data)
             if float(r['attributed']) < THRESHOLD]
    return short + [f'stream {r["compiler"]} {r["sink"]}: {r["attributed"]:.2f} %' for r in stream_rows(data)
                    if float(r['attributed']) < THRESHOLD]


# the extensions (step 2.4): each alone on the docs corpus, all together, and the no-op extension of the driver
EXTENSIONS = ('table', 'strikethrough', 'tasklist', 'autolink', 'alert', 'footnote', 'container', 'math',
              'frontmatter', 'anchor', 'attrs', 'import', 'toc', 'fence_title', 'underline')
ALL = 'docs+' + '+'.join(EXTENSIONS)


def extension_rows(data: Data, compiler: str) -> list[dict[str, object]]:
    """The parse and render instructions of the docs corpus with each extension, all of them, over none."""
    base = {st: data.get(compiler, 'docs', st) for st in ('parse', 'render')}
    rows = []
    for name, corpus in [(e, f'docs+{e}') for e in EXTENSIONS] + [('all 15', ALL), ('noop', 'docs+noop')]:
        tool = 'phases' if name == 'noop' else ''
        t = {st: data.get(compiler, corpus, st, tool) for st in ('parse', 'render')}
        if t['parse'].nbytes != base['parse'].nbytes:
            raise DataError(f'{compiler} {corpus}: not the docs corpus of the run without extensions')
        rows.append({'name': name, 'bytes': base['parse'].nbytes,
                     'parse': t['parse'].total - base['parse'].total, 'render': t['render'].total - base['render'].total,
                     'parse0': base['parse'].total, 'render0': base['render'].total})
    return rows


def dispatch_rows(data: Data) -> list[dict[str, object]]:
    """The no-op extension against none, by phase: the dispatch cost per line, per trigger, per rendered event."""
    rows = []
    for corpus in CORPORA:
        for compiler in COMPILERS:
            p0, p1 = data.get(compiler, corpus, 'parse', 'phases'), data.get(compiler, f'{corpus}+noop', 'parse', 'phases')
            r0, r1 = data.get(compiler, corpus, 'render', 'phases'), data.get(compiler, f'{corpus}+noop', 'render',
                                                                                  'phases')
            blocks = p1.ir('phase', 'blocks') - p0.ir('phase', 'blocks')
            inlines = p1.ir('phase', 'inlines') - p0.ir('phase', 'inlines')
            parse = p1.total - p0.total
            render = r1.total - r0.total
            rows.append({'corpus': corpus, 'compiler': compiler, 'bytes': p0.nbytes, 'lines': p1.driver('lines'),
                         'triggers': p1.calls('inline_start_calls'), 'block_starts': p1.calls('block_start_calls'),
                         'events': r1.calls('hook_calls'), 'blocks': blocks, 'inlines': inlines, 'parse': parse,
                         'render': render, 'hooks_render': r1.ir('phase', 'hooks')})
    return rows


def extensions_figure(data: Data, colors: dict[str, str]) -> str:
    """Each extension's cost on the docs corpus, gfortran: parse and render instructions over none, per input byte."""
    bars = []
    for r in extension_rows(data, 'gfortran'):
        n = float(r['bytes'])
        p, q = r['parse'] / n, r['render'] / n
        note = '' if p >= 0 and q >= 0 else f'(parse {p:+.3g}, render {q:+.3g})'
        bars.append(Bar(r['name'], [max(p, 0.0), max(q, 0.0)], note))
    return stacked(colors, 'THE EXTENSIONS ON THE DOCS CORPUS (GFORTRAN): INSTRUCTIONS PER INPUT BYTE OVER NONE',
                   'The cost of each extension registered alone on the docs corpus, all 15 together and the no-op '
                   'extension, gfortran: parse and render instructions per input byte over the run without '
                   'extensions', ['parse', 'render'], bars, 'Ir/B', groups=len(bars))


def extensions_tables(data: Data) -> str:
    """The tables of the section "Extensions"."""
    out = []
    per = {c: extension_rows(data, c) for c in COMPILERS}
    out += ['| Extension | ' + ' | '.join(f'{c} parse | {c} render' for c in COMPILERS) + ' |',
            '|---|' + '--:|' * (2 * len(COMPILERS))]
    for k, r0 in enumerate(per['gfortran']):
        cells = []
        for c in COMPILERS:
            r = per[c][k]
            cells += [f'{100 * r["parse"] / r["parse0"]:+.1f} %', f'{100 * r["render"] / r["render0"]:+.1f} %']
        out.append(f'| {r0["name"]} | ' + ' | '.join(cells) + ' |')
    out += ['', '| Compiler | sum of the 15 alone, parse | all 15 together, parse | difference | sum alone, render | '
            'together, render | difference |', '|---|--:|--:|--:|--:|--:|--:|']
    for c in COMPILERS:
        rows = per[c]
        single = [r for r in rows if r['name'] in EXTENSIONS]
        together = next(r for r in rows if r['name'] == 'all 15')
        n = float(together['bytes'])
        sp, sr = sum(r['parse'] for r in single), sum(r['render'] for r in single)
        out.append(f'| {c} | {sp / n:.1f} Ir/B | {together["parse"] / n:.1f} Ir/B | {(together["parse"] - sp) / n:+.1f} '
                   f'Ir/B | {sr / n:.1f} Ir/B | {together["render"] / n:.1f} Ir/B | '
                   f'{(together["render"] - sr) / n:+.1f} Ir/B |')
    out += ['', '| Corpus | Compiler | per line | per block_start call | per trigger | per rendered event | blocks + inlines '
            '/ parse delta | parse over none | render over none |', '|---|---|' + '--:|' * 7]
    for r in dispatch_rows(data):
        p0 = data.get(r['compiler'], r['corpus'], 'parse', 'phases').total
        r0 = data.get(r['compiler'], r['corpus'], 'render', 'phases').total
        out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["blocks"] / r["lines"]:.1f} | '
                   f'{r["blocks"] / r["block_starts"]:.1f} | '
                   + (f'{r["inlines"] / r["triggers"]:.1f}' if r['triggers'] else '-')
                   + f' | {r["render"] / r["events"]:.1f} | {100 * (r["blocks"] + r["inlines"]) / r["parse"]:.1f} % | '
                     f'{100 * r["parse"] / p0:+.2f} % | {100 * r["render"] / r0:+.2f} % |')
    return '\n'.join(out)


def extensions_check(data: Data) -> list[str]:
    """The no-op runs whose parse delta is not held by the blocks and the inlines (the attribution of the dispatch)."""
    short = []
    for r in dispatch_rows(data):
        if r['parse'] and 100.0 * (r['blocks'] + r['inlines']) / r['parse'] < THRESHOLD:
            short.append(f'noop {r["corpus"]} {r["compiler"]}: blocks + inlines '
                         f'{100.0 * (r["blocks"] + r["inlines"]) / r["parse"]:.2f} % of the parse delta')
    return short


# memory (step 2.5): allocations (dhat), the heap peak (massif), the allocator and the copies (phases groups)
MEM_STAGES = ('load', 'parse', 'render', 'write')


def memory_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus, compiler and stage (and the streaming writer per compiler): allocations, peak, allocator share."""
    rows = []
    cases = [(corpus, compiler, stage) for corpus in CORPORA for compiler in COMPILERS for stage in MEM_STAGES]
    cases += [('report', compiler, 'stream') for compiler in COMPILERS]
    for corpus, compiler, stage in cases:
        d = data.get(compiler, corpus, stage, 'dhat')
        m = data.get(compiler, corpus, stage, 'massif')
        ph = data.get(compiler, corpus, stage, 'phases')
        if not d.nbytes == m.nbytes == ph.nbytes:
            raise DataError(f'{compiler} {corpus} {stage}: dhat, massif and phases ran on different inputs')
        named = sum(int(r['bytes']) for r in d.rows if not r['site'].startswith('other ('))
        allocated = d.number(r'^(\d+) bytes allocated')
        rows.append({'corpus': corpus, 'compiler': compiler, 'stage': stage, 'bytes': d.nbytes,
                     'blocks': d.number(r'in (\d+) blocks'), 'allocated': allocated,
                     'short': d.number(r'(\d+) blocks at short-lived'), 'peak': m.number(r'peak heap (\d+) bytes'),
                     'total': ph.total, 'allocator': ph.ir('group', 'allocator'), 'copies': ph.ir('group', 'copies'),
                     'named': 100.0 * named / allocated if allocated else 100.0})
    return rows


def memory_figure(data: Data, colors: dict[str, str]) -> str:
    """Heap blocks allocated per input byte, by stage, per corpus and compiler."""
    rows = memory_rows(data)
    bars = []
    for corpus in CORPORA:
        for compiler in COMPILERS:
            rs = {r['stage']: r for r in rows if r['corpus'] == corpus and r['compiler'] == compiler}
            n = float(rs['parse']['bytes'])
            peak = max(rs[st]['peak'] for st in MEM_STAGES) / n
            bars.append(Bar(f'{corpus} · {compiler}', [rs[st]['blocks'] / n for st in MEM_STAGES],
                            f'peak heap {peak:.1f} B/B'))
    return stacked(colors, 'HEAP BLOCKS ALLOCATED PER INPUT BYTE, BY STAGE (ONE REPETITION EACH)', 'Heap blocks '
                   'allocated per input byte by each stage, load, parse, render and write, for each corpus and '
                   'gfortran, nvfortran and ifx, with the peak heap of the run per input byte',
                   list(MEM_STAGES), bars, 'blocks/B', total_w=230)


def site_table(t: Table, k: int = 10, by: str = 'blocks') -> str:
    """The k allocation sites of a dhat summary with the most blocks (or bytes)."""
    sites = sorted((r for r in t.rows if not r['site'].startswith('other (')), key=lambda r: -int(r[by]))[:k]
    out = ['| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |', '|--:|---|--:|--:|--:|--:|--:|']
    for i, r in enumerate(sites, 1):
        out.append(f'| {i} | `{r["site"]}` | {int(r["blocks"])} | {float(r["blocks/byte"]):.3g} | {int(r["bytes"])} | '
                   f'{float(r["bytes/byte"]):.3g} | {r["mean size"]} |')
    return '\n'.join(out)


def callers_table(t: Table, label: str = 'alloc', k: int = 10) -> str:
    """The k compiled functions of a callers summary calling the entry points `label` most."""
    col = f'{label} calls'
    rows = sorted((r for r in t.rows if r['function'] != 'not owned' and not r['function'].startswith('other (')),
                  key=lambda r: (-int(r[col]), r['function']))[:k]
    out = [f'| # | Function | {label} calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |',
           '|--:|---|--:|--:|--:|--:|']
    for i, r in enumerate(rows, 1):
        out.append(f'| {i} | `{r["function"]}` | {int(r[col]) / t.nbytes:.3g} | {int(r["copy calls"]) / t.nbytes:.3g} | '
                   f'{100 * int(r["charged"]) / t.total:.2f} % | {float(r["own %"]):.2f} % |')
    return '\n'.join(out)


def memory_tables(data: Data) -> str:
    """The tables of the section "Memory"."""
    rows = memory_rows(data)
    head = ['| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | '
            'allocator + copies | peak heap, B/B | sites named |', '|---|---|---|' + '--:|' * 9]
    out: list[str] = []
    for corpus in CORPORA + ('report',):
        out += [''] + head
        for r in [r for r in rows if r['corpus'] == corpus]:
            n, t = float(r['bytes']), float(r['total'])
            out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["stage"]} | {r["blocks"] / n:.4g} | '
                       f'{r["allocated"] / n:.3g} | {r["allocated"] / r["blocks"]:.0f} B | '
                       f'{100 * r["short"] / r["blocks"]:.0f} % | {100 * r["allocator"] / t:.1f} % | '
                       f'{100 * r["copies"] / t:.1f} % | {100 * (r["allocator"] + r["copies"]) / t:.1f} % | '
                       f'{r["peak"] / n:.2f} | {r["named"]:.1f} % |')
    for compiler in COMPILERS:
        for stage in ('parse', 'write'):
            out += ['', f'{compiler} {stage}:', '', site_table(data.get(compiler, 'generated', stage, 'dhat'))]
    for compiler in COMPILERS:
        for stage in ('parse', 'render', 'write'):
            out += ['', f'{compiler} {stage} callers:', '', callers_table(data.get(compiler, 'generated', stage,
                                                                                    'callers'))]
    # the tree's memory per node: the heap at the parse's peak held by the document's storage
    out += ['', '| Corpus | Compiler | peak heap of the parse | per input byte | nodes | document storage at the peak | '
            'per node | input copies at the peak |', '|---|---|--:|--:|--:|--:|--:|--:|']
    for corpus in CORPORA:
        for compiler in COMPILERS:
            m = data.get(compiler, corpus, 'parse', 'massif')
            nodes = m.driver('nodes')
            peak = m.number(r'peak heap (\d+) bytes')
            store = copies = 0
            for r in m.rows:
                site = r['site']
                # the input's copies: the driver's buffer (read_whole; nvfortran's frame unnamed), the document's
                # source (set_source), the parser's own copies (start of blocks and inlines)
                if re.search(r'(set_source|read_whole|(blocks|inlines)\S*start\b|_start_ |allocator or runtime only)',
                             site):
                    copies += int(r['bytes at the peak'])
                elif 'baruch_document.F90' in site:
                    store += int(r['bytes at the peak'])
            out.append(f'| {corpus} | {compiler} | {peak / 2**20:.1f} MiB | {peak / m.nbytes:.2f} | {nodes} | '
                       f'{store / 2**20:.1f} MiB | {store / nodes:.0f} B | {copies / m.nbytes:.2f} B/B |')
    return '\n'.join(out)


def memory_check(data: Data) -> list[str]:
    """The stages whose instructions are not all owned by compiled procedures (the callers summaries: who pays for the
    allocator and the copies)."""
    short = []
    cases = [(c, k, st) for c in CORPORA for k in COMPILERS for st in MEM_STAGES] + [('report', k, 'stream')
                                                                                      for k in COMPILERS]
    for corpus, compiler, stage in cases:
        t = data.get(compiler, corpus, stage, 'callers')
        unowned = int(next(r for r in t.rows if r['function'] == 'not owned')['own'])
        owned = 100.0 * (t.total - unowned) / t.total
        if owned < THRESHOLD:
            short.append(f'memory {corpus} {compiler} {stage}: {owned:.2f} % owned by compiled procedures')
    return short


# scaling (step 2.6): bench.sh --sizes baselines (MB/s against size) and cachegrind per stage
SIZE = re.compile(r'^generated-(?P<mb>\d+(?:\.\d+)?)MB$')
MODES = {'BARUCH tests-gnu': 'gfortran', 'BARUCH tests-nvf': 'nvfortran', 'BARUCH tests-intel': 'ifx'}
CACHE_CORPORA = ('spec', 'generated-1MB', 'generated', 'docs')


def read_baseline(path: Path) -> tuple[dict[str, str], list[dict[str, str]]]:
    """A bench.sh results file: its header lines (key: value) and its rows."""
    meta: dict[str, str] = {}
    rows: list[dict[str, str]] = []
    cols: list[str] = []
    for line in path.read_text(encoding='utf-8').splitlines():
        if line.startswith('# '):
            key, _, value = line[2:].partition(': ')
            meta[key] = value
        elif not cols:
            cols = line.split('\t')
        elif line:
            rows.append(dict(zip(cols, line.split('\t'), strict=False)))
    return meta, rows


def scaling_runs(data: Data) -> list[tuple[Path, dict[str, str], list[dict[str, str]]]]:
    """The bench.sh --sizes baselines (rows of generated-NMB only), oldest first."""
    runs = []
    for path in sorted(BASELINES.glob('*.tsv'), key=lambda p: (p.stem[:10], int(p.stem[11:] or 1))):
        meta, rows = read_baseline(path)
        if rows and all(SIZE.match(r['corpus']) for r in rows):
            runs.append((path, meta, rows))
            data.used.add(path)
    if len(runs) < 2:
        raise DataError(f'two bench.sh --sizes baselines are needed in {BASELINES.relative_to(ROOT)}, found {len(runs)}')
    return runs


def scaling_rows(data: Data) -> tuple[list[float], dict[tuple[str, str, float], tuple[float, float]], dict, list[Path],
                                      dict[float, int]]:
    """The sizes, and per (compiler, stage, size) the two best MB/s of the runs (each run a best of 5 already: the
    best of all, and the next to check the repeat); the max RSS; the runs used; the bytes of each size."""
    runs = scaling_runs(data)
    sizes: set[float] = set()
    nbytes: dict[float, int] = {}
    rate: dict[tuple[str, str, float], list[float]] = {}
    rss: dict[tuple[str, float], float] = {}
    for _, _, rows in runs:
        for r in rows:
            if r['tool'] not in MODES:
                continue
            mb = float(SIZE.match(r['corpus']).group('mb'))
            sizes.add(mb)
            nbytes[mb] = int(r['bytes'])
            for stage in ('parse', 'render', 'write'):
                rate.setdefault((MODES[r['tool']], stage, mb), []).append(float(r[stage]))
            if r.get('max RSS', '-') != '-':
                rss[(MODES[r['tool']], mb)] = max(rss.get((MODES[r['tool']], mb), 0.0), float(r['max RSS']))
    pairs = {k: tuple(sorted(v)[-2:]) for k, v in rate.items()}
    return sorted(sizes), pairs, rss, [p for p, _, _ in runs], nbytes


def lines_panels(colors: dict[str, str], title: str, label: str, panels: list[str], series: list[str],
                 xs: list[float], values: dict[tuple[str, str], list[float]], unit: str) -> str:
    """Small multiples: one panel per name of `panels`, a line per series over xs (log-spaced), y from 0."""
    margin, width_all, gap, panel_h = 24, 840, 22, 190
    roles = ('acc', 'mesh', 'ink', 'link')
    legend_y = margin + 34
    top = legend_y + 26
    panel_w = (width_all - 2 * margin - (len(panels) - 1) * gap) / len(panels)
    height_all = round(top + panel_h + 56)
    svg = Svg(width_all, height_all, colors, label)
    svg.text(margin, margin + 12, title, size=12, color='muted', weight=600)
    x = margin
    for k, name in enumerate(series):
        svg.rect(x, legend_y - 10, 12, 12, roles[k % len(roles)], rx=2)
        svg.text(x + 18, legend_y, name, size=12, color='ink')
        x += 18 + sans_width(name, 12) + 18
    for j, panel in enumerate(panels):
        x0 = margin + j * (panel_w + gap) + 34
        x1 = margin + j * (panel_w + gap) + panel_w - 8
        y0, y1 = top + panel_h, top + 18
        vmax = max(max(values[(panel, sname)]) for sname in series) * 1.12 or 1.0
        svg.text((x0 + x1) / 2, top + 6, panel, size=12.5, color='ink', weight=600, anchor='middle')
        svg.line(x0, y0, x1, y0, 'line')
        svg.line(x0, y0, x0, y1, 'line')
        for frac in (0.5, 1.0):
            yy = y0 - frac * (y0 - y1)
            svg.line(x0, yy, x1, yy, 'line', 0.5)
            svg.text(x0 - 4, yy + 4, f'{frac * vmax:.0f}', size=10.5, color='muted', anchor='end')
        svg.text(x0 - 4, y0 + 4, '0', size=10.5, color='muted', anchor='end')
        step = (x1 - x0 - 16) / max(len(xs) - 1, 1)
        px = [x0 + 8 + i * step for i in range(len(xs))]
        for i, xv in enumerate(xs):
            svg.text(px[i], y0 + 16, f'{xv:g}', size=10.5, color='muted', anchor='middle')
        svg.text((x0 + x1) / 2, y0 + 32, f'input, MB (log scale); {unit}', size=10.5, color='muted', anchor='middle')
        for k, sname in enumerate(series):
            ys = [y0 - v / vmax * (y0 - y1) for v in values[(panel, sname)]]
            c = colors[roles[k % len(roles)]]
            pts = ' '.join(f'{a:.1f},{b:.1f}' for a, b in zip(px, ys, strict=True))
            svg.parts.append(f'<polyline points="{pts}" fill="none" stroke="{c}" stroke-width="2"/>')
            for a, b in zip(px, ys, strict=True):
                svg.parts.append(f'<circle cx="{a:.1f}" cy="{b:.1f}" r="3" fill="{c}"/>')
    return svg.render()


def scaling_figure(data: Data, colors: dict[str, str]) -> str:
    """Throughput against input size, per stage (panels) and compiler (lines): the last --sizes run."""
    sizes, pairs, _, _, _ = scaling_rows(data)
    values = {(st, c): [max(pairs[(c, st, mb)]) for mb in sizes] for st in ('parse', 'render', 'write')
              for c in COMPILERS}
    return lines_panels(colors, 'THROUGHPUT AGAINST INPUT SIZE, THE GENERATED DOCUMENT CUT AT 0.1 TO 100 MB (MB/s, BEST)',
                        'Throughput of the parse, the rendering and the writing against the size of the generated '
                        'document, 0.1, 1, 10 and 100 MB, for gfortran, nvfortran and ifx, in MB/s',
                        ['parse', 'render', 'write'], list(COMPILERS), sizes, values, 'MB/s')


def cache_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus, compiler and stage: the cache simulation's totals."""
    rows = []
    cases = [(c, k, st) for c in CACHE_CORPORA for k in COMPILERS for st in MEM_STAGES]
    cases += [('report', k, 'stream') for k in COMPILERS]
    for corpus, compiler, stage in cases:
        t = data.get(compiler, corpus, stage, 'cachegrind')
        rows.append({'corpus': corpus, 'compiler': compiler, 'stage': stage, 'bytes': t.nbytes, 'ir': t.total,
                     'refs': t.number(r'Ir, (\d+) data references'), 'd1': t.number(r'(\d+) D1 misses'),
                     'll': t.number(r'(\d+) LL misses'), 'br': t.number(r'(\d+) branches'),
                     'bm': t.number(r'(\d+) mispredicted')})
    return rows


def scaling_tables(data: Data) -> str:
    """The tables of the section "Scaling"."""
    sizes, pairs, rss, runs, nbytes = scaling_rows(data)
    out = ['runs: ' + ', '.join(p.name for p in runs), '',
           '| Compiler | Stage | ' + ' | '.join(f'{mb:g} MB' for mb in sizes) + ' | ' +
           ' | '.join(f'{a:g} to {b:g}' for a, b in zip(sizes, sizes[1:], strict=False)) +
           ' | repeat, 10 MB and up | repeat, smaller |',
           '|---|---|' + '--:|' * (2 * len(sizes) + 1)]
    for c in COMPILERS:
        for st in ('parse', 'render', 'write'):
            best = [max(pairs[(c, st, mb)]) for mb in sizes]
            # the time ratio of consecutive sizes: bytes over rate, the best rate of the two runs
            ratios = [(nbytes[b] / best[i + 1]) / (nbytes[a] / best[i])
                      for i, (a, b) in enumerate(zip(sizes, sizes[1:], strict=False))]
            # the difference of the two runs (D4: a timing claim needs a repeat within 5 % on 6-10 MB and more)
            def diff(mbs: list[float]) -> float:
                return max(abs(pairs[(c, st, mb)][0] - pairs[(c, st, mb)][1]) / max(pairs[(c, st, mb)]) for mb in mbs)
            big = [mb for mb in sizes if mb >= 10]
            small = [mb for mb in sizes if mb < 10]
            out.append(f'| {c} | {st} | ' + ' | '.join(f'{v:.1f}' for v in best) + ' | ' +
                       ' | '.join(f'{r:.2f}' for r in ratios) + f' | {100 * diff(big):.1f} % | {100 * diff(small):.1f} % |')
    out += ['', '| Compiler | ' + ' | '.join(f'max RSS at {mb:g} MB' for mb in sizes) + ' | per input MB at the largest |',
            '|---|' + '--:|' * (len(sizes) + 1)]
    for c in COMPILERS:
        out.append(f'| {c} | ' + ' | '.join(f'{rss.get((c, mb), 0):.0f} MB' for mb in sizes) +
                   f' | {rss.get((c, sizes[-1]), 0) / sizes[-1]:.2f} |')
    out += ['', '| Corpus | Compiler | Stage | Ir/B | D1 miss % | LL miss % | mispredict % | D1 misses/B | LL misses/B |',
            '|---|---|---|' + '--:|' * 6]
    for r in cache_rows(data):
        n = float(r['bytes'])
        out.append(f'| {r["corpus"]} | {r["compiler"]} | {r["stage"]} | {r["ir"] / n:.1f} | '
                   f'{100 * r["d1"] / r["refs"]:.2f} | {100 * r["ll"] / (r["ir"] + r["refs"]):.4f} | '
                   f'{100 * r["bm"] / r["br"]:.2f} | {r["d1"] / n:.2f} | {r["ll"] / n:.4f} |')
    return '\n'.join(out)


def scaling_check(data: Data) -> list[str]:
    """The cache simulations whose instructions differ from the callgrind summary of the same run."""
    short = []
    for r in cache_rows(data):
        if r['corpus'] in CORPORA:
            ir = data.get(r['compiler'], r['corpus'], r['stage'], 'phases').total
            if abs(ir - r['ir']) > 1e-4 * ir:
                short.append(f'cachegrind {r["corpus"]} {r["compiler"]} {r["stage"]}: {r["ir"]} Ir against {ir}')
    return short


# the three compilers (step 2.7): procedures matched across compilers (summarise.py --tool match), flag what-ifs
CMP_CASES = [(c, st) for c in CORPORA for st in MEM_STAGES] + [('report', 'stream')]
MATCH_COMPILERS = ('gfortran', 'nvfortran', 'ifx')


def match_rows(t: Table) -> list[dict[str, str]]:
    """The procedure rows of a match summary (not `other`)."""
    return [r for r in t.rows if not r['procedure'].startswith('other (')]


def gap_cover(t: Table, j: int) -> tuple[int, list[tuple[str, int]], float]:
    """The gap of compiler j over gfortran, the procedures of largest difference explaining 80 % of it (from the
    summary's rows), and the share they explain."""
    other = next(r for r in t.rows if r['procedure'].startswith('other ('))
    name = MATCH_COMPILERS[j]
    totals = [int(m.group(1)) for m in re.finditer(r'(\d+) Ir \(', t.meta['total'])]
    gap = totals[j] - totals[0]
    deltas = sorted(((int(r[f'{name} - gfortran']), r['procedure']) for r in match_rows(t)), reverse=True)
    acc, named = 0, []
    for d, proc in deltas:
        if gap <= 0 or acc >= 0.8 * gap or d <= 0:
            break
        acc += d
        named.append((proc, d))
    del other
    return gap, named, 100.0 * acc / gap if gap > 0 else 100.0


def compilers_figure(data: Data, colors: dict[str, str]) -> str:
    """Each stage's instructions per input byte on the generated document (the report for stream), by compiler, split
    into the procedures that make the largest nvfortran-gfortran differences."""
    cases = [('generated', st) for st in MEM_STAGES] + [('report', 'stream')]
    weight: dict[str, float] = {}
    for corpus, st in cases:
        t = data.get('match', corpus, st)
        for r in match_rows(t):
            weight[r['procedure']] = weight.get(r['procedure'], 0.0) + int(r['nvfortran - gfortran']) / t.nbytes
    named = [p for p, _ in sorted(weight.items(), key=lambda kv: -kv[1])[:6]]
    bars = []
    for corpus, st in cases:
        t = data.get('match', corpus, st)
        totals = [int(m.group(1)) for m in re.finditer(r'(\d+) Ir \(', t.meta['total'])]
        rows = {r['procedure']: r for r in match_rows(t)}
        for j, c in enumerate(MATCH_COMPILERS):
            vals = [int(rows[p][f'{c} own']) / t.nbytes if p in rows else 0.0 for p in named]
            vals.append(totals[j] / t.nbytes - sum(vals))
            bars.append(Bar(f'{st} · {c}', vals))
    return stacked(colors, 'EACH STAGE BY COMPILER, GENERATED DOCUMENT: INSTRUCTIONS PER INPUT BYTE, BY PROCEDURE',
                   'Instructions per input byte of each stage, load, parse, render, write and the streaming writer, on '
                   'the generated document for gfortran, nvfortran and ifx, split into the procedures that make the '
                   'largest nvfortran-gfortran differences (their own instructions and the runtime they call)',
                   [p.replace('baruch_', '') for p in named] + ['other procedures'], bars, 'Ir/B')


def flag_runs() -> list[Path]:
    """The flag what-if results (bench.sh with MODE:FLAGS rows), oldest first."""
    runs = [p for p in EXPERIMENTS.glob('*-flags*.tsv') if 'callgrind' not in p.name] if EXPERIMENTS.is_dir() else []
    return sorted(runs, key=lambda p: (p.stem[:10], int(p.stem.rpartition('-')[2]) if p.stem[-1].isdigit() and
                                       p.stem.rpartition('-')[0].endswith('flags') else 1))


def compilers_tables(data: Data) -> str:
    """The tables of the section "Compilers"."""
    out = ['| Corpus | Stage | gfortran Ir/B | nvfortran Ir/B | ifx Ir/B | nvfortran - gfortran | procedures for 80 % | '
           'they explain | ifx - gfortran | procedures for 80 % | they explain |', '|---|---|' + '--:|' * 9]
    for corpus, st in CMP_CASES:
        t = data.get('match', corpus, st)
        totals = [int(m.group(1)) for m in re.finditer(r'(\d+) Ir \(', t.meta['total'])]
        cells = [f'{v / t.nbytes:.1f}' for v in totals]
        for j in (1, 2):
            gap, named, share = gap_cover(t, j)
            cells += [f'{gap / t.nbytes:+.1f}', str(len(named)), f'{share:.1f} %']
        out.append(f'| {corpus} | {st} | ' + ' | '.join(cells) + ' |')
    for corpus, st in [('generated', s_) for s_ in MEM_STAGES] + [('report', 'stream')]:
        t = data.get('match', corpus, st)
        for j in (1, 2):
            gap, named, share = gap_cover(t, j)
            out += ['', f'{corpus} {st} {MATCH_COMPILERS[j]} - gfortran: ' + ', '.join(
                f'`{p}` {d / t.nbytes:+.1f}' for p, d in named) + f' ({share:.1f} % of {gap / t.nbytes:+.1f} Ir/B)']
    for corpus, st in (('generated', 'parse'), ('generated', 'render'), ('generated', 'write')):
        t = data.get('match', corpus, st)
        out += ['', f'{corpus} {st}:', '', '| # | Procedure | ' + ' | '.join(
            f'{c} Ir/call | {c} calls/B' for c in MATCH_COMPILERS) + ' |', '|--:|---|' + '--:|' * 6]
        for i, r in enumerate(match_rows(t)[:20], 1):
            out.append(f'| {i} | `{r["procedure"]}` | ' + ' | '.join(
                f'{r[f"{c} own/call"]} | {float(r[f"{c} calls/byte"]):.3g}' for c in MATCH_COMPILERS) + ' |')
    # the accessors' inlining: calls of node_ok per input byte, by stage and compiler
    out += ['', '| Corpus | Stage | ' + ' | '.join(f'{c} node_ok calls/B' for c in MATCH_COMPILERS) + ' |',
            '|---|---|--:|--:|--:|']
    for corpus, st in CMP_CASES:
        cells = []
        for c in MATCH_COMPILERS:
            t = data.get(c, corpus, st)
            row = next((r for r in t.rows if re.search(r'node_ok', r['function'])), None)
            cells.append(f'{float(row["calls/byte"]):.3g}' if row else '0 (inlined or not called)')
        out.append(f'| {corpus} | {st} | ' + ' | '.join(cells) + ' |')
    runs = flag_runs()
    if runs:
        out += ['', 'flag runs: ' + ', '.join(p.name for p in runs)]
        out += ['', '| Run | Compiler | Flags | Corpus | parse | render | write |', '|---|---|---|---|--:|--:|--:|']
        for path in runs:
            data.used.add(path)
            _, rows = read_baseline(path)
            base = {(r['tool'], r['corpus']): r for r in rows if r['tool'] in MODES}
            for r in rows:
                tool = r['tool'].split(' ')
                if len(tool) < 3 or not r['tool'].startswith('BARUCH '):
                    continue
                ref = base.get((' '.join(tool[:2]), r['corpus']))
                if ref is None:
                    continue
                out.append(f'| {path.stem} | {MODES[" ".join(tool[:2])]} | `{" ".join(tool[2:])}` | {r["corpus"]} | ' +
                           ' | '.join(f'{float(r[st]) / float(ref[st]):.2f}' if r[st] != '-' and ref[st] != '-' else '-'
                                      for st in ('parse', 'render', 'write')) + ' |')
    for path in sorted(EXPERIMENTS.glob('*-flags-callgrind.tsv')) if EXPERIMENTS.is_dir() else []:
        data.used.add(path)
        _, rows = read_baseline(path)
        out += ['', f'{path.name}:', '', '| Compiler | Flags | Stage | Ir/B | with the flags | ratio | node_ok calls/B | '
                'with the flags | status_ok calls/B | with the flags |', '|---|---|---|--:|--:|--:|--:|--:|--:|--:|']
        for r in rows:
            out.append('| ' + ' | '.join([r['compiler'], f'`{r["flags"]}`'] + [r[c] for c in list(r)[2:]]) + ' |')
    return '\n'.join(out)


def compilers_check(data: Data) -> list[str]:
    """The stages whose named procedures explain less than 80 % of a compiler's gap over gfortran."""
    short = []
    for corpus, st in CMP_CASES:
        t = data.get('match', corpus, st)
        for j in (1, 2):
            gap, _, share = gap_cover(t, j)
            if gap > 0 and share < 80.0:
                short.append(f'match {corpus} {st} {MATCH_COMPILERS[j]}: {share:.1f} % of the gap named')
    return short


def cmark_check(data: Data) -> list[str]:
    """cmark's stages whose functions (the listed ones and `other`) hold less than the threshold of the total."""
    short = []
    for corpus in CORPORA:
        for st in ('parse', 'render', 'write'):
            t = data.get('cmark', corpus, st)
            held = 100.0 * sum(int(r['exclusive']) for r in t.rows) / t.total
            if held < THRESHOLD:
                short.append(f'cmark {corpus} {st}: {held:.2f} % of the instructions in the summary\'s rows')
    return short


# against cmark (step 2.8): instructions and allocations per input byte, stage by stage
def cmark_rows(data: Data) -> list[dict[str, object]]:
    """Per corpus and stage: BARUCH's instructions and blocks per input byte (load + parse for the parse) on each
    compiler, and cmark's."""
    rows = []
    for corpus in CORPORA:
        for st in ('parse', 'render', 'write'):
            r: dict[str, object] = {'corpus': corpus, 'stage': st}
            cm = data.get('cmark', corpus, st)
            cd = data.get('cmark', corpus, st, 'dhat')
            r['bytes'] = cm.nbytes
            r['cmark'] = cm.total
            r['cmark_blocks'] = cd.number(r'in (\d+) blocks')
            for c in COMPILERS:
                stages = ('load', 'parse') if st == 'parse' else (st,)
                ts = [data.get(c, corpus, x) for x in stages]
                if any(t.nbytes != cm.nbytes for t in ts):
                    raise DataError(f'{c} {corpus} {st}: not the input cmark read')
                r[c] = sum(t.total for t in ts)
                r[f'{c}_blocks'] = sum(data.get(c, corpus, x, 'dhat').number(r'in (\d+) blocks') for x in stages)
            rows.append(r)
    return rows


def cmark_figure(data: Data, colors: dict[str, str]) -> str:
    """Instructions per input byte of the parse, the rendering and the writing: BARUCH by compiler and cmark."""
    rows = cmark_rows(data)
    bars = []
    for corpus in CORPORA:
        rs = {r['stage']: r for r in rows if r['corpus'] == corpus}
        for tool in COMPILERS + ('cmark',):
            bars.append(Bar(f'{corpus} · {tool}', [rs[st][tool] / rs[st]['bytes'] for st in ('parse', 'render', 'write')]))
    return stacked(colors, 'AGAINST CMARK: INSTRUCTIONS PER INPUT BYTE, PARSE + RENDER + WRITE', 'Instructions per '
                   'input byte of the parse (load included), the rendering and the writing of each corpus, BARUCH built '
                   'with gfortran, nvfortran and ifx, and cmark 0.31.2 built with -O2', ['parse', 'render', 'write'],
                   bars, 'Ir/B', groups=4)


def cmark_tables(data: Data) -> str:
    """The table of the section "Against cmark"."""
    out = ['| Corpus | Stage | cmark Ir/B | ' + ' | '.join(f'{c} Ir/B | ratio' for c in COMPILERS) +
           ' | cmark blocks/B | ' + ' | '.join(f'{c} blocks/B' for c in COMPILERS) + ' |',
           '|---|---|' + '--:|' * (2 + 3 * len(COMPILERS))]
    for r in cmark_rows(data):
        n = float(r['bytes'])
        out.append(f'| {r["corpus"]} | {r["stage"]} | {r["cmark"] / n:.1f} | ' + ' | '.join(
            f'{r[c] / n:.1f} | {r[c] / r["cmark"]:.2f}' for c in COMPILERS) + f' | {r["cmark_blocks"] / n:.3g} | '
            + ' | '.join(f'{r[f"{c}_blocks"] / n:.3g}' for c in COMPILERS) + ' |')
    return '\n'.join(out)


# the call trees (step 3.2): icicle charts of the stage's call graph, from the `tree` summaries (gfortran)
TREE_LEGEND = ('block parsing', 'inline parsing and references', 'document: tree and accessors', 'status', 'writer',
               'HTML and walk',
               'runtime and libc', 'other')
TREE_FILLS = (('link', 0.45), ('mesh', 1.0), ('acc', 1.0), ('ink', 0.85), ('ink', 0.6), ('link', 0.45),
              ('muted', 0.55), ('line', 1.0))


def tree_group(symbol: str) -> int:
    """The legend entry of a call tree's node, by its symbol."""
    m = re.match(r'__baruch_(\w+?)_MOD_', symbol)
    module = m.group(1) if m else ''
    if module.startswith('blocks'):
        return 0
    if module.startswith('inlines') or module == 'references':
        return 1
    if module == 'document' or symbol.startswith('copy_string'):
        return 2
    if module == 'status':
        return 3
    if module in ('writer', 'stream'):
        return 4
    if module in ('html', 'walk'):
        return 5
    if symbol.startswith(('_gfortran', 'malloc', 'free', '_int_', '__mem', 'mem', 'realloc', '__strlen', 'str')):
        return 6
    return 7


def short_symbol(symbol: str) -> str:
    """A symbol without its compiler's mangling (gfortran's __MODULE_MOD_PROC)."""
    m = re.match(r'__baruch_(\w+?)_MOD_(\w+)', symbol)
    return m.group(2) if m else symbol


def icicle(colors: dict[str, str], title: str, label: str, t: Table, levels: int = 9) -> str:
    """An icicle chart: the stage's procedure on top, each row the calls of the row above, widths the inclusive
    instructions (the nodes the summary lists: at least its --min share of the stage). A node that passes all its
    instructions on to its one listed child (99.5 % or more) is drawn with it, `parent › child`, in one row."""
    margin, width_all, row_h, gap = 24, 840, 30, 3
    listed = [(tuple(r['path'].split(';')), int(r['inclusive'])) for r in t.rows]
    if not listed or len(listed[0][0]) != 1:
        raise DataError(f'{t.path.name}: no root row')
    kids: dict[tuple[str, ...], list[tuple[str, ...]]] = {}
    inc_of = dict(listed)
    for path, _ in listed[1:]:
        kids.setdefault(path[:-1], []).append(path)
    # the rows of the chart: (drawn row, path, label); a pass-through node shares its child's row
    drawn: list[tuple[int, tuple[str, ...], str]] = []
    def place(path: tuple[str, ...], row: int, prefix: str) -> None:
        name = prefix + short_symbol(path[-1])
        ks = kids.get(path, [])
        if len(ks) == 1 and inc_of[ks[0]] >= 0.995 * inc_of[path]:
            place(ks[0], row, name + ' › ')
            return
        if row >= levels:
            return
        drawn.append((row, path, name))
        for k in ks:
            place(k, row + 1, '')
    place(listed[0][0], 0, '')
    legend_y = margin + 34
    x, y, items = margin, legend_y, []
    shown = sorted({tree_group(p[-1]) for _, p, _ in drawn})
    for k in shown:
        name = TREE_LEGEND[k]
        w = 18 + sans_width(name, 12) + 18
        if x + w > width_all - margin:
            x, y = margin, y + 22
        items.append((x, y, k, name))
        x += w
    top = y + 22
    depth = max(row for row, _, _ in drawn) + 1
    svg = Svg(width_all, round(top + depth * (row_h + gap) + 36), colors, label)
    svg.text(margin, margin + 12, title, size=12, color='muted', weight=600)
    for x, y, k, name in items:
        role, op = TREE_FILLS[k]
        svg.rect(x, y - 10, 12, 12, role, op, rx=2)
        svg.text(x + 18, y, name, size=12, color='ink')
    total = listed[0][1]
    per = (width_all - 2 * margin) / total
    cursor: dict[tuple[str, ...], float] = {}  # the next free x under each node (its own path or its chain's)
    for row, path, name in drawn:
        inc = inc_of[path]
        parent = next((path[:i] for i in range(len(path) - 1, 0, -1) if path[:i] in cursor), None)
        x0 = margin if parent is None else cursor[parent]
        cursor[path] = x0
        if parent is not None:
            cursor[parent] = x0 + inc * per
        w = inc * per
        y0 = top + row * (row_h + gap)
        role, op = TREE_FILLS[tree_group(path[-1])]
        svg.rect(x0, y0, max(w - 1, 0.5), row_h, role, op, rx=2)
        share = f' {100 * inc / total:.0f} %'
        for text in (name + share, name):
            if sans_width(text, 11) * 0.92 + 8 <= w:
                ink = 'ground' if role in ('acc', 'ink') and op > 0.8 else 'ink'
                svg.text(x0 + 4, y0 + row_h * 0.65, text, size=11, color=ink)
                break
    svg.text(margin, top + depth * (row_h + gap) + 18, f'width: inclusive instructions, {total / t.nbytes:.1f} per '
             f'input byte in all; nodes under {t.meta.get("tool", "").split("nodes of at least ")[-1].split(" %")[0]} % '
             'of the stage left out', size=11, color='muted')
    return svg.render()


def icicle_figure(stage: str, title: str, label: str) -> object:
    """The icicle chart of a stage of the generated document, gfortran."""
    def draw(data: Data, colors: dict[str, str]) -> str:
        return icicle(colors, title, label, data.get('gfortran', 'generated', stage, 'tree'))
    return draw


def icicle_tables(stage: str) -> object:
    """The nodes of a call tree holding 3 % of the stage or more, to 8 levels, as a table (a node that passes 99.5 %
    of its instructions on to one child is left out: the child stands for it)."""
    def tables(data: Data) -> str:
        t = data.get('gfortran', 'generated', stage, 'tree')
        inc = {tuple(r['path'].split(';')): int(r['inclusive']) for r in t.rows}
        out = ['| Depth | Procedure | Called from | Inclusive | Ir/B |', '|--:|---|---|--:|--:|']
        for r in t.rows:
            path = tuple(r['path'].split(';'))
            kids = [k for k in inc if len(k) == len(path) + 1 and k[:-1] == path]
            if len(kids) == 1 and inc[kids[0]] >= 0.995 * inc[path]:
                continue
            if 2 <= len(path) <= 8 and float(r['share %']) >= 3.0:
                out.append(f'| {len(path)} | `{short_symbol(path[-1])}` | `{short_symbol(path[-2])}` | '
                           f'{float(r["share %"]):.1f} % | {float(r["inclusive/byte"]):.1f} |')
        return '\n'.join(out)
    return tables


# the what-if experiments (step 3.1) and the backlog (step 3.3): scripts/bench/experiments/NN-NAME.tsv
WHATIF = re.compile(r'^(?P<n>\d\d)-(?P<name>[a-z0-9-]+)\.tsv$')
WHATIF_STAGES = ('load+parse', 'render', 'write', 'stream')
WHATIF_TIMED = (('generated', 'load+parse'), ('generated', 'render'), ('generated', 'write'), ('docs', 'load+parse'),
                ('docs', 'render'), ('docs', 'write'), ('report', 'stream'))


def experiments(data: Data) -> list[tuple[str, dict[str, str], list[dict[str, str]]]]:
    """The experiments' tables, by number: (NN-NAME, header, rows)."""
    out = []
    for path in sorted(EXPERIMENTS.glob('*.tsv')) if EXPERIMENTS.is_dir() else []:
        if not WHATIF.match(path.name):
            continue
        data.used.add(path)
        meta, rows = read_baseline(path)
        out.append((path.stem, meta, rows))
    if not out:
        raise DataError(f'no experiment table in {EXPERIMENTS.relative_to(ROOT)}')
    return out


def whatif_cell(rows: list[dict[str, str]], measure: str, compiler: str, corpus: str, stage: str) -> dict[str, str] | None:
    """The row of an experiment's table."""
    return next((r for r in rows if r['measure'] == measure and r['compiler'] == compiler and r['corpus'] == corpus
                 and r['stage'] == stage), None)


def ir_saved(rows: list[dict[str, str]], compiler: str, stage: str) -> float | None:
    """Instructions per input byte an experiment saves on a stage (generated document; the report for stream)."""
    r = whatif_cell(rows, 'Ir', compiler, 'report' if stage == 'stream' else 'generated', stage)
    return None if r is None else float(r['reference/B']) - float(r['patched/B'])


def whatif_figure(data: Data, colors: dict[str, str]) -> str:
    """Instructions per input byte each experiment saves, by stage, per compiler."""
    bars = []
    for name, _, rows in experiments(data):
        for c in COMPILERS:
            saved = [ir_saved(rows, c, st) for st in WHATIF_STAGES]
            if all(v is None for v in saved):
                continue
            neg = [st for st, v in zip(WHATIF_STAGES, saved, strict=True) if v is not None and v < -0.5]
            bars.append(Bar(f'{name[:2]} · {c}', [max(v or 0.0, 0.0) for v in saved],
                            note=('more: ' + ', '.join(neg)) if neg else ''))
    return stacked(colors, 'WHAT-IF: INSTRUCTIONS SAVED PER INPUT BYTE, BY STAGE', 'Instructions per input byte each '
                   'what-if experiment saves on the load and parse, the rendering, the tree writer and the streaming '
                   'writer, generated document, gfortran and nvfortran (ifx for the experiments that target it)',
                   list(WHATIF_STAGES), bars, 'Ir/B', groups=len(bars), total_w=150)


def whatif_tables(data: Data) -> str:
    """The tables of the section "What-if"."""
    exps = experiments(data)
    out = ['| Experiment | Compiler | ' + ' | '.join(f'{st} Ir/B' for st in WHATIF_STAGES) + ' | ' +
           ' | '.join(f'{st} speedup' for st in WHATIF_STAGES) + ' |', '|---|---|' + '--:|' * 8]
    for name, _, rows in exps:
        for c in COMPILERS:
            cells = [whatif_cell(rows, 'Ir', c, 'report' if st == 'stream' else 'generated', st) for st in WHATIF_STAGES]
            if all(x is None for x in cells):
                continue
            out.append(f'| {name} | {c} | ' + ' | '.join(
                f'{x["reference/B"]} → {x["patched/B"]}' if x else '-' for x in cells) + ' | ' +
                ' | '.join(f'{float(x["speedup"]):.3f}' if x else '-' for x in cells) + ' |')
    out += ['', '| Experiment | Compiler | ' + ' | '.join(f'{c} {st}' for c, st in WHATIF_TIMED) + ' |',
            '|---|---|' + '--:|' * len(WHATIF_TIMED)]
    for name, _, rows in exps:
        for c in COMPILERS:
            cells = [whatif_cell(rows, 'time', c, corpus, st) for corpus, st in WHATIF_TIMED]
            if all(x is None for x in cells):
                continue
            out.append(f'| {name} | {c} | ' + ' | '.join(
                '-' if x is None else f'{float(x["speedup"]):.2f}' + ('' if x['claim'] == 'yes' else
                                                                      f' ({x["repeat"]})') for x in cells) + ' |')
    out += ['', '| Experiment | Conformance | Rounds |', '|---|---|---|']
    for name, meta, rows in exps:
        rounds = sorted({r['rounds'] for r in rows if r['measure'] == 'time'})
        conf = ', '.join(re.findall(r'\d+/\d+ (?:passed|round trip)', meta.get('conformance', ''))) or '?'
        out.append(f'| {name} | {conf} | {", ".join(rounds) or "-"} |')
    return '\n'.join(out)


def whatif_check(data: Data) -> list[str]:
    """The experiments whose conformance is not 652/652 (HTML and round trip), or with no timing."""
    bad = []
    for name, meta, rows in experiments(data):
        conf = meta.get('conformance', '')
        if conf.count('652/652') != 2:
            bad.append(f'{name}: conformance {conf!r}')
        if not any(r['measure'] == 'time' for r in rows):
            bad.append(f'{name}: not timed')
    return bad


# the backlog (step 3.3): each candidate, its measured bound (an experiment of 3.1) or, without an experiment, the
# share of a stage its procedures own (the gain of removing them entirely, an upper bound); every procedure owning 3 %
# or more of a stage (callers summaries, every corpus, stage and compiler) falls in one entry, or the check fails
BACKLOG_FLOOR = 3.0


@dataclass
class Candidate:
    """An entry of the backlog."""

    key: str
    title: str
    procedures: str  # regex searched in the procedure key (module_procedure, lower case: summarise.py's match key)
    experiment: str  # NN-NAME of scripts/bench/experiments, '' for none
    api: str  # what the change touches: none, internal, public
    risk: str
    verdict: str  # 'candidate' or 'not worth it'


BACKLOG = (
    Candidate('status', 'No `errmsg = \'\'` on success', r'^baruch_status_status_ok$', '01-status-errmsg', 'public, or internal',
              'none to conformance (652/652); status_ok leaving `errmsg` unallocated changes the documented contract '
              '("an empty errmsg on success"), the alternative (the parser\'s 102 internal calls pass no `errmsg`) '
              'does not', 'candidate'),
    Candidate('trusted', 'Trusted reads inside the library', r'^baruch_document_(node_ok|kind_ok|link_ok|line_ok|sibling_ok|slot_ok|'
              r'node_kind|next_sibling|prev_sibling|first_child|last_child|parent|is_node|root|line_first|line_last|'
              r'list_tight|list_type|heading_level)$', '02-unchecked-handles', 'internal',
              'a library defect would no longer be caught by the handle check (the public accessors keep it)',
              'candidate'),
    Candidate('one-alloc', 'One allocation per string accessor', r'^baruch_document_(literal|source_slice|get_string|destination|title|'
              r'label|info|line|attribute_name|attribute_value|source)$', '03-accessor-one-alloc', 'none',
              'none: the same results, one assignment fewer', 'candidate'),
    Candidate('scan', 'Byte loops for the line and text scans', r'^baruch_input_index_lines$|^baruch_inlines_parse_inline$', '04-scan-loops', 'none',
              'none to conformance (652/652); the gain differs by compiler (each runtime\'s `scan` costs differently)', 'candidate'),
    Candidate('runs', 'The writer writes a plain run in one call', r'^baruch_writer_(escape_text|put_raw|put)$',
              '05-writer-runs', 'none', 'the round trip is the guard (652/652 recorded): an escape missed in a run '
              'would show there', 'candidate'),
    Candidate('href', '`escape_href` compares integers', r'^baruch_html_(escape_href|is_alnum)$', '06-escape-href-bytes', 'none',
              'none', 'candidate'),
    Candidate('lto', 'Link-time optimisation in the release modes', r'^$', '07-link-time-optimisation', 'none (build)',
              'fobos and the installer change; LTO objects are compiler-version specific (a library archive built '
              'with -flto needs the same gfortran to link)', 'candidate'),
    Candidate('compact', 'One compaction per parse', r'^baruch_document_compact$|copy_string$', '08-compact-once',
              'internal', 'none to conformance (652/652): the block parser\'s tombstones wait for the inline parse\'s '
              'compaction', 'candidate'),
    Candidate('escape-html', '`escape_html` into the output buffer', r'^baruch_html_escape_html$', '', 'none',
              'none: the escaped bytes written in place instead of an allocated result', 'candidate'),
    Candidate('grow', 'The tree\'s arrays reserved from the input size', r'^baruch_document_(grow_ints_2d|grow_ints|'
              r'reserve_nodes)$|^baruch_writer_(grow_matrix|grow|grow_logical|ensure)$', '', 'none', 'memory: a reservation too large for a small '
              'document (the doubling stays as the fallback)', 'candidate'),
    Candidate('istr', 'Integers written without an internal `write`', r'^baruch_(html|writer|document)_istr$', '', 'none', 'none', 'candidate'),
    Candidate('in-place', 'Literals read in place by the renderer and the writer', r'^baruch_document_(put_bytes|put_run|'
              r'put_string_trusted|put_source_trusted|string_length_trusted|string_count_trusted|string_char_trusted|'
              r'string_equals_trusted|source_byte_trusted|literal_trusted|info_trusted|destination_trusted|title_trusted|'
              r'label_trusted|source_slice_trusted|string_slot_trusted|get_string)$', '14-literals-in-place', 'internal',
              'none to the output (HTML and Markdown byte-identical): internal sinks of the document, not exported',
              'candidate'),
    Candidate('tombstones', 'Fewer tombstones, a cheaper compaction', r'^baruch_document_(compact|move_nodes|number_live|'
              r'renew_trusted|detach_trusted)$|^baruch_inlines_(keep_spare|make_node|merge_texts)$', '15-no-compaction',
              'internal', 'the trees node for node as before; a handle no longer tells the order the nodes were made in',
              'candidate'),
    Candidate('trusted-writes', 'Trusted writes inside the parser', r'^baruch_document_(new_node_trusted|'
              r'append_child_trusted|insert_before_trusted|insert_after_trusted|set_span_trusted|set_int_slot_trusted|'
              r'set_string_trusted|node_kind_trusted|parent_trusted|first_child_trusted|last_child_trusted|'
              r'next_sibling_trusted|prev_sibling_trusted|span_first_trusted|span_last_trusted|int_slot_trusted|'
              r'heading_level_trusted|list_type_trusted|list_start_trusted|list_tight_trusted|line_first_trusted|'
              r'line_last_trusted)$', '16-no-checks', 'internal', 'a parser defect would no longer be caught by the '
              'public checks (the public methods keep them; the debug modes and the fuzzer run the parser)', 'candidate'),
    Candidate('build', 'Building the tree node by node', r'^baruch_document_(new_node|clear_node|append_child|set_span|'
              r'set_literal|store_string|put_string|detach|unlink|set_int_slot)$|^baruch_inlines_(add_node|add_text_node|'
              r'insert_emph)$|^baruch_blocks_state_set_flag$', '',
              'internal', 'spread over many procedures, each a few instructions; the cost of each call is what the '
              'trusted reads and LTO remove', 'not worth it'),
    Candidate('inline-core', 'The inline algorithm itself', r'baruch_inlines(_scan)?_\w+$|baruch_references_\w+$', '',
              'none', 'the CommonMark algorithm (delimiter runs, brackets, emphasis): no single cause', 'not worth it'),
    Candidate('block-core', 'The block algorithm itself', r'baruch_blocks(_state|_scan|_definitions)?_\w+$', '', 'none',
              'the CommonMark block structure, line by line: no single cause', 'not worth it'),
    Candidate('render-core', 'The rendering walk itself', r'baruch_(html|walk)_\w+$|walk_step_go_to|^go_to$', '', 'none',
              'one event per node, a `select case` on its kind: no single cause', 'not worth it'),
    Candidate('writer-core', 'The tree writer\'s traversal and style', r'baruch_writer_\w+$', '', 'none',
              'the round-trip guarantees (read-back, style) are what it computes: no single cause', 'not worth it'),
    Candidate('load', 'The load: sanitising and the UTF-8 check', r'^baruch_input_sanitize$|^baruch_document_set_source$|^stringifor_\w+$', '',
              'none (StringiFor for the check)', 'a valid input is checked once; the repair of an invalid one is '
              'StringiFor\'s (one code point at a time)', 'not worth it'),
    Candidate('stream', 'The streaming writer\'s escaping and lines', r'baruch_stream_\w+$|_escape_markdown$', '', 'none',
              'shares the tree writer\'s escaping (`escape_markdown`)', 'candidate'),
    Candidate('driver', 'The benchmark driver', r'baruch_bench\w*$', '', 'none', 'not the library', 'not worth it'),
)


def callers_cases() -> list[tuple[str, str]]:
    """The (corpus, stage) of every callers summary of the analysis."""
    return [(c, st) for c in CORPORA for st in MEM_STAGES] + [('report', 'stream')]


def proc_key(symbol: str) -> str:
    """The procedure key of a symbol (summarise.py's match key: module_procedure, lower case)."""
    m = re.match(r'^__(?P<module>\w+?)_MOD_(?P<proc>\w+?)(\.\w+)*$', symbol)
    if m:
        return f'{m.group("module")}_{m.group("proc")}'.lower()
    m = re.match(r'^(?P<module>\w+?)_MP_(?P<proc>\w+?)_$', symbol)
    if m:
        return f'{m.group("module")}_{m.group("proc")}'.lower()
    base = re.sub(r'(\.\w+)+$', '', symbol)
    return (base.rstrip('_') if base.endswith('_') else base).lower()


def candidate_of(key: str) -> Candidate | None:
    """The backlog entry a procedure falls in (the first that matches)."""
    return next((c for c in BACKLOG if c.procedures != '^$' and re.search(c.procedures, key)), None)


def owned_shares(data: Data) -> dict[str, dict[tuple[str, str, str], float]]:
    """For each backlog entry, the share of each (compiler, corpus, stage) its procedures own (callers summaries)."""
    out: dict[str, dict[tuple[str, str, str], float]] = {c.key: {} for c in BACKLOG}
    for comp in COMPILERS:
        for corpus, st in callers_cases():
            t = data.get(comp, corpus, st, 'callers')
            for r in t.rows:
                if r['function'].startswith('other') or r['function'] == 'not owned':
                    continue
                cand = candidate_of(proc_key(r['function']))
                if cand is not None:
                    k = (comp, corpus, st)
                    out[cand.key][k] = out[cand.key].get(k, 0.0) + float(r['own %'])
    return out


def pipeline_saving(rows: list[dict[str, str]], comp: str) -> float | None:
    """The share of the parse (load included), the rendering and the tree writer's instructions an experiment saves on
    the generated document, in %."""
    ref = new = 0.0
    for st in ('load+parse', 'render', 'write'):
        r = whatif_cell(rows, 'Ir', comp, 'generated', st)
        if r is None:
            return None
        ref += float(r['reference'])
        new += float(r['patched'])
    return 100.0 * (ref - new) / ref


def backlog_rows(data: Data) -> list[dict[str, object]]:
    """The backlog's entries with their bounds, ranked: the measured ones by their mean pipeline saving over the
    compilers measured, then the unmeasured candidates by their largest owned share, then those not worth it."""
    exps = {name: rows for name, _, rows in experiments(data)}
    shares = owned_shares(data)
    rows = []
    for c in BACKLOG:
        r: dict[str, object] = {'cand': c}
        if c.experiment:
            if c.experiment not in exps:
                raise DataError(f'backlog {c.key}: no experiment {c.experiment}')
            saving = {comp: pipeline_saving(exps[c.experiment], comp) for comp in COMPILERS}
            r['saving'] = {k: v for k, v in saving.items() if v is not None}
            r['rank'] = (0, -sum(r['saving'].values()) / max(len(r['saving']), 1))
        else:
            sh = shares[c.key]
            best = max(sh.items(), key=lambda kv: kv[1]) if sh else None
            r['bound'] = best
            r['rank'] = (1 if c.verdict == 'candidate' else 2, -(best[1] if best else 0.0))
        rows.append(r)
    return sorted(rows, key=lambda r: r['rank'])


def backlog_tables(data: Data) -> str:
    """The table of the section "Backlog"."""
    exps = {name: rows for name, _, rows in experiments(data)}
    out = ['| Rank | Candidate | Measured by | Bound: instructions saved, parse + render + write (generated) | '
           'Time, generated (the speedups the two rounds repeat) | API | Risk | Verdict |',
           '|--:|---|---|---|---|---|---|---|']
    for i, r in enumerate(backlog_rows(data), 1):
        c = r['cand']
        if 'saving' in r:
            bound = ', '.join(f'{comp} {max(v, 0.0):.1f} %' for comp, v in r['saving'].items())
            by = f'what-if {c.experiment[:2]}'
            timed = []
            for comp in r['saving']:
                got = [f'{st.replace("load+", "")} {float(x["speedup"]):.2f}' for st in ('load+parse', 'render', 'write')
                       if (x := whatif_cell(exps[c.experiment], 'time', comp, 'generated', st)) is not None
                       and x['claim'] == 'yes']
                timed.append(f'{comp}: {", ".join(got) if got else "none repeated"}')
            time = '; '.join(timed)
        else:
            b = r['bound']
            bound = (f'at most {b[1]:.1f} % of the {b[0][2]} ({b[0][0]}, {b[0][1]}): its procedures\' own share'
                     if b else '-')
            by = 'its share (no experiment)'
            time = '-'
        out.append(f'| {i} | {c.title} | {by} | {bound} | {time} | {c.api} | {c.risk} | {c.verdict} |')
    return '\n'.join(out)


def backlog_check(data: Data) -> list[str]:
    """The procedures owning 3 % or more of a stage that fall in no backlog entry."""
    missing = set()
    for comp in COMPILERS:
        for corpus, st in callers_cases():
            t = data.get(comp, corpus, st, 'callers')
            for r in t.rows:
                if r['function'].startswith('other') or r['function'] == 'not owned':
                    continue
                if float(r['own %']) >= BACKLOG_FLOOR and candidate_of(proc_key(r['function'])) is None:
                    missing.add(f'{r["function"]} ({comp} {corpus} {st} {float(r["own %"]):.1f} %)')
    return [f'not in the backlog: {m}' for m in sorted(missing)]


@dataclass
class Figure:
    """A figure: how to draw it, its tables and its attribution check."""

    draw: object
    tables: object
    check: object


FIGURES: dict[str, Figure] = {
    'perf-parse': Figure(parse_figure, parse_tables, parse_check),
    'perf-render': Figure(render_figure, render_tables, render_check),
    'perf-write': Figure(write_figure, write_tables, write_check),
    'perf-stream': Figure(stream_figure, lambda data: '(tables: perf-write)', lambda data: []),
    'perf-extensions': Figure(extensions_figure, extensions_tables, extensions_check),
    'perf-memory': Figure(memory_figure, memory_tables, memory_check),
    'perf-scaling': Figure(scaling_figure, scaling_tables, scaling_check),
    'perf-compilers': Figure(compilers_figure, compilers_tables, compilers_check),
    'perf-cmark': Figure(cmark_figure, cmark_tables, cmark_check),
    'perf-tree-parse': Figure(icicle_figure('parse', 'THE PARSE OF THE GENERATED DOCUMENT, CALL TREE (GFORTRAN)',
                                            'Icicle chart of the call tree of the parse of the generated document, '
                                            'gfortran: each row the calls of the row above, widths the inclusive '
                                            'instructions'), icicle_tables('parse'), lambda data: []),
    'perf-tree-write': Figure(icicle_figure('write', 'THE TREE WRITER ON THE GENERATED DOCUMENT, CALL TREE (GFORTRAN)',
                                            'Icicle chart of the call tree of the tree writer on the generated '
                                            'document, gfortran: each row the calls of the row above, widths the '
                                            'inclusive instructions'), icicle_tables('write'), lambda data: []),
    'perf-whatif': Figure(whatif_figure, lambda data: whatif_tables(data) + '\n\n' + backlog_tables(data),
                          lambda data: whatif_check(data) + backlog_check(data)),
}


def expected() -> dict[str, list[tuple[str, str, str, str]]]:
    """The summaries phase 2 of the plan needs, by step: (compiler, corpus, stage, tool) keys of `latest()`."""
    cases = [(c, st) for c in CORPORA for st in MEM_STAGES] + [('report', 'stream')]
    exp: dict[str, list[tuple[str, str, str, str]]] = {}
    exp['2.1-2.3 callgrind'] = [(k, c, st, '') for k in COMPILERS for c, st in cases]
    exp['2.1-2.3 phases'] = [(k, c, st, 'phases') for k in COMPILERS for c, st in cases]
    exp['2.4 extensions'] = ([(k, f'docs+{e}', st, '') for k in COMPILERS for e in EXTENSIONS
                              for st in ('parse', 'render')]
                             + [(k, ALL, st, '') for k in COMPILERS for st in ('parse', 'render')]
                             + [(k, f'{c}+noop', st, 'phases') for k in COMPILERS for c in CORPORA
                                for st in ('parse', 'render')])
    exp['2.5 dhat'] = [(k, c, st, 'dhat') for k in COMPILERS for c, st in cases]
    exp['2.5 massif'] = [(k, c, st, 'massif') for k in COMPILERS for c, st in cases]
    exp['2.5 callers'] = [(k, c, st, 'callers') for k in COMPILERS for c, st in cases]
    exp['2.6 cachegrind'] = ([(k, c, st, 'cachegrind') for k in COMPILERS for c, st in cases]
                             + [(k, 'generated-1MB', st, 'cachegrind') for k in COMPILERS for st in MEM_STAGES])
    exp['2.7 match'] = [('match', c, st, '') for c, st in cases]
    exp['2.8 cmark'] = [('cmark', c, st, t) for c in CORPORA for st in ('parse', 'render', 'write') for t in ('', 'dhat')]
    return exp


def inventory() -> int:
    """Print the summaries phase 2 needs against those present; return 1 when one is missing."""
    found = latest()
    total = missing = 0
    for step, keys in expected().items():
        absent = [k for k in keys if k not in found]
        total += len(keys)
        missing += len(absent)
        print(f'{step:20s} expected {len(keys):4d}  present {len(keys) - len(absent):4d}')
        for k in absent:
            print(f'    missing {"-".join(x for x in k if x)}')
    print(f'{"phase 2":20s} expected {total:4d}  present {total - missing:4d}  '
          f'({len(found)} distinct summaries under {PROFILES.relative_to(ROOT)})')
    return 1 if missing else 0


def main() -> int:
    """Write (or check) every figure, day and night; print the tables on request."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--check', action='store_true', help='compare with the files on disk, write nothing')
    parser.add_argument('--tables', action='store_true', help="print the page's tables (Markdown)")
    parser.add_argument('--inventory', action='store_true',
                        help='count the summaries phase 2 needs (every stage x corpus x compiler x tool) and exit')
    args = parser.parse_args()
    if args.inventory:
        return inventory()
    tokens = json.loads(TOKENS.read_text(encoding='utf-8'))
    data = Data()
    stale: list[str] = []
    short: list[str] = []
    OUT.mkdir(parents=True, exist_ok=True)
    try:
        for name, fig in FIGURES.items():
            for suffix, colors in (('', tokens['day']), ('-dark', tokens['night'])):
                path = OUT / f'{name}{suffix}.svg'
                content = fig.draw(data, colors)
                if args.check:
                    if not path.exists() or path.read_text(encoding='utf-8') != content:
                        stale.append(str(path.relative_to(ROOT)))
                elif not path.exists() or path.read_text(encoding='utf-8') != content:
                    path.write_text(content, encoding='utf-8')
            short += fig.check(data)
            if args.tables:
                print(f'## {name}\n\n{fig.tables(data)}\n')
    except DataError as e:
        print(f'docs_perf_figures: {e}', file=sys.stderr)
        return 1
    status = 0
    if stale:
        print('docs_perf_figures: out of date: ' + ', '.join(stale), file=sys.stderr)
        status = 1
    if short:
        print(f'docs_perf_figures: a check fails (an attribution under {THRESHOLD:g} %, an experiment, the backlog): '
              + '; '.join(short), file=sys.stderr)
        status = 1
    if status == 0:
        print(f'docs_perf_figures: {len(FIGURES)} figures, {2 * len(FIGURES)} files in {OUT.relative_to(ROOT)}, '
              f'from {len(data.used)} summaries; every attribution >= {THRESHOLD:g} %')
    return status


if __name__ == '__main__':
    sys.exit(main())
