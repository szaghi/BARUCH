#!/usr/bin/env python3
"""Generate the benchmark's synthetic CommonMark document (plan szaghi/BARUCH#1, step 7.1).

Usage: python3 -I scripts/bench/generate.py [--bytes N] [--seed S] OUTPUT

The document mixes every CommonMark construct in the proportions of hand-written documentation: ATX and setext
headings, paragraphs of words with emphasis, strong emphasis, code spans, inline links, reference links with their
definitions, images, autolinks, entities, backslash escapes and hard breaks, bullet and ordered lists (nested), block
quotes (nested), fenced and indented code, thematic breaks and HTML blocks. It stops at the first block boundary at
or past N bytes (default 10,000,000). The same seed gives the same bytes on every Python 3 (random.Random with an
integer seed, choice/randint/random only), so a baseline names its document by seed and size; bench.sh also records
its SHA-256.
"""

import argparse
import random
import sys

WORDS = (
    'the parser reads each line once and keeps offsets into a single buffer while the writer walks the tree '
    'emitting markdown in the recorded style a document holds nodes in flat arrays with their kinds parents and '
    'siblings so that a walk never recurses and deep nesting costs memory not stack fortran modules procedures '
    'derived types allocatable arrays deferred length strings solver mesh flux residual stencil boundary halo rank '
    'thread kernel benchmark throughput latency cache line vector register compiler flag release debug coverage'
).split()


class Generator:
    """A seeded source of Markdown blocks."""

    def __init__(self, seed):
        self.r = random.Random(seed)
        self.refs = 0
        self.defined = 0

    def word(self):
        return self.r.choice(WORDS)

    def words(self, lo, hi):
        return ' '.join(self.word() for _ in range(self.r.randint(lo, hi)))

    def inline(self):
        """One inline element, plain text most of the time."""
        x = self.r.random()
        if x < 0.55:
            return self.words(2, 8)
        if x < 0.63:
            return '*' + self.words(1, 3) + '*'
        if x < 0.70:
            return '**' + self.words(1, 3) + '**'
        if x < 0.77:
            return '`' + self.words(1, 3) + '`'
        if x < 0.83:
            return '[' + self.words(1, 3) + '](https://example.org/' + self.word() + ' "' + self.word() + '")'
        if x < 0.87:
            self.refs += 1
            return '[' + self.words(1, 2) + '][ref' + str(self.r.randint(1, self.refs)) + ']'
        if x < 0.89:
            return '![' + self.words(1, 2) + '](img/' + self.word() + '.png)'
        if x < 0.91:
            return '<https://example.org/' + self.word() + '>'
        if x < 0.94:
            return self.r.choice(('&amp;', '&copy;', '&#42;', '&lt;', '&nbsp;')) + ' ' + self.word()
        if x < 0.97:
            return self.r.choice(('\\*', '\\_', '\\[', '\\`', '\\#')) + self.word()
        return '_' + self.words(1, 2) + '_ and ***' + self.words(1, 2) + '***'

    def paragraph(self, width=80):
        """A paragraph of inlines, wrapped near the width, sometimes with a hard break."""
        lines, line = [], ''
        for _ in range(self.r.randint(3, 12)):
            piece = self.inline()
            if line and len(line) + len(piece) + 1 > width:
                lines.append(line + ('  ' if self.r.random() < 0.05 else ''))
                line = piece
            else:
                line = (line + ' ' + piece) if line else piece
        lines.append(line + '.')
        return '\n'.join(lines) + '\n'

    def heading(self):
        if self.r.random() < 0.8:
            return '#' * self.r.randint(1, 6) + ' ' + self.words(2, 6) + '\n'
        text = self.words(2, 6)
        return text + '\n' + self.r.choice('=-') * len(text) + '\n'

    def item_list(self, depth=0):
        ordered = self.r.random() < 0.4
        out = []
        for i in range(self.r.randint(2, 6)):
            marker = f'{i + 1}. ' if ordered else self.r.choice('-*+')[0] + ' '
            pad = ' ' * len(marker)
            text = self.paragraph(60).replace('\n', '\n' + pad).rstrip() + '\n'
            out.append(marker + text)
            if depth < 2 and self.r.random() < 0.2:
                out.append(''.join(pad + ln if ln else ln for ln in self.item_list(depth + 1).splitlines(True)))
        return ''.join(out)

    def quote(self, depth=0):
        body = self.paragraph(70)
        if depth < 2 and self.r.random() < 0.3:
            body += '\n' + self.quote(depth + 1)
        return ''.join('> ' + ln if ln.strip() else '>\n' for ln in body.splitlines(True))

    def fenced(self):
        fence = self.r.choice(('```', '~~~'))
        lang = self.r.choice(('fortran', 'bash', 'python', ''))
        body = '\n'.join('   ' * self.r.randint(0, 2) + self.words(1, 7) for _ in range(self.r.randint(2, 12)))
        return f'{fence}{lang}\n{body}\n{fence}\n'

    def indented(self):
        return ''.join('    ' + self.words(1, 6) + '\n' for _ in range(self.r.randint(2, 6)))

    def html(self):
        return '<div class="' + self.word() + '">\n' + self.words(3, 9) + '\n</div>\n'

    def definitions(self):
        out = ''.join(f'[ref{k}]: https://example.org/ref/{k} "{self.word()}"\n'
                      for k in range(self.defined + 1, self.refs + 1))
        self.defined = self.refs
        return out

    def block(self):
        x = self.r.random()
        if x < 0.45:
            return self.paragraph()
        if x < 0.57:
            return self.heading()
        if x < 0.72:
            return self.item_list()
        if x < 0.80:
            return self.quote()
        if x < 0.90:
            return self.fenced()
        if x < 0.94:
            return self.indented()
        if x < 0.97:
            return self.html()
        return self.r.choice(('---', '***', '___')) + '\n'


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('output')
    ap.add_argument('--bytes', type=int, default=10_000_000)
    ap.add_argument('--seed', type=int, default=20261128)
    a = ap.parse_args()
    g = Generator(a.seed)
    parts, size = [], 0
    while size < a.bytes:
        b = g.block() + '\n'
        parts.append(b)
        size += len(b)
        if g.refs - g.defined >= 200:  # the definitions of the labels used since the last ones
            d = g.definitions() + '\n'
            parts.append(d)
            size += len(d)
    if g.refs > g.defined:
        parts.append(g.definitions())
    text = ''.join(parts)
    with open(a.output, 'w', encoding='ascii', newline='\n') as f:
        f.write(text)
    print(f'{a.output}: {len(text)} bytes, seed {a.seed}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
