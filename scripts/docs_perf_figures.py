#!/usr/bin/env python3
"""Draw the figures of the performance analysis from the committed profile summaries, and check them.

Usage: python3 -I scripts/docs_perf_figures.py [--check] [--tables]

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

SANS = "Inter, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"
MONO = "'JetBrains Mono', 'DejaVu Sans Mono', Menlo, Consolas, monospace"
SANS_EM = 0.56  # mean advance of a sans character, in em: for sizing boxes around labels, generously

COMPILERS = ('gfortran', 'nvfortran', 'ifx')
CORPORA = ('spec', 'generated', 'docs')
STAGES = ('load', 'parse', 'render', 'write', 'stream', 'all')
TOOLS = ('cachegrind', 'dhat', 'massif', 'nsys', 'vtune', 'phases')
NAME = re.compile(r'^(?P<date>\d{4}-\d{2}-\d{2})-(?P<compiler>gfortran|nvfortran|ifx)-(?P<corpus>.+?)-'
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
            groups: int = 3) -> str:
    """Horizontal stacked bars, one per row, a gap after every `groups` rows; the legend above, totals at the right."""
    margin, width_all, label_w, bar_h, row_gap, group_gap, total_w = 24, 840, 150, 20, 8, 14, 96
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
}


def main() -> int:
    """Write (or check) every figure, day and night; print the tables on request."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--check', action='store_true', help='compare with the files on disk, write nothing')
    parser.add_argument('--tables', action='store_true', help="print the page's tables (Markdown)")
    args = parser.parse_args()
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
        print(f'docs_perf_figures: attribution under {THRESHOLD:g} %: ' + '; '.join(short), file=sys.stderr)
        status = 1
    if status == 0:
        print(f'docs_perf_figures: {len(FIGURES)} figures, {2 * len(FIGURES)} files in {OUT.relative_to(ROOT)}, '
              f'from {len(data.used)} summaries; every attribution >= {THRESHOLD:g} %')
    return status


if __name__ == '__main__':
    sys.exit(main())
