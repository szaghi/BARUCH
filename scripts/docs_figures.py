#!/usr/bin/env python3
"""Draw the tutorial's and the cookbook's figures from the runs of the documentation's examples.

Usage: python3 -I scripts/docs_figures.py      (run by scripts/docs_examples.sh, after the runs)

Every figure is drawn from what the examples print (docs/examples/output/*.ansi), from their input files
(docs/examples/files) or from the sources (the extension interface's hooks, src/lib/baruch_extension.F90): nothing is
typed in by hand, and where a figure models what the library does (the order of a walk's events, the blocks a streaming
writer flushes), the model is checked against the counts the run prints, and the script fails when they disagree.

Each figure is written twice into docs/examples/images/: NAME.svg on the day ground, NAME-dark.svg on the night one, in
the Rinko tokens (docs/brand/tokens.json), with the drawing helpers of scripts/docs_infographics.py. The animated ones
are SMIL with discrete steps (no script): they play wherever the image is shown. The output depends on nothing else, so
a second run writes the same bytes (the docs-examples check compares docs/examples).
"""

from __future__ import annotations

import difflib
import importlib.util
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
EX = ROOT / 'docs' / 'examples'
OUT = EX / 'images'
TOKENS = ROOT / 'docs' / 'brand' / 'tokens.json'

# the drawing helpers of the infographics (loaded by path: python3 -I does not put the script's directory on sys.path)
_spec = importlib.util.spec_from_file_location('docs_infographics', ROOT / 'scripts' / 'docs_infographics.py')
INFO = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(INFO)
Svg, mono_width, panel, section, attr, MONO = INFO.Svg, INFO.mono_width, INFO.panel, INFO.section, INFO.attr, INFO.MONO

MARGIN = 24
WIDTH = 840  # the infographics' width: legible in the text column


def fail(message: str) -> None:
    """Stop: a figure cannot be drawn from what the runs say."""
    sys.exit(f'docs_figures: {message}')


def run(run_id: str) -> list[str]:
    """The output of a run, without its command line."""
    path = EX / 'output' / f'{run_id}.ansi'
    if not path.exists():
        fail(f'{path.relative_to(ROOT)} not found: run scripts/docs_examples.sh')
    return path.read_text(encoding='utf-8').rstrip('\n').split('\n')[1:]


def input_file(name: str) -> list[str]:
    """An input file of the examples, by lines."""
    return (EX / 'files' / name).read_text(encoding='utf-8').rstrip('\n').split('\n')


def between(lines: list[str], start: str | None, stop) -> list[str]:
    """The lines after the first one equal to start (from the first line when None) up to the first one where stop is
    true (a predicate, or a line to be equal to), excluded."""
    k = 0 if start is None else lines.index(start) + 1
    out = []
    for line in lines[k:]:
        if (stop(line) if callable(stop) else line == stop):
            break
        out.append(line)
    return out


def code_panel(svg: Svg, x: float, y: float, w: float, lines: list[str], title: str, size: float = 12.5,
               marks: dict[int, str] | None = None) -> float:
    """A raised card of monospace lines; marks: line index -> 'add', 'del', 'hit' (a band behind the line, a sign in the
    gutter). Returns the card's height."""
    lh, top = size * 1.42, 46
    marks = marks or {}
    pad = 30 if marks else 16
    h = top + len(lines) * lh + 12
    panel(svg, x, y, w, h, title)
    for k, line in enumerate(lines):
        base = y + top + k * lh
        mark = marks.get(k)
        if mark:
            band = {'add': 'line', 'del': 'ground', 'hit': 'line'}[mark]
            svg.rect(x + 6, base - size * 0.95, w - 12, lh, band, rx=4)
            sign = {'add': '+', 'del': '−', 'hit': '›'}[mark]
            svg.text(x + 13, base + size * 0.15, sign, size=size, mono=True, weight=700,
                     color='link' if mark != 'del' else 'muted')
        role = 'muted' if mark == 'del' else ('link' if mark == 'add' else 'ink')
        weight = 600 if mark == 'add' else 400
        svg.text(x + pad, base + size * 0.15, line, size=size, mono=True, color=role, weight=weight)
        if mark == 'del' and line.strip():
            lead = len(line) - len(line.lstrip())
            x0 = x + pad + mono_width(lead, size)
            svg.line(x0, base - size * 0.2, x0 + mono_width(len(line.rstrip()) - lead, size), base - size * 0.2,
                     color='muted', width=1.1)
    return h


def code_width(lines: list[str], size: float, marks: bool = False) -> float:
    """The width of a code card holding the lines."""
    return mono_width(max(len(s) for s in lines), size) + (46 if marks else 32)


def wrap(text: str, width: float, size: float) -> list[str]:
    """A sans text cut into lines that fit a width."""
    lines, current = [], []
    for word in text.split():
        if current and INFO.sans_width(' '.join(current + [word]), size) * 0.9 > width:
            lines.append(' '.join(current))
            current = []
        current.append(word)
    return lines + [' '.join(current)]


def legend(svg: Svg, x: float, y: float, items: list[tuple[str, str, str]]) -> None:
    """A row of (sign, colour role, explanation) entries."""
    spans = []
    for sign, role, text in items:
        spans += [(sign, role, 700), (f' {text}     ', 'muted', 400)]
    svg.text(x, y, '', size=12.5, spans=spans)


def finish(svg: Svg, width: float, height: float, colors: dict[str, str], label: str) -> str:
    """Set the header once the size is known."""
    svg.parts[:4] = Svg(round(width), round(height), colors, label).parts[:4]
    svg.width, svg.height = round(width), round(height)
    return svg.render()


# ---- trees as the examples print them: one node a line, two spaces of indentation a level ------------------------------

@dataclass
class Node:
    """A node of a printed tree."""

    kind: str
    detail: str
    depth: int
    children: list[Node] = field(default_factory=list)
    mark: str = 'same'  # or 'add', 'del'

    def signature(self) -> tuple:
        """What the node and its subtree are."""
        return (self.kind, self.detail, tuple(c.signature() for c in self.children))

    def rows(self) -> list[Node]:
        """The subtree in document order."""
        out = [self]
        for c in self.children:
            out += c.rows()
        return out


def parse_tree(lines: list[str]) -> Node:
    """A printed tree: the first line is the root."""
    stack: list[Node] = []
    root = None
    for line in lines:
        depth = (len(line) - len(line.lstrip(' '))) // 2
        kind, _, detail = line.strip().partition(' ')
        node = Node(kind, detail, depth)
        while stack and stack[-1].depth >= depth:
            stack.pop()
        if stack:
            stack[-1].children.append(node)
        elif root is None:
            root = node
        else:
            fail(f'two roots in a printed tree: {line!r}')
        stack.append(node)
    if root is None:
        fail('an empty printed tree')
    return root


def mark_all(node: Node, mark: str) -> None:
    """Mark a subtree."""
    for n in node.rows():
        n.mark = mark


def diff_trees(a: Node, b: Node) -> None:
    """Mark what differs between two trees: a subtree only in a is 'del', only in b 'add'. Two nodes of the same kind
    and detail are paired, and their children compared, when they share a child; else the whole subtree changed."""
    sa = [c.signature() for c in a.children]
    sb = [c.signature() for c in b.children]
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(a=sa, b=sb, autojunk=False).get_opcodes():
        if tag == 'equal':
            continue
        left, right = a.children[i1:i2], b.children[j1:j2]
        j = 0
        for x in left:
            paired = False
            for k in range(j, len(right)):
                y = right[k]
                shared = {c.signature() for c in x.children} & {c.signature() for c in y.children}
                if (x.kind, x.detail) == (y.kind, y.detail) and shared:
                    for skipped in right[j:k]:
                        mark_all(skipped, 'add')
                    diff_trees(x, y)
                    j, paired = k + 1, True
                    break
            if not paired:
                mark_all(x, 'del')
        for skipped in right[j:]:
            mark_all(skipped, 'add')


def tree_rows(root: Node) -> list[str]:
    """The rows of a tree as printed."""
    return [('  ' * n.depth + n.kind + (' ' + n.detail if n.detail else '')) for n in root.rows()]


def tree_panel(svg: Svg, x: float, y: float, w: float, root: Node, title: str, size: float = 12.5) -> float:
    """A printed tree in a card, kinds in ink, details muted, the marks of a comparison. Returns the height."""
    lh, pad, top = size * 1.42, 16, 46
    rows = root.rows()
    h = top + len(rows) * lh + pad - 4
    panel(svg, x, y, w, h, title)
    for k, n in enumerate(rows):
        base = y + top + k * lh
        if n.mark != 'same':
            svg.rect(x + 6, base - size * 0.95, w - 12, lh, 'line' if n.mark == 'add' else 'ground', rx=4)
            svg.text(x + 9, base + size * 0.15, '+' if n.mark == 'add' else '−', size=size, mono=True, weight=700,
                     color='link' if n.mark == 'add' else 'muted')
        kind_role = {'same': 'ink', 'add': 'link', 'del': 'muted'}[n.mark]
        svg.text(x + pad + 4, base + size * 0.15, '', size=size, mono=True, spans=[
            ('  ' * n.depth, 'ink', 400), (n.kind, kind_role, 600 if n.mark == 'add' else 400),
            ((' ' + n.detail) if n.detail else '', 'muted', 400)])
        if n.mark == 'del':
            x0 = x + pad + 4 + mono_width(2 * n.depth, size)
            length = len(n.kind) + (len(n.detail) + 1 if n.detail else 0)
            svg.line(x0, base - size * 0.2, x0 + mono_width(length, size), base - size * 0.2, color='muted',
                     width=1.1)
    return h


def compare_figure(colors: dict[str, str], before: Node, after: Node, titles: tuple[str, str], label: str,
                   notes: list[str], marks: tuple[str, str]) -> str:
    """Two printed trees side by side, what changed marked."""
    diff_trees(before, after)
    size = 12.5
    widths = [mono_width(max(len(r) for r in tree_rows(t)) + 2, size) + 40 for t in (before, after)]
    gap = 40
    width_all = max(WIDTH, MARGIN * 2 + sum(widths) + gap)
    extra = (width_all - MARGIN * 2 - sum(widths) - gap) / 2
    widths = [w + extra for w in widths]
    svg = Svg(100, 100, colors, label)
    h1 = tree_panel(svg, MARGIN, MARGIN, widths[0], before, titles[0], size)
    h2 = tree_panel(svg, MARGIN + widths[0] + gap, MARGIN, widths[1], after, titles[1], size)
    mid = MARGIN + 60
    INFO.labelled_arrow(svg, MARGIN + widths[0] + 6, mid, MARGIN + widths[0] + gap - 6, mid, '')
    y = MARGIN + max(h1, h2) + 26
    legend(svg, MARGIN, y, [('+', 'link', marks[1]), ('−', 'muted', marks[0])])
    for k, note in enumerate(notes):
        svg.text(MARGIN, y + 22 + 20 * k, note, size=13, color='muted')
    return finish(svg, width_all, y + 20 * len(notes) + 22, colors, label)


# ---- tutorial 1: the tree built, then edited --------------------------------------------------------------------------

def t01_edit(colors: dict[str, str]) -> str:
    """The tree of chapter 1 as built, and after prepend, unlink and compact: the two trees its run prints."""
    out = run('t01_document')
    before = parse_tree(between(out, 'The document:', lambda s: s.startswith('nodes:')))
    moved = next((s for s in out if s.startswith('the new item, handle')), None)
    if moved is None:
        fail('t01_document: the compact map line is missing')
    k = out.index(moved)
    after = parse_tree([s for s in out[k + 1:] if s.strip()])
    unlink = next(s for s in out if s.startswith('after unlink:'))
    compact = next(s for s in out if s.startswith('after compact:'))
    notes = [f'{unlink}: the unlinked item, its paragraph and its text are tombstones;',
             f'{compact}: the live nodes renumbered in order ({moved}).']
    return compare_figure(colors, before, after, ('Built node by node', 'After prepend_child, unlink, compact'),
                          'The tree of tutorial chapter 1 as built and after its edits: an item prepended, the first '
                          'item unlinked, the document compacted', notes, ('unlinked', 'prepended'))


# ---- tutorial 2: the hooks the chapter's extensions override, and the tree with and without one ----------------------

def hook_names() -> list[str]:
    """The hooks of markdown_extension, as its type declares them."""
    text = (ROOT / 'src' / 'lib' / 'baruch_extension.F90').read_text(encoding='utf-8')
    body = re.search(r'type, abstract :: markdown_extension(.*?)endtype markdown_extension', text, re.S | re.I)
    if body is None:
        fail('markdown_extension not found in src/lib/baruch_extension.F90')
    return re.findall(r'^\s*procedure\b[^:]*::\s*(\w+)', body.group(1), re.M | re.I)


def overrides(type_name: str) -> list[str]:
    """The hooks a type of the chapter's example overrides."""
    text = (EX / 'src' / 't07_extension.f90').read_text(encoding='utf-8')
    body = re.search(rf'type, extends\(\w+\) :: {type_name}(.*?)endtype {type_name}', text, re.S | re.I)
    if body is None:
        fail(f'{type_name} not found in docs/examples/src/t07_extension.f90')
    return re.findall(r'^\s*procedure\b[^:]*::\s*(\w+)\s*=>', body.group(1), re.M | re.I)


def t02_hooks(colors: dict[str, str]) -> str:
    """The hooks by stage, the ones each extension of the chapter overrides marked."""
    names = hook_names()
    grouped = [n for _, _, ns in INFO.HOOKS for n in ns]
    if sorted(grouped) != sorted(names):
        fail(f'the hooks of docs_infographics.HOOKS differ from markdown_extension: {sorted(set(names) ^ set(grouped))}')
    percent, mark = set(overrides('percent_extension')), set(overrides('mark_extension'))
    margin, gap, chip_h, chip_fs, cols = MARGIN, 16, 28, 13, 3
    col_w = (WIDTH - 2 * margin - (cols - 1) * gap) / cols
    groups = [INFO.HOOKS[k:k + cols] for k in range(0, len(INFO.HOOKS), cols)]
    card_hs = [62 + max(len(ns) for _, _, ns in g) * (chip_h + 8) + 6 for g in groups]
    label = (f'The {len(names)} hooks of markdown_extension by stage: percent_extension overrides {len(percent)} '
             f'(blocks and the %name% trigger), mark_extension {len(mark)} (the == delimiter)')
    svg = Svg(100, 100, colors, label)
    section(svg, margin, margin + 10, f'THE {len(names)} HOOKS: WHAT THE CHAPTER\'S TWO EXTENSIONS OVERRIDE')
    y = margin + 26
    for g, card_h in zip(groups, card_hs):
        for k, (title, sub, hooks) in enumerate(g):
            x = margin + k * (col_w + gap)
            svg.rect(x, y, col_w, card_h, 'raised', 'line')
            svg.text(x + 16, y + 26, title, size=15, weight=600)
            svg.text(x + 16, y + 45, sub, size=12.5, color='muted')
            for j, n in enumerate(hooks):
                cy = y + 58 + j * (chip_h + 8)
                used = n in percent or n in mark
                svg.rect(x + 14, cy, col_w - 28, chip_h, 'ground', 'link' if used else 'line', rx=chip_h / 2,
                         dash=None if used else '4 4')
                svg.text(x + 28, cy + chip_h / 2 + chip_fs * 0.36, n, size=chip_fs, mono=True,
                         color='link' if used else 'muted', weight=600 if used else 400)
                bx = x + col_w - 22
                for tag, owner in (('==', mark), ('%%', percent)):
                    if n in owner:
                        bw = mono_width(2, 11.5) + 10
                        bx -= bw + 4
                        svg.rect(bx, cy + 5, bw, chip_h - 10, 'link' if tag == '%%' else 'acc', rx=(chip_h - 10) / 2)
                        svg.text(bx + bw / 2, cy + chip_h / 2 + 4, tag, size=11.5, mono=True, weight=700,
                                 color='ground', anchor='middle')
        y += card_h + gap
    y += 12
    for k, (tag, role, text) in enumerate([
            ('%%', 'link', f'percent_extension: the %% block and the %name% inline ({len(percent)} hooks)'),
            ('==', 'acc', f'mark_extension: == runs through the delimiter algorithm ({len(mark)} hooks)')]):
        bw = mono_width(2, 11.5) + 10
        svg.rect(margin, y + k * 22 - 12, bw, 18, role, rx=9)
        svg.text(margin + bw / 2, y + k * 22 + 1, tag, size=11.5, mono=True, weight=700, color='ground',
                 anchor='middle')
        svg.text(margin + bw + 10, y + k * 22 + 1, text, size=13, color='muted')
    y += 44
    svg.rect(margin, y - 12, 34, 16, 'ground', 'line', rx=8, dash='4 4')
    svg.text(margin + 44, y + 1, 'not overridden: the default answers "not mine"', size=13, color='muted')
    return finish(svg, WIDTH, y + MARGIN, colors, label)


def t02_disable(colors: dict[str, str]) -> str:
    """The chapter's document parsed with the percent extension enabled, then disabled: the two trees its run prints."""
    out = run('t07_extension')
    enabled = parse_tree(between(out, 'parse stat: 0', ''))
    disabled = parse_tree(between(out, 'with "percent" disabled:', ''))
    return compare_figure(colors, enabled, disabled, ('percent enabled', 'percent disabled'),
                          'The document of tutorial chapter 7 parsed with its extension enabled and disabled: the '
                          'percent_block becomes text of the paragraph above it',
                          ['Disabled, the extension stays registered and its syntax is text: the %% lines continue '
                           'the paragraph', 'above them, and *not* is emphasis again.'],
                          ('only with the extension', 'only without it'))


# ---- tutorial 3: the block structure ----------------------------------------------------------------------------------

CONTAINERS = {'document', 'list', 'item', 'block_quote'}
INLINE = {'text', 'emph', 'strong', 'link', 'image', 'code', 'softbreak', 'linebreak', 'html_inline'}


def inline_summary(node: Node) -> str:
    """A block's inline content as kinds, a span's children in brackets."""
    def one(n: Node) -> str:
        if n.kind == 'text':
            return n.detail
        return n.kind + ('[' + ' '.join(one(c) for c in n.children) + ']' if n.children else '')
    return '  '.join(one(c) for c in node.children if c.kind in INLINE)


def clip(text: str, chars: int) -> str:
    """A text cut to a number of characters, an ellipsis marking the cut."""
    return text if len(text) <= chars else text[:max(chars - 1, 0)] + '…'


def t03_blocks(colors: dict[str, str]) -> str:
    """The block structure of report.md as nested boxes: containers hold blocks, leaf blocks hold inline content."""
    out = run('t02_read')
    root = parse_tree(between(out, '', lambda s: s.startswith('the second item'))[:-1])
    size, lh = 12.5, 17
    label = ('The block structure of report.md as tutorial chapter 2 prints it: the document, lists, items and the '
             'quote are containers; headings, paragraphs, the code block, the break, the definition and the HTML '
             'block are leaves, the inline content inside')
    svg = Svg(100, 100, colors, label)

    def draw(node: Node, x: float, y: float, w: float, level: int) -> float:
        chars = int((w - 28) / mono_width(1, size))
        fill = 'raised' if level % 2 == 0 else 'ground'
        if node.kind in CONTAINERS:
            parts: list[tuple[float, Node]] = []
            cy = y + 32
            # children first, to know the height; drawn after the box
            heights = []
            for c in node.children:
                if c.kind in INLINE:
                    continue
                svg_parts_before = len(svg.parts)
                hc = draw(c, x + 14, cy, w - 28, level + 1)
                heights.append((svg_parts_before, len(svg.parts)))
                parts.append((cy, c))
                cy += hc + 8
            h = cy - y
            box = (f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="10" fill="{colors[fill]}" '
                   f'stroke="{colors["mesh"]}" stroke-width="1.2" stroke-dasharray="5 4"/>')
            title = Svg(1, 1, colors, '')
            title.text(x + 14, y + 21, '', size=size, mono=True, spans=[
                (node.kind, 'ink', 700), ('  ' + clip(node.detail, chars - len(node.kind) - 2), 'muted', 400)])
            first = heights[0][0] if heights else len(svg.parts)
            svg.parts[first:first] = [box, title.parts[-1]]
            return h
        inl = inline_summary(node)
        h = 30 + (lh if inl else 0)
        svg.rect(x, y, w, h, fill, 'link', rx=8, width=1.2)
        svg.text(x + 12, y + 20, '', size=size, mono=True, spans=[
            (node.kind, 'link', 700), ('  ' + clip(node.detail, chars - len(node.kind) - 2), 'muted', 400)])
        if inl:
            svg.text(x + 12, y + 20 + lh, clip(inl, chars), size=11.5, mono=True, color='ink')
        return h

    h = draw(root, MARGIN, MARGIN, WIDTH - 2 * MARGIN, 0)
    y = MARGIN + h + 26
    svg.rect(MARGIN, y - 12, 34, 16, 'ground', 'mesh', rx=6, dash='5 4')
    svg.text(MARGIN + 44, y + 1, 'a container: it holds blocks', size=13, color='muted')
    svg.rect(MARGIN + 300, y - 12, 34, 16, 'ground', 'link', rx=6)
    svg.text(MARGIN + 344, y + 1, 'a leaf block: kind, what it records, its inline nodes', size=13, color='muted')
    return finish(svg, WIDTH, y + MARGIN, colors, label)


# ---- tutorial 4: the walk, event by event (animated) ------------------------------------------------------------------

SPANS = {'emph', 'strong', 'link', 'image'}
TEXTS = {'text', 'code', 'softbreak', 'linebreak', 'html_inline'}
ACCENTED = {'code', 'softbreak', 'linebreak', 'html_inline'}


def walk_events(root: Node) -> list[tuple[str, int]]:
    """The events of a walk over a printed tree, in order: (event, row of the node)."""
    rows = root.rows()
    index = {id(n): k for k, n in enumerate(rows)}
    events: list[tuple[str, int]] = []

    def visit(n: Node) -> None:
        k = index[id(n)]
        if n.kind in TEXTS:
            events.append(('EVENT_TEXT', k))
            return
        enter, leave = (('EVENT_ENTER_SPAN', 'EVENT_LEAVE_SPAN') if n.kind in SPANS
                        else ('EVENT_ENTER_BLOCK', 'EVENT_LEAVE_BLOCK'))
        events.append((enter, k))
        for c in n.children:
            visit(c)
        events.append((leave, k))
    visit(root)
    return events


def discrete(attribute: str, values: list[str], times: list[float], total: float) -> str:
    """An attribute taking each value from its time on, the animation restarting after total seconds (the first value
    held from 0 when the first time is later: discrete keyTimes start at 0)."""
    if times[0] > 0:
        values, times = [values[0]] + values, [0.0] + times
    keys = ';'.join(f'{t / total:.5f}' for t in times)
    return (f'<animate attributeName="{attribute}" values="{";".join(values)}" keyTimes="{keys}" '
            f'dur="{total:.2f}s" calcMode="discrete" repeatCount="indefinite"/>')


def shown_between(start: float, end: float | None, total: float) -> str:
    """Opacity 1 from start to end (to the restart when None), 0 otherwise."""
    if start <= 0 and end is None:
        return ''
    if start <= 0:
        return discrete('opacity', ['1', '0'], [0.0, end], total)
    if end is None:
        return discrete('opacity', ['0', '1'], [0.0, start], total)
    return discrete('opacity', ['0', '1', '0'], [0.0, start, end], total)


def t04_walk(colors: dict[str, str]) -> str:
    """The walk over report.md, one event at a time: the node on the tree, the event in the log, the counts growing to
    the ones the run of chapter 3 prints."""
    tree = run('t02_read')
    root = parse_tree(between(tree, '', lambda s: s.startswith('the second item'))[:-1])
    events = walk_events(root)
    counts = {e: sum(1 for x, _ in events if x == e) for e in ('EVENT_ENTER_BLOCK', 'EVENT_LEAVE_BLOCK', 'EVENT_TEXT')}
    printed = next((s for s in run('t03_render') if s.startswith('blocks entered')), '')
    m = re.match(r'blocks entered (\d+), left (\d+), texts (\d+)', printed)
    if not m or [int(v) for v in m.groups()] != list(counts.values()):
        fail(f'the walk drawn ({counts}) differs from the run of t03_render ({printed!r})')
    rows = root.rows()
    size, lh = 12, 17
    step, hold = 0.55, 3.0
    times = [0.4 + k * step for k in range(len(events))]
    total = times[-1] + hold
    tree_w = mono_width(max(2 * n.depth + len(n.kind) + 1 + min(len(n.detail), 22) for n in rows), size) + 40
    log_x = MARGIN + tree_w + 28
    log_w = WIDTH - MARGIN - log_x
    top = MARGIN + 50
    tree_h = 50 + len(rows) * lh + 4
    label = (f'An animation of the walk over the document of tutorial chapters 2 and 3: {len(events)} events, the node '
             f'of each highlighted on the tree; it ends at blocks entered {counts["EVENT_ENTER_BLOCK"]}, left '
             f'{counts["EVENT_LEAVE_BLOCK"]}, texts {counts["EVENT_TEXT"]}, as the run prints')
    svg = Svg(100, 100, colors, label)
    panel(svg, MARGIN, MARGIN, tree_w, tree_h, 'report.md, the tree')
    # the cursor: a band on the node's row, moving with the events
    ys = [f'{top + k * lh - size - 2:g}' for _, k in events]
    svg.parts.append(f'<rect x="{MARGIN + 6}" y="{ys[0]}" width="{tree_w - 12:g}" height="{lh + 1}" rx="4" '
                     f'fill="{colors["line"]}" stroke="{colors["acc"]}" stroke-width="1.2">'
                     f'{discrete("y", ys, times, total)}</rect>')
    for k, n in enumerate(rows):
        role = 'link' if n.kind in SPANS else ('muted' if n.kind in TEXTS else 'ink')
        svg.text(MARGIN + 16, top + k * lh, '', size=size, mono=True, spans=[
            ('  ' * n.depth, 'ink', 400), (n.kind, role, 600 if role == 'ink' else 400),
            (' ' + clip(n.detail, 22) if n.detail else '', 'muted', 400)])
    # the log: the events so far, the last at the bottom of its window
    window = 16
    log_h = 50 + window * lh + 4
    panel(svg, log_x, MARGIN, log_w, log_h, 'options%walk: node and event, call after call')
    clip_top = top - size - 3
    svg.parts.append(f'<clipPath id="log"><rect x="{log_x}" y="{clip_top:g}" width="{log_w:g}" '
                     f'height="{window * lh:g}"/></clipPath>')
    svg.parts.append('<g clip-path="url(#log)"><g>')
    if len(events) > window:
        offsets = ['0 0'] + [f'0 {-(k + 1 - window) * lh}' for k in range(window, len(events))]
        keys = ';'.join(f'{t / total:.5f}' for t in [0.0] + times[window:])
        svg.parts.append(f'<animateTransform attributeName="transform" type="translate" values="{";".join(offsets)}" '
                         f'keyTimes="{keys}" dur="{total:.2f}s" calcMode="discrete" repeatCount="indefinite"/>')
    for k, (event, row) in enumerate(events):
        n = rows[row]
        role = 'link' if 'SPAN' in event else ('muted' if event == 'EVENT_TEXT' else 'ink')
        content = (f'<tspan fill="{colors["muted"]}">{k + 1:>2} </tspan><tspan fill="{colors[role]}">{event:<17}'
                   f'</tspan><tspan fill="{colors["ink"]}"> {escape(n.kind)}</tspan>'
                   + (f'<tspan fill="{colors["muted"]}"> {escape(clip(n.detail, 14))}</tspan>'
                      if n.kind == 'text' else ''))
        svg.parts.append(f'<text x="{log_x + 16}" y="{top + k * lh:g}" font-family="{attr(MONO)}" font-size="{size}" '
                         f'xml:space="preserve" opacity="0">{content}{shown_between(times[k], None, total)}</text>')
    svg.parts.append('</g></g>')
    # the counts
    cy = MARGIN + log_h + 30
    names = [('EVENT_ENTER_BLOCK', 'blocks entered'), ('EVENT_LEAVE_BLOCK', 'left'), ('EVENT_TEXT', 'texts')]
    cx = log_x
    for event, title in names:
        svg.text(cx, cy, title, size=13, color='muted')
        tx = cx + INFO.sans_width(title, 13) * 0.86 + 6
        when = [times[k] for k, (e, _) in enumerate(events) if e == event]
        for v in range(len(when) + 1):
            start = 0.0 if v == 0 else when[v - 1]
            end = when[v] if v < len(when) else None
            anim = shown_between(start, end, total)
            opacity = '' if v == 0 and not anim else (' opacity="0"' if v > 0 else '')
            svg.parts.append(f'<text x="{tx:g}" y="{cy}" font-family="{attr(MONO)}" font-size="15" font-weight="700" '
                             f'fill="{colors["link"]}"{opacity}>{v}{anim}</text>')
        cx = tx + 40
    svg.text(log_x, cy + 26, 'The run of chapter 3 prints the same counts at the end:', size=12.5, color='muted')
    svg.text(log_x, cy + 46, printed, size=12.5, mono=True)
    height = max(MARGIN + tree_h, cy + 46) + MARGIN
    return finish(svg, WIDTH, height, colors, label)


# ---- tutorial 5: inline nodes and their bytes in the source ----------------------------------------------------------

def t05_spans(colors: dict[str, str]) -> str:
    """Two blocks of chapter 4's document, each inline node a bracket under its bytes: the quote's paragraph (its >
    markers belong to no node) and the paragraph of emphasis, links and an image."""
    out = run('t04_inlines')
    source = between(out, None, 'heading')[:-1]
    offsets, pos = [], 1
    for line in source:
        offsets.append(pos)
        pos += len(line) + 1
    listing = between(out, 'heading', lambda s: s.startswith('<h1>'))
    # the nodes of each paragraph: (depth, kind, first, last)
    blocks: list[list[tuple[int, str, int, int]]] = []
    for line in ['heading'] + listing:
        if not line.startswith(' ') and line.strip():
            blocks.append([])
            continue
        m = re.match(r'( +)(\w+)\s+(\d+)-(\d+)', line)
        if m:
            blocks[-1].append(((len(m.group(1)) - 2) // 2, m.group(2), int(m.group(3)), int(m.group(4))))
    chosen = [(blocks[1], 'A paragraph in a block quote: the "> " markers are bytes of no inline node'),
              (blocks[3], 'Emphasis, links and an image are spans: their children are under them')]
    size = 12.5
    cw = mono_width(1, size)
    label = ('The inline nodes of two paragraphs of tutorial chapter 4, each drawn as a bracket under its bytes in the '
             'source: a node\'s span is exactly its bytes, the quote\'s markers outside every node')
    svg = Svg(100, 100, colors, label)
    y = MARGIN
    for nodes, title in chosen:
        first, last = min(n[2] for n in nodes), max(n[3] for n in nodes)
        lines = [k for k in range(len(source)) if offsets[k] <= last and offsets[k] + len(source[k]) >= first]
        depth = max(n[0] for n in nodes) + 1
        lanes: dict[tuple[int, int, int], int] = {}
        used = {k: [0] * depth for k in lines}
        for k in lines:
            for d in range(depth):
                ends: list[float] = []
                for _, kind, a, b in sorted((n for n in nodes if n[0] == d), key=lambda n: n[2]):
                    lo, hi = max(a, offsets[k]), min(b, offsets[k] + len(source[k]))
                    if lo > hi:
                        continue
                    centre = (lo + hi + 1) / 2 * cw
                    half = mono_width(len(kind), 10.5) / 2 + 3
                    lane = 0
                    while lane < len(ends) and ends[lane] > centre - half:
                        lane += 1
                    if lane == len(ends):
                        ends.append(0.0)
                    ends[lane] = centre + half
                    lanes[(k, d, a)] = lane
                used[k][d] = len(ends)
        row_hs = {k: [(12 + 12 * u + 4) if u else 0 for u in used[k]] for k in lines}
        h = 40 + sum(22 + sum(row_hs[k]) + 8 for k in lines) + 4
        panel(svg, MARGIN, y, WIDTH - 2 * MARGIN, h, title)
        x0 = MARGIN + 20
        base = y + 58
        for k in lines:
            line = source[k]
            covered = set()
            for d, kind, a, b in nodes:
                covered.update(range(a, b + 1))
            spans = []
            for i, ch in enumerate(line):
                spans.append((ch, 'ink' if offsets[k] + i in covered else 'mesh', 400))
            svg.text(x0, base, '', size=size, mono=True, spans=spans)
            if offsets[k] + len(line) in covered:  # the line ending, part of a node
                svg.text(x0 + mono_width(len(line), size), base, '↵', size=size, mono=True, color='acc')
            # the brackets of the nodes on this line, a row per depth; a label that would collide with the one
            # before it in its row goes on a lane further down
            for d, kind, a, b in nodes:
                lo, hi = max(a, offsets[k]), min(b, offsets[k] + len(line))
                if lo > hi:
                    continue
                bx0 = x0 + (lo - offsets[k]) * cw + 1
                bx1 = x0 + (hi - offsets[k] + 1) * cw - 1
                by = base + 8 + sum(row_hs[k][:d])
                role = 'link' if kind in SPANS else ('acc' if kind in ACCENTED else 'mesh')
                svg.path(f'M{bx0:g},{by:g} v5 H{bx1:g} v-5', color=role, width=1.3)
                lane = lanes[(k, d, a)]
                ly = by + 17 + 12 * lane
                if lane:
                    svg.line((bx0 + bx1) / 2, by + 6, (bx0 + bx1) / 2, ly - 9, color='line', width=0.8)
                svg.text((bx0 + bx1) / 2, ly, kind, size=10.5, mono=True, color='muted' if role == 'mesh' else role,
                         anchor='middle')
            base += 22 + sum(row_hs[k]) + 8
        y += h + 16
    y += 8
    for k, (role, text) in enumerate([('mesh', 'text'), ('link', 'a span: emph, strong, link, image'),
                                      ('acc', 'code, raw HTML, a line break (↵: the line ending, in the break)')]):
        x = MARGIN + [0, 90, 380][k]
        svg.path(f'M{x:g},{y - 8:g} v5 h26 v-5', color=role, width=1.3)
        svg.text(x + 34, y, text, size=12.5, color='muted')
    svg.text(MARGIN, y + 22, 'Bytes in ink belong to an inline node; the quote\'s "> " (lighter) belong to the quote.',
             size=12.5, color='muted')
    return finish(svg, WIDTH, y + 22 + MARGIN, colors, label)


# ---- tutorial 6: the recorded and the canonical style -----------------------------------------------------------------

def t06_styles(colors: dict[str, str]) -> str:
    """The edited document of chapter 5 written in its recorded style and in the canonical one, side by side: the
    edited lines marked, the lines where the two styles differ banded."""
    out = run('t05_write')
    recorded = between(out, out[0], '----- canonical')
    canonical = between(out, '----- canonical', lambda s: s.startswith('reads back'))
    edit = (EX / 'snippets' / 't05_write-edit.f90').read_text(encoding='utf-8')
    literals = re.findall(r"set_literal\([^,]+,\s*'([^']*)'\)", edit)
    edited = lambda s: any(lit and lit in s.replace('\\', '') for lit in literals)  # noqa: E731
    marks_r: dict[int, str] = {}
    marks_c: dict[int, str] = {}
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(a=recorded, b=canonical, autojunk=False).get_opcodes():
        if tag != 'equal':
            marks_r.update({k: 'hit' for k in range(i1, i2)})
            marks_c.update({k: 'hit' for k in range(j1, j2)})
    size = 12.5
    width_all = max(WIDTH, 2 * MARGIN + max(code_width(recorded, size, True), code_width(canonical, size, True)) + 60)
    w = width_all - 2 * MARGIN
    label = ('The document of tutorial chapter 5 after its edits, written in the recorded style and in the canonical '
             'style: the lines where the styles differ are banded, the edited lines marked')
    svg = Svg(100, 100, colors, label)
    h1 = code_panel(svg, MARGIN, MARGIN, w, recorded, 'write_markdown: the recorded style', size, marks_r)
    y2 = MARGIN + h1 + 16
    h2 = code_panel(svg, MARGIN, y2, w, canonical, 'write_markdown(canonical=.true.): the canonical style', size,
                    marks_c)
    for y0, lines in ((MARGIN, recorded), (y2, canonical)):
        for k, line in enumerate(lines):
            if edited(line):
                yk = y0 + 46 + k * size * 1.42
                x0 = MARGIN
                svg.text(x0 + w - 12, yk + size * 0.15, 'edited', size=11, color='link', weight=700, anchor='end')
    y = y2 + h2 + 26
    legend(svg, MARGIN, y, [('›', 'link', 'the two styles write the line differently'),
                            ('edited', 'link', 'a node the program changed or added')])
    svg.text(MARGIN, y + 22, 'Unedited, the recorded style writes the source back byte for byte; both outputs read '
             'back to the same tree.', size=13, color='muted')
    return finish(svg, width_all, y + 22 + MARGIN, colors, label)


# ---- tutorial 7 and the residual recipe: a report written block by block (animated) ------------------------------------

def flushes(lines: list[str]) -> list[tuple[str, list[str]]]:
    """A file written by markdown_writer, cut where its writes end: (the call that wrote it, its lines, the blank line
    separating it from the block before included)."""
    units: list[tuple[str, list[str]]] = []
    k = 0
    while k < len(lines):
        lead = []
        while k < len(lines) and not lines[k].strip():
            lead.append(lines[k])
            k += 1
        if k >= len(lines):
            break
        line = lines[k]
        if line.startswith('```') or line.startswith('~~~'):
            fence = line[:3]
            j = k + 1
            while j < len(lines) and not lines[j].startswith(fence):
                j += 1
            units.append(('code_block(code, info)', lead + lines[k:j + 1]))
            k = j + 1
        elif line.startswith('#'):
            level = len(line) - len(line.lstrip('#'))
            units.append((f'heading({level}, text)', lead + [line]))
            k += 1
        elif line.startswith('- '):
            units.append(('item(text)', lead + [line]))
            k += 1
        elif line.startswith('|'):
            if lead and k + 1 < len(lines) and set(lines[k + 1].replace('|', '').strip()) <= set('-: '):
                units.append(('begin_table(header, widths)', lead + lines[k:k + 2]))
                k += 2
            else:
                units.append(('table_row(row)', lead + [line]))
                k += 1
        elif line.startswith('>'):
            j = k
            while j < len(lines) and lines[j].startswith('>'):
                j += 1
            units.append(('paragraph(text) in a quote', lead + lines[k:j]))
            k = j
        else:
            j = k
            while j < len(lines) and lines[j].strip() and not lines[j].startswith(('#', '|', '- ', '>', '```')):
                j += 1
            units.append(('paragraph(text)', lead + lines[k:j]))
            k = j
    return units


def stream_figure(colors: dict[str, str], file_lines: list[str], name: str, label: str, peek: tuple[int, str] | None,
                  note: str) -> str:
    """The file as the writer writes it: each unit appears when its call returns, the call highlighted."""
    units = flushes(file_lines)
    if sum(len(u) for _, u in units) != len(file_lines):
        fail(f'{name}: the flushes do not cover the file')
    size, lh = 12, 16.5
    step, row_step, hold = 0.8, 1.0, 4.0
    times, t = [], 0.6
    for call, _ in units:
        times.append(t)
        t += row_step if call.startswith('table_row') else step
    total = t + hold
    calls_w = 236
    file_x = MARGIN + calls_w + 28
    file_w = WIDTH - MARGIN - file_x
    top = MARGIN + 50
    n_lines = len(file_lines)
    file_h = 50 + n_lines * lh + 4
    calls_h = 50 + len(units) * 21 + 2
    svg = Svg(100, 100, colors, label)
    panel(svg, MARGIN, MARGIN, calls_w, calls_h, 'the program: report%…')
    panel(svg, file_x, MARGIN, file_w, file_h, name)
    # the calls, each highlighted from its time on until the next one
    ys = [f'{top + k * 21 - 14:g}' for k in range(len(units))]
    svg.parts.append(f'<rect x="{MARGIN + 6}" y="{ys[0]}" width="{calls_w - 12}" height="20" rx="4" '
                     f'fill="{colors["line"]}" stroke="{colors["acc"]}" stroke-width="1.2">'
                     f'{discrete("y", ys, times, total)}</rect>')
    for k, (call, _) in enumerate(units):
        svg.text(MARGIN + 16, top + k * 21, call, size=11.5, mono=True,
                 color='link' if call.startswith('table_row') else 'ink')
    # the file, its lines appearing with their flush; the last flushed lines in the link colour until the next flush
    row = 0
    for k, (_, lines) in enumerate(units):
        end = times[k + 1] if k + 1 < len(units) else None
        for line in lines:
            y = top + row * lh
            fresh = shown_between(times[k], end, total)
            old = shown_between(end, None, total) if end is not None else None
            for role, anim, weight in (('link', fresh, 600), ('ink', old, 400)):
                if anim is None:
                    continue
                svg.parts.append(f'<text x="{file_x + 16}" y="{y:g}" font-family="{attr(MONO)}" font-size="{size}" '
                                 f'font-weight="{weight}" fill="{colors[role]}" xml:space="preserve" opacity="0">'
                                 f'{escape(line)}{anim}</text>')
            row += 1
    # a counter of the lines on disk, and the peek
    cy = MARGIN + calls_h + 28
    svg.text(MARGIN, cy, 'lines on disk:', size=13, color='muted')
    count, counts = 0, []
    for k, (_, lines) in enumerate(units):
        count += len(lines)
        counts.append(count)
    for k, c in enumerate(counts):
        end = times[k + 1] if k + 1 < len(units) else None
        svg.parts.append(f'<text x="{MARGIN + 100}" y="{cy}" font-family="{attr(MONO)}" font-size="15" '
                         f'font-weight="700" fill="{colors["link"]}" opacity="0">{c}'
                         f'{shown_between(times[k], end, total)}</text>')
    y = cy
    if peek is not None:
        after, text = peek
        k = [j for j, (call, _) in enumerate(units) if call.startswith('table_row')][after - 1]
        if counts[k] != int(re.search(r'(\d+) lines', text)[1]):
            fail(f'{name}: the peek ({text!r}) does not match the {counts[k]} lines written by then')
        svg.parts.append(f'<g opacity="0">{shown_between(times[k], None, total)}'
                         f'<rect x="{MARGIN}" y="{cy + 16}" width="{calls_w}" height="46" rx="8" '
                         f'fill="{colors["raised"]}" stroke="{colors["acc"]}" stroke-width="1.4"/>'
                         f'<text x="{MARGIN + 12}" y="{cy + 35}" font-family="{attr(INFO.SANS)}" font-size="12.5" '
                         f'fill="{colors["ink"]}" font-weight="600">the program reads the file:</text>'
                         f'<text x="{MARGIN + 12}" y="{cy + 53}" font-family="{attr(MONO)}" font-size="11.5" '
                         f'fill="{colors["link"]}">{escape(text)}</text></g>')
        y = cy + 62
    words, line_words, notes = note.split(), [], []
    for word in words:
        if INFO.sans_width(' '.join(line_words + [word]), 12.5) * 0.92 > calls_w:
            notes.append(' '.join(line_words))
            line_words = []
        line_words.append(word)
    notes.append(' '.join(line_words))
    for j, text in enumerate(notes):
        svg.text(MARGIN, y + 28 + 18 * j, text, size=12.5, color='muted')
    height = max(MARGIN + file_h, y + 28 + 18 * len(notes)) + MARGIN
    return finish(svg, WIDTH, height, colors, label)


def t07_stream(colors: dict[str, str]) -> str:
    """The report of chapter 6 appearing in its file as the program writes it."""
    lines = run('t06_report-file')
    blocks = int(re.match(r'run-report.md: (\d+) blocks', run('t06_report')[0])[1])
    return stream_figure(colors, lines, 'run-report.md, on disk',
                         f'An animation of run-report.md as tutorial chapter 6 writes it: each call that completes a '
                         f'block writes it and flushes the file, the table row by row ({blocks} blocks read back)',
                         None, 'Each call that completes a block writes it and flushes the file before it returns: '
                         'the file is a document of the blocks so far at any moment.')


def residual_stream(colors: dict[str, str]) -> str:
    """The residual table growing row by row, the program reading the file after step 3."""
    lines = run('residual_table-file')
    peek = run('residual_table')[0]
    return stream_figure(colors, lines, 'residuals.md, on disk',
                         'An animation of residuals.md as the recipe writes it: the header, then a row a step, each '
                         'flushed; after step 3 the program reads the file, 7 lines', (3, peek),
                         'A killed run leaves the rows written until then; the last line is a whole row.')


# ---- cookbook: an encoding declared or not -----------------------------------------------------------------------------

def read_encoding_bytes(colors: dict[str, str]) -> str:
    """A line of notes-1252.md byte by byte: read as windows-1252 (declared) and as UTF-8 (not declared)."""
    raw = (EX / 'files' / 'notes-1252.md').read_bytes().split(b'\n')
    line = raw[2]
    out = run('read_encoding')
    printed = next(s for s in out if s.startswith('3 (bytes'))
    declared = printed.split(': ', 1)[1]
    if line.decode('cp1252') != declared:
        fail(f'read_encoding: windows-1252 of line 3 is not what the run prints ({declared!r})')
    fffd = int(re.search(r'\(U\+FFFD\): (\d+)', next(s for s in out if 'U+FFFD' in s))[1])
    whole = (EX / 'files' / 'notes-1252.md').read_bytes().decode('utf-8', errors='replace').count('�')
    if whole != fffd:
        fail(f'read_encoding: {whole} replacement characters decoded, the run counts {fffd}')
    size = 11.5
    cw = mono_width(1, size)
    cols = []
    special = [i for i, b in enumerate(line) if b >= 0x80]
    keep = [i < 2 or i == len(line) - 1 or min(abs(i - j) for j in special) <= 2 for i in range(len(line))]
    for i, b in enumerate(line):
        if not keep[i]:
            if keep[i - 1]:
                cols.append((None, '…', b'', b'', 2 * cw + 8))
            continue
        ch = bytes([b]).decode('cp1252')
        utf8 = ch.encode('utf-8')
        undeclared = bytes([b]) if b < 0x80 else '�'.encode('utf-8')
        width = max(len(utf8), len(undeclared)) * 3 * cw + 6
        cols.append((b, ch, utf8, undeclared, width))
    label_w = 196
    width_all = MARGIN * 2 + label_w + sum(c[4] for c in cols)
    label = ('A line of a windows-1252 file byte by byte: read with encoding= declared, each byte becomes its character '
             'in UTF-8; read as UTF-8, the bytes that are not UTF-8 become U+FFFD')
    svg = Svg(100, 100, colors, label)
    rows = [('the file\'s bytes', 'windows-1252'), ('encoding=\'windows-1252\'', 'the source, UTF-8'),
            ('no encoding=', 'read as UTF-8')]
    top = MARGIN + 30
    row_h = 58
    for r, (title, sub) in enumerate(rows):
        y = top + r * row_h
        svg.text(MARGIN, y + 18, title, size=12.5, weight=600, mono=r == 1)
        svg.text(MARGIN, y + 35, sub, size=11.5, color='muted')
    x = MARGIN + label_w
    for b, ch, utf8, undeclared, w in cols:
        if b is None:  # bytes left out: ASCII, the same in the three rows
            for r in range(3):
                svg.text(x + w / 2, top + r * row_h + 27, '…', size=13, color='muted', anchor='middle')
            x += w
            continue
        special = b >= 0x80
        for r, (data, char) in enumerate([(bytes([b]), ch), (utf8, ch),
                                          (undeclared, ch if not special else '�')]):
            y = top + r * row_h
            stroke = 'acc' if special and r == 2 else ('link' if special else 'line')
            svg.rect(x + 1, y, w - 2, 44, 'raised', stroke, rx=5, width=1.4 if special else 1)
            svg.text(x + w / 2, y + 18, ' '.join(f'{v:02X}' for v in data), size=size, mono=True,
                     color='link' if special and r < 2 else ('acc' if special else 'muted'),
                     weight=700 if special else 400, anchor='middle')
            svg.text(x + w / 2, y + 36, '·' if char == ' ' else char, size=13, mono=True,
                     color='ink' if not (special and r == 2) else 'acc', anchor='middle')
        x += w
    section(svg, MARGIN, MARGIN + 10, 'LINE 3 OF NOTES-1252.MD, BYTE BY BYTE (… : ASCII LEFT OUT, THE SAME IN EVERY ROW)')
    y = top + 3 * row_h + 14
    svg.text(MARGIN, y, f'The run: line 3 read with encoding= is "{declared}"; read as UTF-8, the file holds {fffd} '
             f'U+FFFD.', size=12.5, color='muted')
    return finish(svg, max(width_all, WIDTH), y + MARGIN - 4, colors, label)


# ---- cookbook: references resolved to their definitions -----------------------------------------------------------------

def normalize(label: str) -> str:
    """A link label as matched: case folded, white space collapsed."""
    return ' '.join(label.split()).casefold()


def list_links_refs(colors: dict[str, str]) -> str:
    """page.md with its reference links joined to the definitions that resolve them, the undefined ones crossed out."""
    page = input_file('page.md')
    out = run('list_links')
    labels = {normalize(m[1]) for s in out for m in [re.match(r'\s+label "([^"]*)"', s)] if m}
    definitions = {}
    for k, line in enumerate(page):
        m = re.match(r'\[([^\]]+)\]:\s*(.*)', line)
        if m:
            definitions[normalize(m[1])] = k
    refs = []  # (line, first column, last column, label, defined)
    for k, line in enumerate(page):
        if k in definitions.values():
            continue
        masked = line
        for m in re.finditer(r'\[([^\]\[]+)\]\[([^\]]*)\]', line):
            label = m[2] or m[1]
            refs.append((k, m.start(), m.end() - 1, label, normalize(label) in labels))
            masked = masked[:m.start()] + ' ' * (m.end() - m.start()) + masked[m.end():]
        for m in re.finditer(r'(?<![\]!])\[([^\]\[]+)\](?![\[(:])', masked):
            refs.append((k, m.start(), m.end() - 1, m[1], normalize(m[1]) in labels))
    for _, _, _, label, defined in refs:
        if defined and normalize(label) not in definitions:
            fail(f'list_links: the run resolves [{label}] but page.md defines no such label')
    size = 11
    cw = mono_width(1, size)
    lh = 24
    text_w = mono_width(max(len(s) for s in page), size)
    lanes = 28
    width_all = MARGIN * 2 + 40 + text_w + lanes + 16 * len([r for r in refs if r[4]])
    width_all = max(width_all, WIDTH)
    label = ('page.md with its reference links joined to the definitions that resolve them, the label matched '
             'whatever its case; the references with no definition stay text')
    svg = Svg(100, 100, colors, label)
    top = MARGIN + 50
    h = 50 + len(page) * lh
    panel(svg, MARGIN, MARGIN, width_all - 2 * MARGIN, h, 'page.md: reference links and their definitions')
    x0 = MARGIN + 20
    for k, line in enumerate(page):
        y = top + k * lh
        if k in definitions.values():
            svg.rect(x0 - 4, y - size - 1, mono_width(len(line), size) + 8, size + 6, 'line', 'acc', rx=4)
        svg.text(x0, y, line, size=size, mono=True, color='ink')
    lane_x = x0 + text_w + 24
    for j, (k, a, b, lab, defined) in enumerate(refs):
        y = top + k * lh
        bx0, bx1 = x0 + a * cw - 2, x0 + (b + 1) * cw + 2
        if defined:
            svg.rect(bx0, y - size - 1, bx1 - bx0, size + 6, 'none', 'link', rx=4, width=1.4)
            dy = top + definitions[normalize(lab)] * lh - size * 0.35
            lx = lane_x + 16 * j
            d_end = x0 + mono_width(len(page[definitions[normalize(lab)]]), size) + 8
            svg.path(f'M{bx1 - 8:g},{y + 5:g} V{y + 9:g} H{lx:g} V{dy:g} H{d_end:g}', color='link', arrow=True,
                     width=1.2)
        else:
            svg.rect(bx0, y - size - 1, bx1 - bx0, size + 6, 'none', 'muted', rx=4, dash='3 3')
            svg.line(bx0 + 2, y - size * 0.35, bx1 - 2, y - size * 0.35, color='muted', width=1.1)
    y = MARGIN + h + 24
    svg.rect(MARGIN, y - 12, 34, 16, 'none', 'link', rx=4, width=1.4)
    svg.text(MARGIN + 44, y + 1, 'a reference resolved (full, collapsed, shortcut)', size=12.5, color='muted')
    svg.rect(MARGIN + 380, y - 12, 34, 16, 'line', 'acc', rx=4)
    svg.text(MARGIN + 424, y + 1, 'a definition', size=12.5, color='muted')
    svg.rect(MARGIN + 540, y - 12, 34, 16, 'none', 'muted', rx=4, dash='3 3')
    svg.text(MARGIN + 584, y + 1, 'no definition: text', size=12.5, color='muted')
    return finish(svg, width_all, y + MARGIN, colors, label)


# ---- cookbook: an edit and its one-line diff ----------------------------------------------------------------------------

def apply_diff(before: list[str], diff: list[str]) -> tuple[list[str], dict[int, str]]:
    """A file and the 'normal' diff the run printed: the unified view (old and new lines) and its marks."""
    view, marks = [], {}
    hunks = []
    k = 0
    while k < len(diff):
        m = re.match(r'(\d+)(?:,(\d+))?c(\d+)(?:,(\d+))?$', diff[k])
        if not m:
            fail(f'unexpected diff line {diff[k]!r}')
        a1, a2 = int(m[1]), int(m[2] or m[1])
        old = [s[2:] for s in diff[k + 1:k + 1 + a2 - a1 + 1]]
        k += 1 + len(old) + 1
        new = []
        while k < len(diff) and diff[k].startswith('> '):
            new.append(diff[k][2:])
            k += 1
        if old != before[a1 - 1:a2]:
            fail('the diff does not apply to the input file')
        hunks.append((a1, a2, new))
    pos = 1
    for a1, a2, new in hunks:
        view += before[pos - 1:a1 - 1]
        for line in before[a1 - 1:a2]:
            marks[len(view)] = 'del'
            view.append(line)
        for line in new:
            marks[len(view)] = 'add'
            view.append(line)
        pos = a2 + 1
    view += before[pos - 1:]
    return view, marks


def diff_figure(colors: dict[str, str], name: str, run_id: str, title: str, label: str, note: str) -> str:
    """The page with the run's edit in place: the old line struck, the new one marked."""
    before = input_file(name)
    out = run(run_id)
    view, marks = apply_diff(before, out)
    svg = Svg(100, 100, colors, label)
    size = 12
    width_all = max(WIDTH, MARGIN * 2 + mono_width(max(len(s) for s in view) + 6, size) + 40)
    h = code_panel(svg, MARGIN, MARGIN, width_all - 2 * MARGIN, view, title, size, marks)
    y = MARGIN + h + 26
    legend(svg, MARGIN, y, [('−', 'muted', 'the line in the page'), ('+', 'link', 'the line written back')])
    svg.text(MARGIN, y + 22, note, size=13, color='muted')
    return finish(svg, width_all, y + 22 + MARGIN, colors, label)


def edit_heading_diff(colors: dict[str, str]) -> str:
    """guide.md with the recipe's heading edit."""
    return diff_figure(colors, 'guide.md', 'edit_heading', 'guide.md written back after the edit: the whole diff',
                       'guide.md written back in its recorded style after one heading\'s text changed: the diff is the '
                       'one line', 'Every other line comes back as the author wrote it: setext headings, + bullets, '
                       '1) with two spaces, the ~~~ fence, ___.')


def edit_table_diff(colors: dict[str, str]) -> str:
    """results.md with the recipe's cell edit."""
    return diff_figure(colors, 'results.md', 'edit_table', 'results.md written back after the edit: the whole diff',
                       'results.md written back after one table cell changed: the diff is the edited row, its padding '
                       'kept', 'The table extension writes each row with its padding in the source, the delimiter row '
                       'as it was.')


# ---- cookbook: a table read into arrays ---------------------------------------------------------------------------------

def read_table_arrays(colors: dict[str, str]) -> str:
    """The table of runs.md and the three arrays the recipe fills from it."""
    page = input_file('runs.md')
    table = [s for s in page if s.startswith('|')]
    values = [s.split() for s in run('read_table')]
    snippet = (EX / 'snippets' / 'read_table-read.f90').read_text(encoding='utf-8')
    names = re.search(r'allocate\((\w+)\(rows\), (\w+)\(rows\), (\w+)\(rows\)\)', snippet)
    if names is None:
        fail('read_table: the arrays are not allocated as expected')
    rows = []
    for v in values:  # a name may hold spaces: the last two fields are the numbers
        rows.append((' '.join(v[:-2]), v[-2], v[-1]))
    if len(rows) != len(table) - 2:
        fail('read_table: the run prints another number of rows than the table has')
    label = ('The table of runs.md read into three arrays, a character, an integer and a real one: the header row '
             'skipped, a row an index')
    svg = Svg(100, 100, colors, label)
    size = 12.5
    w_table = mono_width(max(len(s) for s in table), size) + 40
    h = code_panel(svg, MARGIN, MARGIN, w_table, table, 'runs.md: the table', size, {0: 'hit'})
    x = MARGIN + w_table + 70
    cols = [(names[k + 1], [r[k] for r in rows]) for k in range(3)]
    lh = size * 1.42
    cws = [mono_width(max(len(name) + 2, max(len(v) for v in vals) + 4), size) + 26 for name, vals in cols]
    spare = (WIDTH - MARGIN - x - 2 * 14 - sum(cws)) / 3
    cws = [c + max(spare, 0) for c in cws]
    width_all = max(WIDTH, x + sum(cws) + 2 * 14 + MARGIN)
    cx = x
    for j, (name, vals) in enumerate(cols):
        cw = cws[j]
        if j:
            cx += cws[j - 1] + 14
        svg.rect(cx, MARGIN, cw, h, 'raised', 'link', width=1.3)
        svg.text(cx + 12, MARGIN + 22, name, size=13, mono=True, weight=700, color='link')
        for k, v in enumerate(vals):
            yk = MARGIN + 46 + (k + 2) * lh
            svg.text(cx + 12, yk + size * 0.15, f'({k + 1}) ', size=size, mono=True, color='muted',
                     spans=[(f'({k + 1}) ', 'muted', 400), (v, 'ink', 400)])
    for k in range(len(rows)):
        yk = MARGIN + 46 + (k + 2) * lh - size * 0.3
        INFO.labelled_arrow(svg, MARGIN + w_table + 4, yk, x - 6, yk, '')
    y = MARGIN + h + 26
    svg.text(MARGIN, y, 'The header row (banded) is skipped; each cell\'s text is read with read(text, *). The '
             'run prints the arrays as shown.', size=13, color='muted')
    return finish(svg, width_all, y + MARGIN, colors, label)


# ---- cookbook: a report per MPI rank -------------------------------------------------------------------------------------

def ranks_reports(colors: dict[str, str]) -> str:
    """Each rank its writer and its file; rank 0 also the summary."""
    ranks = 4
    label = ('Four MPI ranks, each with its own markdown_writer writing its own file report-rank-N.md; rank 0 also '
             'writes the summary report.md; the residuals are reduced by MPI, not by BARUCH')
    svg = Svg(100, 100, colors, label)
    gap = 16
    w = (WIDTH - 2 * MARGIN - (ranks - 1) * gap) / ranks
    y0 = MARGIN + 26
    section(svg, MARGIN, MARGIN + 10, 'ONE WRITER PER RANK, ONE FILE PER WRITER')
    for r in range(ranks):
        x = MARGIN + r * (w + gap)
        svg.rect(x, y0, w, 64, 'raised', 'line')
        svg.text(x + w / 2, y0 + 26, f'rank {r}', size=15, weight=600, anchor='middle')
        svg.text(x + w / 2, y0 + 46, 'type(markdown_writer)', size=12, mono=True, color='muted', anchor='middle')
        svg.line(x + w / 2, y0 + 67, x + w / 2, y0 + 112, arrow=True)
        svg.text(x + w / 2 + 8, y0 + 94, 'table_row', size=11.5, color='link', mono=True)
        svg.rect(x, y0 + 116, w, 46, 'ground', 'link', rx=8, width=1.3)
        svg.text(x + w / 2, y0 + 144, f'report-rank-{r}.md', size=12.5, mono=True, color='link', anchor='middle')
    # the reduction between the ranks: MPI's, not BARUCH's
    ry = y0 + 196
    svg.line(MARGIN, ry, WIDTH - MARGIN, ry, color='mesh', dash='6 5', width=1.3)
    svg.text(WIDTH / 2, ry - 8, 'MPI_Allreduce of the residuals (the program\'s, BARUCH knows no MPI)', size=12.5,
             color='muted', anchor='middle')
    svg.line(MARGIN + w / 2, ry + 4, MARGIN + w / 2, ry + 44, arrow=True)
    svg.rect(MARGIN, ry + 48, w, 46, 'ground', 'acc', rx=8, width=1.5)
    svg.text(MARGIN + w / 2, ry + 76, 'report.md', size=12.5, mono=True, color='ink', weight=700, anchor='middle')
    svg.text(MARGIN + w + 18, ry + 68, 'rank 0 opens a second writer for the summary, after the run;', size=13,
             color='muted')
    svg.text(MARGIN + w + 18, ry + 88, 'no two ranks ever write the same file.', size=13, color='muted')
    return finish(svg, WIDTH, ry + 94 + MARGIN, colors, label)


# ---- cookbook: the front matter's title --------------------------------------------------------------------------------

def frontmatter_title(colors: dict[str, str]) -> str:
    """guide-page.md: the front matter block and the heading, and what the recipe reads from each."""
    page = input_file('guide-page.md')
    out = run('frontmatter_title')
    found = dict(s.split(':', 1) for s in out)
    close = page.index('---', 1)
    heading = next(k for k, s in enumerate(page) if s.startswith('# '))
    title = next(k for k in range(1, close) if page[k].startswith('title:'))
    label = ('guide-page.md: the front matter, one raw block whose literal is the lines between the --- delimiters, '
             'the title read from it; the first heading, a block of its own')
    svg = Svg(100, 100, colors, label)
    size = 12.5
    lh = size * 1.42
    w = mono_width(max(len(s) for s in page), size) + 60
    marks = {k: 'hit' for k in range(0, close + 1)}
    marks[heading] = 'hit'
    h = code_panel(svg, MARGIN, MARGIN, w, page, 'guide-page.md', size, marks)
    x = MARGIN + w + 70
    bw = WIDTH - MARGIN - x
    for k, (key, row, sub) in enumerate([
            ('title', title, 'vp_frontmatter_extension: the block\'s literal, the key the client reads'),
            ('heading', heading, 'the first heading: its text node\'s literal')]):
        by = MARGIN + 20 + k * 110
        svg.rect(x, by, bw, 92, 'raised', 'link' if k == 0 else 'line', width=1.3)
        svg.text(x + 14, by + 24, '', size=13, mono=True, spans=[(key + ':', 'muted', 400),
                                                                 (found[key].rstrip(), 'link', 700)])
        for j, text in enumerate(wrap(sub, bw - 28, 12)):
            svg.text(x + 14, by + 46 + 17 * j, text, size=12, color='muted')
        ly = MARGIN + 46 + row * lh - size * 0.3
        svg.path(f'M{MARGIN + w + 4:g},{ly:g} C{x - 30:g},{ly:g} {x - 40:g},{by + 46:g} {x - 5:g},{by + 46:g}',
                 arrow=True)
    y = MARGIN + max(h, 30 + 2 * 110) + 20
    svg.text(MARGIN, y, 'BARUCH parses no YAML: the block keeps its lines as written, and the client reads the keys '
             'it needs.', size=13, color='muted')
    return finish(svg, WIDTH, y + MARGIN, colors, label)


FIGURES = {
    't01_document-edit': t01_edit,
    't07_extension-hooks': t02_hooks,
    't07_extension-disable': t02_disable,
    't02_read-blocks': t03_blocks,
    't03_render-walk': t04_walk,
    't04_inlines-spans': t05_spans,
    't05_write-styles': t06_styles,
    't06_report-stream': t07_stream,
    'read_encoding-bytes': read_encoding_bytes,
    'list_links-refs': list_links_refs,
    'edit_heading-diff': edit_heading_diff,
    'edit_table-diff': edit_table_diff,
    'read_table-arrays': read_table_arrays,
    'residual_table-stream': residual_stream,
    'ranks_reports': ranks_reports,
    'frontmatter_title-page': frontmatter_title,
}


def main() -> int:
    """Draw every figure, day and night; with names on the command line, only those."""
    tokens = json.loads(TOKENS.read_text(encoding='utf-8'))
    OUT.mkdir(parents=True, exist_ok=True)
    names = sys.argv[1:] or list(FIGURES)
    for name in names:
        for suffix, colors in (('', tokens['day']), ('-dark', tokens['night'])):
            (OUT / f'{name}{suffix}.svg').write_text(FIGURES[name](colors), encoding='utf-8')
    print(f'docs_figures: {len(names)} figures, {2 * len(names)} files in {OUT.relative_to(ROOT)}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
