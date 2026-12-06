#!/usr/bin/env python3
"""Draw the documentation's infographics: SVG, in the Rinko palette, one day and one night variant each.

Usage: python3 -I scripts/docs_infographics.py [--check]

The colours are the identity's tokens (docs/brand/tokens.json): ground, raised, line, ink, muted, mesh, acc, link, by
day and by night. Every figure is written twice into docs/public/infographics/: NAME.svg on the day ground, NAME-dark.svg
on the night one (the README's <picture> and the pages' .baruch-day / .baruch-night pair show one of them). No gradient,
glow or shadow; text in the identity's faces with system fallbacks (an SVG shown as an image loads no web font).

What a figure says is either measured or generated: the taste figure is the run of docs/examples/src/taste.f90
(docs/examples/output/taste.ansi, written by scripts/docs_examples.sh: run that first), the conformance counts are those
of docs/reference/conformance.md (scripts/spec.sh, scripts/corpus.sh). The output depends on nothing else, so a second
run changes nothing; --check exits 1, listing the figures, when the files on disk differ from what it would write.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
TOKENS = ROOT / 'docs' / 'brand' / 'tokens.json'
OUT = ROOT / 'docs' / 'public' / 'infographics'
TASTE = ROOT / 'docs' / 'examples' / 'output' / 'taste.ansi'

SANS = "'IBM Plex Sans Variable', 'IBM Plex Sans', 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"
MONO = "'IBM Plex Mono', 'DejaVu Sans Mono', Menlo, Consolas, monospace"
MONO_EM = 0.602  # advance of a monospace character, in em (DejaVu Sans Mono, IBM Plex Mono: 0.6)
SANS_EM = 0.56   # mean advance of a sans character, in em: for sizing boxes around labels, generously

# the extension kinds of the taste document (GFM table and task list): drawn in the link colour, the core's in ink
EXTENSION_KINDS = {'table', 'table_row', 'table_cell', 'task_marker'}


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
            '<defs>'
            f'<marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" '
            f'orient="auto-start-reverse"><path d="M0,1 L9,5 L0,9 z" fill="{colors["muted"]}"/></marker>'
            '</defs>',
        ]

    def rect(self, x: float, y: float, w: float, h: float, fill: str, stroke: str | None = None, rx: float = 10,
             dash: str | None = None, width: float = 1.2) -> None:
        """A rectangle; fill and stroke are palette roles or 'none'."""
        s = f' stroke="{self.c[stroke]}" stroke-width="{width}"' if stroke else ''
        d = f' stroke-dasharray="{dash}"' if dash else ''
        f = 'none' if fill == 'none' else self.c[fill]
        self.parts.append(f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{rx:g}" fill="{f}"{s}{d}/>')

    def text(self, x: float, y: float, content: str, size: float = 14, color: str = 'ink', weight: int = 400,
             mono: bool = False, anchor: str = 'start', spans: list[tuple[str, str, int]] | None = None) -> None:
        """A line of text; spans, when given, are (text, colour role, weight) runs that replace content."""
        family = MONO if mono else SANS
        head = (f'<text x="{x:g}" y="{y:g}" font-family="{attr(family)}" font-size="{size:g}" '
                f'text-anchor="{anchor}" xml:space="preserve"')
        if spans is None:
            self.parts.append(f'{head} font-weight="{weight}" fill="{self.c[color]}">{escape(content)}</text>')
            return
        runs = ''.join(f'<tspan fill="{self.c[r]}" font-weight="{w}">{escape(t)}</tspan>' for t, r, w in spans if t)
        self.parts.append(f'{head}>{runs}</text>')

    def line(self, x1: float, y1: float, x2: float, y2: float, color: str = 'muted', arrow: bool = False,
             width: float = 1.5, dash: str | None = None) -> None:
        """A straight line, with an arrow head at its end on request."""
        m = ' marker-end="url(#arrow)"' if arrow else ''
        d = f' stroke-dasharray="{dash}"' if dash else ''
        self.parts.append(f'<line x1="{x1:g}" y1="{y1:g}" x2="{x2:g}" y2="{y2:g}" stroke="{self.c[color]}" '
                          f'stroke-width="{width:g}"{d}{m}/>')

    def path(self, d: str, color: str = 'muted', arrow: bool = False, width: float = 1.5) -> None:
        """An open path, with an arrow head at its end on request."""
        m = ' marker-end="url(#arrow)"' if arrow else ''
        self.parts.append(f'<path d="{d}" fill="none" stroke="{self.c[color]}" stroke-width="{width:g}"{m}/>')

    def render(self) -> str:
        """The document."""
        return '\n'.join(self.parts) + '\n</svg>\n'


def mono_width(chars: int, size: float) -> float:
    """The width of a monospace run."""
    return chars * MONO_EM * size


def sans_width(text: str, size: float) -> float:
    """An upper estimate of the width of a sans run."""
    return len(text) * SANS_EM * size


def panel(svg: Svg, x: float, y: float, w: float, h: float, title: str) -> None:
    """A raised card with a small title."""
    svg.rect(x, y, w, h, 'raised', 'line')
    svg.text(x + 16, y + 24, title, size=12.5, color='muted', weight=600)


def labelled_arrow(svg: Svg, x1: float, y1: float, x2: float, y2: float, label: str) -> None:
    """An arrow with a monospace label above its middle."""
    svg.line(x1, y1, x2, y2, arrow=True)
    if label:
        svg.text((x1 + x2) / 2, min(y1, y2) - 8, label, size=12, color='link', mono=True, anchor='middle')


# ---- the taste figure: Markdown in -> tree -> HTML / Markdown out ---------------------------------------------------

def taste_sections() -> dict[str, list[str]]:
    """The sections of the taste run: markdown, tree, html, canonical."""
    if not TASTE.exists():
        sys.exit(f'docs_infographics: {TASTE.relative_to(ROOT)} not found: run scripts/docs_examples.sh first')
    sections: dict[str, list[str]] = {}
    current = None
    for raw in TASTE.read_text(encoding='utf-8').splitlines()[1:]:  # the first line is the command
        if raw.startswith('--- '):
            current = raw[4:].strip()
            sections[current] = []
        elif current is not None:
            sections[current].append(raw)
    for name in ('markdown', 'tree', 'html', 'canonical'):
        if name not in sections:
            sys.exit(f'docs_infographics: section "{name}" missing from {TASTE.relative_to(ROOT)}')
        while sections[name] and not sections[name][-1].strip():
            sections[name].pop()
    return sections


def taste(colors: dict[str, str]) -> str:
    """Markdown read into the tree, the tree written as HTML and back as Markdown: the run of taste.f90."""
    s = taste_sections()
    fs, lh, pad, top = 12.5, 16.5, 16, 40
    tree = [line.split(' ', 1) for line in s['tree']]
    handle_w = max(len(h) for h, _ in tree)
    tree_chars = max(handle_w + 1 + len(rest) for _, rest in tree)

    def width(lines: list[str]) -> float:
        return mono_width(max(len(x) for x in lines), fs) + 2 * pad

    def height(lines: list[str]) -> float:
        return top + len(lines) * lh + pad - 4

    gap, margin = 112, 24
    w_md, w_tree, w_html = width(s['markdown']), mono_width(tree_chars, fs) + 2 * pad, width(s['html'] + s['canonical'])
    h_md, h_tree = height(s['markdown']), height(s['tree'])
    h_html, h_can = height(s['html']), height(s['canonical'])
    h_body = max(h_tree, h_html + 18 + h_can)
    legend = 34
    width_all = round(margin + w_md + gap + w_tree + gap + w_html + margin)
    height_all = round(margin + h_body + legend + margin - 6)
    svg = Svg(width_all, height_all, colors,
              'A Markdown text with a GFM table and a task list read into BARUCH\'s document tree, the tree written as '
              'HTML and back as canonical Markdown: the output of docs/examples/src/taste.f90')

    def code(x: float, y: float, lines: list[str]) -> None:
        for k, line in enumerate(lines):
            svg.text(x + pad, y + top + k * lh + fs * 0.35, line, size=fs, mono=True,
                     color='muted' if line.lstrip().startswith('<') and line.strip().endswith('>')
                     and '>' not in line.strip()[1:-1] else 'ink')

    x_md, x_tree = margin, margin + w_md + gap
    x_out = x_tree + w_tree + gap
    y_md = margin + (h_tree - h_md) / 2 if h_tree > h_md else margin
    panel(svg, x_md, y_md, w_md, h_md, 'Markdown in')
    code(x_md, y_md, s['markdown'])
    # the tree: handle (muted, right-aligned), indentation, kind (ink, or link for an extension kind), text literal
    panel(svg, x_tree, margin, w_tree, h_tree, 'The document tree')
    for k, (handle, rest) in enumerate(tree):
        y = margin + top + k * lh + fs * 0.35
        indent = len(rest) - len(rest.lstrip(' '))
        body = rest.lstrip(' ')
        kind, _, literal = body.partition(' ')
        role = 'link' if kind in EXTENSION_KINDS else 'ink'
        svg.text(x_tree + pad, y, '', size=fs, mono=True, spans=[
            (handle.rjust(handle_w) + ' ', 'muted', 400), (' ' * indent, 'ink', 400),
            (kind, role, 600 if kind in EXTENSION_KINDS else 400), ((' ' + literal) if literal else '', 'muted', 400)])
    # the outputs
    y_html = margin
    y_can = margin + h_html + 18
    panel(svg, x_out, y_html, w_html, h_html, 'HTML out')
    code(x_out, y_html, s['html'])
    panel(svg, x_out, y_can, w_html, h_can, 'Markdown out, canonical style')
    code(x_out, y_can, s['canonical'])
    # the arrows
    mid_md = y_md + h_md / 2
    labelled_arrow(svg, x_md + w_md + 6, mid_md, x_tree - 8, mid_md, 'parse')
    labelled_arrow(svg, x_tree + w_tree + 6, y_html + h_html / 2, x_out - 8, y_html + h_html / 2, 'render_html')
    labelled_arrow(svg, x_tree + w_tree + 6, y_can + h_can / 2, x_out - 8, y_can + h_can / 2, 'write_markdown')
    # the legend
    y = margin + h_body + 24
    svg.text(margin, y, '', size=12.5, spans=[
        ('core kind', 'ink', 600), ('   ', 'ink', 400), ('extension kind', 'link', 600),
        (' (GFM table and task list, registered in the options)   ', 'muted', 400),
        ('12', 'muted', 600), (' a node\'s handle: its index in the flat arrays, in order of creation', 'muted', 400)])
    return svg.render()


# ---- the extension families ---------------------------------------------------------------------------------------
# The figures below are drawn about 840 px wide, so that a page's text column (about 690 px) shows their text at 11 px
# or more; the taste figure is the gallery's, drawn wide for the home page.

FAMILIES = [
    ('GitHub Flavored Markdown', 'gfm_*_extension',
     ['table', 'strikethrough', 'tasklist', 'autolink', 'alert', 'footnote']),
    ('VitePress', 'vp_*_extension',
     ['container', 'math', 'frontmatter', 'anchor', 'attrs', 'import', 'toc', 'fence_title']),
    ('md4c dialect', 'md4c_underline_extension', ['underline']),
]


def chip_rows(names: list[str], room: float, size: float, gap: float) -> list[list[str]]:
    """Names as chips, in rows that fit a width."""
    lines: list[list[str]] = []
    current: list[str] = []
    used = 0.0
    for n in names:
        w = mono_width(len(n), size) + 26
        if current and used + w > room:
            lines.append(current)
            current, used = [], 0.0
        current.append(n)
        used += w + gap
    lines.append(current)
    return lines


def families(colors: dict[str, str]) -> str:
    """The CommonMark core, the one extension interface, and the families written through it."""
    width_all, margin = 840, 24
    chip_h, chip_gap, chip_fs = 28, 8, 13
    core_w, bar_w, link_gap = 212, 52, 24
    card_x = margin + core_w + link_gap + bar_w + link_gap
    card_w = width_all - margin - card_x
    rows = [chip_rows(names, card_w - 32, chip_fs, chip_gap) for _, _, names in FAMILIES]
    card_hs = [64 + len(r) * (chip_h + chip_gap) for r in rows]
    own_h = 84
    total = sum(card_hs) + own_h + 14 * len(card_hs)
    height_all = round(margin + total + 22 + 44 + margin)
    svg = Svg(width_all, height_all, colors,
              'The CommonMark core and the extension families written through BARUCH\'s one extension interface: '
              'GitHub Flavored Markdown (6), VitePress (8), the md4c underline (1) and a client\'s own')
    # the core
    svg.rect(margin, margin, core_w, total, 'raised', 'line')
    svg.text(margin + 18, margin + 32, 'CommonMark 0.31.2', size=16, weight=600)
    svg.text(margin + 18, margin + 53, 'the core, always on', size=13, color='muted')
    items = ['blocks, then inlines', 'the document tree', 'HTML', 'Markdown, written back', 'walk events',
             'streaming writer']
    for k, item in enumerate(items):
        y = margin + 92 + k * 30
        svg.rect(margin + 18, y - 9, 8, 8, 'ink', rx=2)
        svg.text(margin + 34, y, item, size=13.5)
    svg.text(margin + 18, margin + total - 20, '652/652 spec examples', size=13, color='link', weight=600)
    # the interface: a bar between the core and the families
    bar_x = margin + core_w + link_gap
    svg.rect(bar_x, margin, bar_w, total, 'ground', 'acc', rx=10, width=1.6)
    svg.parts.append(
        f'<text transform="translate({bar_x + bar_w / 2 + 5:g},{margin + total / 2:g}) rotate(-90)" '
        f'font-family="{attr(MONO)}" font-size="15" font-weight="600" text-anchor="middle" '
        f'fill="{colors["ink"]}">markdown_extension</text>')
    svg.line(margin + core_w + 3, margin + total / 2, bar_x - 4, margin + total / 2, arrow=True)
    # the families
    y = margin
    for (title, types, names), lines, h in zip(FAMILIES, rows, card_hs):
        svg.rect(card_x, y, card_w, h, 'raised', 'line')
        svg.text(card_x + 16, y + 26, '', size=15, spans=[(title, 'ink', 600), (f'  {len(names)}', 'link', 700)])
        svg.text(card_x + 16, y + 46, types, size=12, color='muted', mono=True)
        cy = y + 58
        for row in lines:
            cx = card_x + 16
            for n in row:
                w = mono_width(len(n), chip_fs) + 26
                svg.rect(cx, cy, w, chip_h, 'ground', 'link', rx=chip_h / 2)
                svg.text(cx + w / 2, cy + chip_h / 2 + chip_fs * 0.36, n, size=chip_fs, mono=True, color='link',
                         anchor='middle')
                cx += w + chip_gap
            cy += chip_h + chip_gap
        svg.line(bar_x + bar_w + 3, y + h / 2, card_x - 5, y + h / 2, arrow=True)
        y += h + 14
    svg.rect(card_x, y, card_w, own_h, 'none', 'mesh', dash='6 5')
    svg.text(card_x + 16, y + 28, 'Your own', size=15, weight=600)
    svg.text(card_x + 16, y + 50, 'a type extending markdown_extension, registered', size=13, color='muted')
    svg.text(card_x + 16, y + 69, 'in the options: the same hooks as the families', size=13, color='muted')
    svg.line(bar_x + bar_w + 3, y + own_h / 2, card_x - 5, y + own_h / 2, arrow=True, dash='5 4')
    y = margin + total + 30
    svg.text(margin, y, 'Registered in the options, enabled per parse: with none registered, BARUCH is a CommonMark',
             size=13, color='muted')
    svg.text(margin, y + 20, 'processor, and the core does not change when they are off.', size=13, color='muted')
    return svg.render()


# ---- conformance at a glance ----------------------------------------------------------------------------------------

# docs/reference/conformance.md: each count is what scripts/spec.sh (and scripts/corpus.sh) report
CONFORMANCE = [
    ('652', '652', 'CommonMark 0.31.2', 'spec examples, HTML as cmark writes it'),
    ('652', '652', 'Semantic round trip', 'written back, read again: the same tree'),
    ('55', '55', 'GitHub Flavored Markdown', '7 suites: the GFM spec and cmark-gfm tests'),
    ('189', '189', 'VitePress', '8 suites, against VitePress 1.6.4\'s own HTML'),
    ('1134', '1134', 'Documentation pages', 'the author\'s own, round-tripped, every extension on'),
    ('3', '3', 'Compilers', 'gfortran 16.2, nvfortran 26.9, ifx 2026.2'),
]


def conformance(colors: dict[str, str]) -> str:
    """The measured counts, one tile each."""
    cols, tile_w, tile_h, gap, margin = 2, 387, 122, 18, 24
    rows = (len(CONFORMANCE) + cols - 1) // cols
    width_all = margin * 2 + cols * tile_w + (cols - 1) * gap
    height_all = margin * 2 + rows * tile_h + (rows - 1) * gap
    svg = Svg(width_all, height_all, colors,
              'BARUCH at a glance: 652 of 652 CommonMark examples, 652 of 652 round trips, 55 of 55 GFM examples, '
              '189 of 189 VitePress fixtures, 1134 of 1134 documentation pages round-tripped, three compilers')
    for k, (passed, total, title, detail) in enumerate(CONFORMANCE):
        x = margin + (k % cols) * (tile_w + gap)
        y = margin + (k // cols) * (tile_h + gap)
        svg.rect(x, y, tile_w, tile_h, 'raised', 'line')
        big = passed if title == 'Compilers' else f'{passed}/{total}'
        svg.text(x + 20, y + 46, big, size=30, weight=700, color='link')
        svg.text(x + 20, y + 72, title, size=15, weight=600)
        svg.text(x + 20, y + 92, detail, size=13, color='muted')
        # the bar: full, since every count is complete
        svg.rect(x + 20, y + tile_h - 18, tile_w - 40, 6, 'line', rx=3)
        svg.rect(x + 20, y + tile_h - 18, (tile_w - 40) * int(passed) / int(total), 6, 'acc', rx=3)
    return svg.render()


# ---- the pipeline: reader, tree, writers, streaming writer ----------------------------------------------------------

def box(svg: Svg, x: float, y: float, w: float, h: float, title: str, sub: str = '', mono_title: bool = False,
        stroke: str = 'line', fill: str = 'raised', dash: str | None = None, width: float = 1.2) -> None:
    """A card with a title and an optional muted subtitle, both centred."""
    svg.rect(x, y, w, h, fill, stroke, dash=dash, width=width)
    ty = y + h / 2 + (-4 if sub else 5)
    svg.text(x + w / 2, ty, title, size=14.5, weight=600, mono=mono_title, anchor='middle')
    if sub:
        svg.text(x + w / 2, ty + 19, sub, size=12.5, color='muted', anchor='middle')


def section(svg: Svg, x: float, y: float, title: str) -> None:
    """A small heading over a part of a figure."""
    svg.text(x, y, title, size=12, color='muted', weight=600)


def pipeline(colors: dict[str, str]) -> str:
    """Text in, the parse, the tree in the middle, HTML, Markdown and events out; the streaming writer on its own lane."""
    margin, gap, width_all = 24, 36, 840
    w3 = (width_all - 2 * margin - 2 * gap) / 3
    svg = Svg(width_all, 600, colors, '')  # the height is set below, once the rows are placed
    # row 1: in, load, parse
    section(svg, margin, margin + 10, 'READ')
    y1 = margin + 24
    h1 = 128
    box(svg, margin, y1 + 24, w3, 80, 'Markdown', 'a text or a file')
    box(svg, margin + w3 + gap, y1 + 24, w3, 80, 'load, load_file', 'sanitised UTF-8', mono_title=True)
    xp = margin + 2 * (w3 + gap)
    svg.rect(xp, y1, w3, h1, 'raised', 'line')
    svg.text(xp + 16, y1 + 24, 'parse', size=14.5, weight=600, mono=True)
    svg.text(xp + w3 - 16, y1 + 24, 'hooks at every stage', size=12, color='link', anchor='end')
    for k, (title, sub) in enumerate([('blocks', 'line by line'), ('inlines', 'each block\'s text')]):
        by = y1 + 40 + k * 44
        svg.rect(xp + 14, by, w3 - 28, 36, 'ground', 'line', rx=8)
        svg.text(xp + 28, by + 23, '', size=13.5, spans=[(title, 'ink', 600), (f'   {sub}', 'muted', 400)])
    svg.line(xp + w3 / 2, y1 + 77, xp + w3 / 2, y1 + 83, arrow=True, width=1.2)
    for k in range(2):
        x = margin + (k + 1) * w3 + k * gap
        svg.line(x + 4, y1 + 64, x + gap - 5, y1 + 64, arrow=True)
    # row 2: the document, and the three ways out
    y2 = y1 + h1 + 50
    section(svg, margin, y2 - 12, 'THE TREE')
    section(svg, margin + w3 + gap, y2 - 12, 'THREE WAYS OUT')
    out_h, out_gap = 62, 12
    col2 = 2 * w3 + gap
    h2 = 3 * out_h + 2 * out_gap
    svg.rect(margin, y2, w3, h2, 'raised', 'acc', width=1.6)
    svg.text(margin + w3 / 2, y2 + h2 / 2 - 30, 'markdown_document', size=14.5, weight=600, mono=True, anchor='middle')
    for k, line in enumerate(['a flat tree of nodes', 'integer handles', 'source spans and styles']):
        svg.text(margin + w3 / 2, y2 + h2 / 2 + k * 20, line, size=12.5, color='muted', anchor='middle')
    svg.path(f'M{xp + w3 / 2:g},{y1 + h1 + 3:g} V{y1 + h1 + 16:g} H{margin + w3 - 40:g} V{y2 - 4:g}', arrow=True)
    xo = margin + w3 + gap
    outputs = [('render_html', 'HTML: a fragment or a page'),
               ('write_markdown', 'Markdown: recorded or canonical style'),
               ('walk', 'events: enter and leave a block or a span, text')]
    for k, (title, sub) in enumerate(outputs):
        oy = y2 + k * (out_h + out_gap)
        svg.rect(xo, oy, col2, out_h, 'raised', 'line')
        svg.text(xo + 18, oy + 26, title, size=14.5, weight=600, mono=True)
        svg.text(xo + 18, oy + 46, sub, size=12.5, color='muted')
        svg.path(f'M{margin + w3 + 3:g},{y2 + h2 / 2:g} C{margin + w3 + gap / 2:g},{y2 + h2 / 2:g} '
                 f'{xo - gap / 2:g},{oy + out_h / 2:g} {xo - 5:g},{oy + out_h / 2:g}', arrow=True)
    # row 3: the streaming writer
    y3 = y2 + h2 + 50
    svg.line(margin, y3 - 30, width_all - margin, y3 - 30, color='line', width=1)
    section(svg, margin, y3 - 8, 'WRITE AS YOU GO: NO TREE')
    y3 += 6
    box(svg, margin, y3, w3, 70, 'your program', 'while it runs')
    box(svg, margin + w3 + gap, y3, w3, 70, 'markdown_writer', 'a call a block', mono_title=True)
    box(svg, xp, y3, w3, 70, 'Markdown', 'flushed after each block')
    for k in range(2):
        x = margin + (k + 1) * w3 + k * gap
        svg.line(x + 4, y3 + 35, x + gap - 5, y3 + 35, arrow=True)
    height_all = round(y3 + 70 + margin)
    label = ('How BARUCH works: Markdown text loaded as sanitised UTF-8, parsed (blocks, then inlines, with the '
             'extensions\' hooks) into the document tree, which is written as HTML, as Markdown or walked as events; '
             'the streaming writer writes Markdown block by block with no tree')
    svg.parts[:4] = Svg(width_all, height_all, colors, label).parts[:4]  # the header, now that the height is known
    return svg.render()


# ---- the document tree: nodes as rows of flat arrays ----------------------------------------------------------------

def tree_nodes() -> list[tuple[int, int, str, str]]:
    """The taste tree as (handle, depth, kind, literal), in document order."""
    nodes = []
    for line in taste_sections()['tree']:
        handle, rest = line.split(' ', 1)
        depth = (len(rest) - len(rest.lstrip(' '))) // 2
        kind, _, literal = rest.strip().partition(' ')
        nodes.append((int(handle), depth, kind, literal))
    return nodes


def tree_links(nodes: list[tuple[int, int, str, str]]) -> dict[int, dict[str, int]]:
    """Parent, first child and next sibling of every node, from the document order and the depths."""
    links = {h: {'parent': 0, 'first': 0, 'next': 0} for h, _, _, _ in nodes}
    stack: list[tuple[int, int]] = []        # (depth, handle) of the open ancestors
    last_at: dict[int, int] = {}             # the last node seen at each depth, under the current parent
    for h, depth, _, _ in nodes:
        while stack and stack[-1][0] >= depth:
            stack.pop()
        if stack:
            parent = stack[-1][1]
            links[h]['parent'] = parent
            if links[parent]['first'] == 0:
                links[parent]['first'] = h
        prev = last_at.get(depth)
        if prev is not None and links[prev]['parent'] == links[h]['parent']:
            links[prev]['next'] = h
        last_at[depth] = h
        for d in [d for d in last_at if d > depth]:
            del last_at[d]
        stack.append((depth, h))
    return links


def tree_model(colors: dict[str, str]) -> str:
    """The first nodes of the taste document drawn as a tree and as the rows of the flat arrays that hold them."""
    nodes = tree_nodes()
    links = tree_links(nodes)
    shown = [n for n in nodes if n[0] in (1, 2, 10, 3, 11, 16, 12, 13, 17, 14, 15)]
    margin, rh, fs = 24, 30, 13
    cols = [('handle', 70), ('kind', 106), ('parent', 70), ('first child', 98), ('next sibling', 104)]
    table_w = sum(w for _, w in cols)
    width_all = 840
    left_w = width_all - 3 * margin - table_w
    top = margin + 34
    height_all = top + 26 + len(shown) * rh + 62
    svg = Svg(width_all, height_all, colors,
              'The document tree of the taste example: the heading and the paragraph drawn as a tree, and the same '
              'nodes as rows of the flat arrays (kind, parent, first child, next sibling); a node is the integer '
              'index of its row')
    section(svg, margin, margin + 10, 'THE TREE')
    tx = margin * 2 + left_w
    section(svg, tx, margin + 10, 'THE FLAT ARRAYS: ONE ROW A NODE')
    # the tree: one row a node, in document order, elbow connectors from each parent
    pos: dict[int, tuple[float, float]] = {}
    for k, (h, depth, kind, literal) in enumerate(shown):
        x = margin + depth * 26
        y = top + 26 + k * rh
        label = f'{h}  {kind}' + (f' {literal}' if literal else '')
        w = mono_width(len(label), fs) + 22
        svg.rect(x, y + 2, w, 25, 'raised', 'acc' if kind == 'document' else 'line', rx=12.5)
        svg.text(x + 11, y + 19, '', size=fs, mono=True, spans=[
            (str(h), 'link', 700), ('  ', 'ink', 400), (kind, 'ink', 400),
            ((' ' + literal) if literal else '', 'muted', 400)])
        pos[h] = (x, y)
        parent = links[h]['parent']
        if parent in pos:
            px, py = pos[parent]
            svg.path(f'M{px + 12:g},{py + 27:g} V{y + 14.5:g} H{x - 2:g}', color='mesh', width=1.2)
    # the arrays
    x = tx
    for title, w in cols:
        svg.text(x + 8, top + 14, title, size=12.5, weight=600, color='muted')
        x += w
    svg.line(tx, top + 22, tx + table_w, top + 22, color='line', width=1)
    rows = sorted(shown, key=lambda n: n[0])
    for k, (h, _, kind, _) in enumerate(rows):
        y = top + 26 + k * rh
        if k % 2 == 0:
            svg.rect(tx, y + 1, table_w, rh - 2, 'raised', rx=4)
        x = tx
        values = [str(h), kind, str(links[h]['parent']), str(links[h]['first']), str(links[h]['next'])]
        for (title, w), value in zip(cols, values):
            role = 'link' if title == 'handle' else ('muted' if value == '0' else 'ink')
            svg.text(x + 8, y + 20, value, size=fs, mono=True, color=role, weight=700 if title == 'handle' else 400)
            x += w
    y = top + 26 + len(rows) * rh + 24
    svg.text(margin, y, 'A handle is a row, in order of creation; the tree is in the links; 0 is no node. Spans, '
             'styles,', size=13, color='muted')
    svg.text(margin, y + 20, 'texts and each kind\'s own fields are further arrays of the same rows. The table (4) and '
             'the list (5) follow.', size=13, color='muted')
    return svg.render()


# ---- the extension hooks, stage by stage ----------------------------------------------------------------------------

HOOKS = [
    ('Identity and kinds', 'before the parse', ['name', 'register_kinds']),
    ('Blocks', 'line by line', ['block_start', 'block_start_after_core', 'block_continue', 'block_close']),
    ('Content rules', 'what a block holds', ['block_content', 'can_contain', 'contains_inlines']),
    ('Inlines', 'each block\'s text', ['inline_triggers', 'inline_start', 'delimiter_chars', 'delimiter_run',
                                       'delimiter_match']),
    ('Post-processing', 'the whole document', ['post_process']),
    ('Output', 'render, write, walk', ['write_html', 'write_markdown', 'interrupts_paragraph', 'walk_event']),
]
DEFERRED = {'name', 'write_markdown'}


def hooks(colors: dict[str, str]) -> str:
    """The hooks of markdown_extension, grouped by the stage that calls them: two rows of three cards."""
    margin, gap, chip_h, chip_fs, cols, width_all = 24, 16, 28, 13, 3, 840
    col_w = (width_all - 2 * margin - (cols - 1) * gap) / cols
    groups = [HOOKS[k:k + cols] for k in range(0, len(HOOKS), cols)]
    card_hs = [62 + max(len(ns) for _, _, ns in g) * (chip_h + 8) + 6 for g in groups]
    top = margin + 26
    height_all = round(top + sum(card_hs) + gap * (len(groups) - 1) + 82)
    svg = Svg(width_all, height_all, colors,
              'The hooks of markdown_extension by stage: identity and kinds, blocks, content rules, inlines, '
              'post-processing, output; name and write_markdown are deferred, every other hook has a "not mine" '
              'default')
    section(svg, margin, margin + 10, 'MARKDOWN_EXTENSION: THE HOOKS, BY THE STAGE THAT CALLS THEM')
    y = top
    for g, card_h in zip(groups, card_hs):
        for k, (title, sub, names) in enumerate(g):
            x = margin + k * (col_w + gap)
            svg.rect(x, y, col_w, card_h, 'raised', 'line')
            svg.text(x + 16, y + 26, title, size=15, weight=600)
            svg.text(x + 16, y + 45, sub, size=12.5, color='muted')
            for j, n in enumerate(names):
                cy = y + 58 + j * (chip_h + 8)
                deferred = n in DEFERRED
                svg.rect(x + 14, cy, col_w - 28, chip_h, 'link' if deferred else 'ground', 'link', rx=chip_h / 2)
                svg.text(x + col_w / 2, cy + chip_h / 2 + chip_fs * 0.36, n, size=chip_fs, mono=True,
                         color='ground' if deferred else 'link', weight=700 if deferred else 400, anchor='middle')
        y += card_h + gap
    y += 14
    svg.rect(margin, y - 12, 34, 16, 'link', 'link', rx=8)
    svg.text(margin + 44, y + 1, 'deferred: every extension writes it (its name; its nodes written back as Markdown)',
             size=13, color='muted')
    svg.rect(margin, y + 14, 34, 16, 'ground', 'link', rx=8)
    svg.text(margin + 44, y + 27, 'a default that answers "not mine": an extension overrides only what it needs',
             size=13, color='muted')
    return svg.render()


FIGURES = {
    'taste': taste,
    'families': families,
    'conformance': conformance,
    'pipeline': pipeline,
    'tree-model': tree_model,
    'hooks': hooks,
}


def main() -> int:
    """Write (or check) every figure, day and night."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--check', action='store_true', help='compare with the files on disk, write nothing')
    args = parser.parse_args()
    tokens = json.loads(TOKENS.read_text(encoding='utf-8'))
    stale: list[str] = []
    OUT.mkdir(parents=True, exist_ok=True)
    for name, draw in FIGURES.items():
        for suffix, colors in (('', tokens['day']), ('-dark', tokens['night'])):
            path = OUT / f'{name}{suffix}.svg'
            content = draw(colors)
            if args.check:
                if not path.exists() or path.read_text(encoding='utf-8') != content:
                    stale.append(str(path.relative_to(ROOT)))
            elif not path.exists() or path.read_text(encoding='utf-8') != content:
                path.write_text(content, encoding='utf-8')
    if stale:
        print('docs_infographics: out of date: ' + ', '.join(stale), file=sys.stderr)
        return 1
    print(f'docs_infographics: {len(FIGURES)} figures, {2 * len(FIGURES)} files in {OUT.relative_to(ROOT)}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
