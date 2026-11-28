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

SANS = "Inter, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"
MONO = "'JetBrains Mono', 'DejaVu Sans Mono', Menlo, Consolas, monospace"
MONO_EM = 0.602  # advance of a monospace character, in em (DejaVu Sans Mono, JetBrains Mono: 0.6)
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

FAMILIES = [
    ('GitHub Flavored Markdown', 'gfm_*_extension',
     ['table', 'strikethrough', 'tasklist', 'autolink', 'alert', 'footnote']),
    ('VitePress', 'vp_*_extension',
     ['container', 'math', 'frontmatter', 'anchor', 'attrs', 'import', 'toc', 'fence_title']),
    ('md4c dialect', 'md4c_underline_extension', ['underline']),
]


def families(colors: dict[str, str]) -> str:
    """The CommonMark core, the one extension interface, and the families written through it."""
    width_all, margin = 1180, 24
    chip_h, chip_gap, chip_fs = 30, 10, 13
    card_x = 470
    card_w = width_all - margin - card_x
    rows: list[list[list[str]]] = []
    for _, _, names in FAMILIES:  # chips in rows that fit the card
        lines, current, used = [], [], 0.0
        for n in names:
            w = mono_width(len(n), chip_fs) + 28
            if current and used + w > card_w - 32:
                lines.append(current)
                current, used = [], 0.0
            current.append(n)
            used += w + chip_gap
        lines.append(current)
        rows.append(lines)
    card_hs = [58 + len(r) * (chip_h + chip_gap) for r in rows]
    own_h = 64
    total = sum(card_hs) + own_h + 16 * len(card_hs)
    height_all = round(margin + total + margin + 30)
    svg = Svg(width_all, height_all, colors,
              'The CommonMark core and the extension families written through BARUCH\'s one extension interface: '
              'GitHub Flavored Markdown (6), VitePress (8), the md4c underline (1) and a client\'s own')
    # the core
    core_h = total
    svg.rect(margin, margin, 250, core_h, 'raised', 'line')
    svg.text(margin + 20, margin + 34, 'CommonMark 0.31.2', size=17, weight=600)
    svg.text(margin + 20, margin + 56, 'the core, always on', size=13, color='muted')
    items = ['blocks, then inlines', 'the document tree', 'HTML', 'Markdown, written back', 'walk events',
             'streaming writer']
    for k, item in enumerate(items):
        y = margin + 96 + k * 30
        svg.rect(margin + 20, y - 15, 8, 8, 'ink', rx=2)
        svg.text(margin + 38, y - 7, item, size=13.5)
    svg.text(margin + 20, margin + core_h - 22, '652/652 spec examples', size=13, color='link', weight=600)
    # the interface: a bar between the core and the families
    bar_x = margin + 250 + 48
    svg.rect(bar_x, margin, 108, core_h, 'ground', 'acc', rx=10, width=1.6)
    svg.parts.append(
        f'<text transform="translate({bar_x + 62:g},{margin + core_h / 2:g}) rotate(-90)" font-family="{attr(MONO)}" '
        f'font-size="15" font-weight="600" text-anchor="middle" fill="{colors["ink"]}">markdown_extension</text>')
    svg.parts.append(
        f'<text transform="translate({bar_x + 84:g},{margin + core_h / 2:g}) rotate(-90)" font-family="{attr(SANS)}" '
        f'font-size="12" text-anchor="middle" fill="{colors["muted"]}">one abstract type, a hook per stage</text>')
    svg.line(margin + 250, margin + core_h / 2, bar_x - 4, margin + core_h / 2, arrow=True)
    # the families
    y = margin
    for (title, types, names), lines, h in zip(FAMILIES, rows, card_hs):
        svg.rect(card_x, y, card_w, h, 'raised', 'line')
        svg.text(card_x + 18, y + 27, '', size=15, spans=[(title, 'ink', 600), (f'  {len(names)}', 'link', 600)])
        svg.text(card_x + card_w - 18, y + 27, types, size=12, color='muted', mono=True, anchor='end')
        cy = y + 44
        for row in lines:
            cx = card_x + 18
            for n in row:
                w = mono_width(len(n), chip_fs) + 28
                svg.rect(cx, cy, w, chip_h, 'ground', 'link', rx=chip_h / 2)
                svg.text(cx + w / 2, cy + chip_h / 2 + chip_fs * 0.36, n, size=chip_fs, mono=True, color='link',
                         anchor='middle')
                cx += w + chip_gap
            cy += chip_h + chip_gap
        svg.line(bar_x + 108 + 4, y + h / 2, card_x - 6, y + h / 2, arrow=True)
        y += h + 16
    svg.rect(card_x, y, card_w, own_h, 'none', 'mesh', dash='6 5')
    svg.text(card_x + 18, y + 27, 'Your own', size=15, weight=600)
    svg.text(card_x + 18, y + 48, 'a client extends markdown_extension and registers it: the same hooks as the '
             'families above', size=13, color='muted')
    svg.line(bar_x + 108 + 4, y + own_h / 2, card_x - 6, y + own_h / 2, arrow=True, dash='5 4')
    y += own_h + 16
    svg.text(margin, y + 20, 'Registered in the options, enabled per parse: with none registered, BARUCH is a '
             'CommonMark processor, and the core does not change when they are off.', size=13, color='muted')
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
    cols, tile_w, tile_h, gap, margin = 3, 360, 132, 18, 24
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
        svg.text(x + 20, y + 50, big, size=32, weight=700, color='link')
        svg.text(x + 20, y + 78, title, size=15, weight=600)
        svg.text(x + 20, y + 99, detail, size=12.5, color='muted')
        # the bar: full, since every count is complete
        svg.rect(x + 20, y + tile_h - 20, tile_w - 40, 6, 'line', rx=3)
        fill = (tile_w - 40) * int(passed) / int(total)
        svg.rect(x + 20, y + tile_h - 20, fill, 6, 'acc', rx=3)
    return svg.render()


FIGURES = {
    'taste': taste,
    'families': families,
    'conformance': conformance,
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
