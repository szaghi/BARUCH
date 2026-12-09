<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)"  srcset="docs/public/logo-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/public/logo.svg">
  <img src="docs/public/logo.svg" alt="BARUCH, a leaning igeta holding 文 in a brushed ring" width="320">
</picture>

#### *A Markdown parser and emitter in pure Fortran: Markdown in, a tree, HTML or Markdown out*

### **B**idirectional **A**ST **R**eader and **U**nparser for **C**ommonMark, **H**ookable

> BARUCH reads CommonMark into a document tree and writes the tree back, as HTML or as Markdown, like the scribe it is
> named after; GitHub's and VitePress's syntax come as opt-in extensions, written through the same public interface a
> client's own would use. No C library, no binding: Fortran 2018 and three compilers.

[![Version](https://img.shields.io/github/v/release/szaghi/BARUCH?label=version)](https://github.com/szaghi/BARUCH/releases)
[![CI](https://github.com/szaghi/BARUCH/actions/workflows/ci.yml/badge.svg)](https://github.com/szaghi/BARUCH/actions/workflows/ci.yml)
[![Matrix](https://github.com/szaghi/BARUCH/actions/workflows/matrix.yml/badge.svg)](https://github.com/szaghi/BARUCH/actions/workflows/matrix.yml)
[![Fortran](https://img.shields.io/badge/Fortran-modern-734f96?logo=fortran&logoColor=white)](https://fortran-lang.org/)
[![License: GPL v3](https://img.shields.io/badge/license-GPL%20v3-blue)](LICENSE.gpl3.md)
[![License: BSD-2](https://img.shields.io/badge/license-BSD--2--Clause-blue)](LICENSE.bsd-2.md)
[![License: BSD-3](https://img.shields.io/badge/license-BSD--3--Clause-blue)](LICENSE.bsd-3.md)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE.mit.md)

<div>
<table>
<tr>
<td><b>📖 CommonMark, checked</b><br><sub>CommonMark 0.31.2, the block structure first and the inlines second, as the specification describes it: all 652 examples of the specification pass, cmark's pathological inputs are read in linear time, and every input is a document (parsing never fails). <a href="https://szaghi.github.io/BARUCH/reference/conformance">Conformance</a> · <a href="https://szaghi.github.io/BARUCH/reference/blocks">Blocks</a> · <a href="https://szaghi.github.io/BARUCH/reference/inlines">Inlines</a></sub></td>
<td><b>🌳 A flat tree</b><br><sub>One document holds every node in flat arrays, a node is an integer handle, and the handles stay valid while you edit: no recursion and no polymorphism in the tree, so nesting is bounded by memory, not by the stack. Read it through its accessors or as a walk of enter, leave and text events. <a href="https://szaghi.github.io/BARUCH/reference/document">The document</a> · <a href="https://szaghi.github.io/BARUCH/reference/walk">Walk</a></sub></td>
</tr>
<tr>
<td><b>🔁 Read and write</b><br><sub>HTML as cmark writes it, a fragment to embed or a whole page; and the tree back to Markdown, in the style it was read in or in a canonical one. The round trip is semantic: re-reading what BARUCH writes gives the same tree, on all 652 examples. <a href="https://szaghi.github.io/BARUCH/reference/html">HTML</a> · <a href="https://szaghi.github.io/BARUCH/reference/writer">Writer</a></sub></td>
<td><b>🪝 Hookable</b><br><sub>Six GitHub Flavored Markdown extensions (tables, strikethrough, task lists, autolinks, alerts, footnotes) and eight for VitePress's syntax (custom containers, math, front matter, heading anchors, attributes, snippet imports and includes, <code>[[toc]]</code>, fence titles), each written through one public interface, which your own extensions use too; with none registered, BARUCH is a CommonMark processor. <a href="https://szaghi.github.io/BARUCH/reference/extensions">Extensions</a> · <a href="https://szaghi.github.io/BARUCH/reference/gfm">GFM</a> · <a href="https://szaghi.github.io/BARUCH/reference/vitepress">VitePress</a></sub></td>
</tr>
<tr>
<td><b>📝 Reports while the run runs</b><br><sub>The streaming writer emits Markdown block by block as a program produces it, with no tree in memory, and flushes after each block: the report of a run that dies is a document of the blocks written so far. <a href="https://szaghi.github.io/BARUCH/reference/stream">Streaming writer</a> · <a href="https://szaghi.github.io/BARUCH/manual/tutorial/06-report">A run report</a></sub></td>
<td><b>🧰 Pure Fortran, three compilers</b><br><sub>Fortran 2018 and nothing else; gfortran 16.2, nvfortran 26.9 and ifx 2026.2, tested on every push, and in debug builds with every runtime check on. Errors come back as <code>stat</code> and <code>errmsg</code>, never as a stop; no module state. 1134 Markdown pages of real documentation round-trip with every extension on. Built with FoBiS or fpm. Its speed against cmark, and where every instruction of each stage goes on the three compilers, is measured. <a href="https://szaghi.github.io/BARUCH/guide/installation">Installation</a> · <a href="https://szaghi.github.io/BARUCH/reference/performance">Performance</a> · <a href="https://szaghi.github.io/BARUCH/reference/performance-analysis">Performance analysis</a></sub></td>
</tr>
</table>
</div>

<table>
<tr>
<td width="33%"><a href="https://szaghi.github.io/BARUCH/#from-markdown-to-a-tree-and-back"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/public/infographics/taste-dark.svg"><img src="docs/public/infographics/taste.svg" alt="A Markdown text read into the document tree, written as HTML and back as canonical Markdown"></picture></a><br><sub><b>From Markdown to a tree, and back</b>: one run, read, written as HTML and as Markdown</sub></td>
<td width="33%"><a href="https://szaghi.github.io/BARUCH/reference/extensions"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/public/infographics/families-dark.svg"><img src="docs/public/infographics/families.svg" alt="The CommonMark core and the extension families written through one interface"></picture></a><br><sub><b>What it reads</b>: one core, one interface, the extension families</sub></td>
<td width="33%"><a href="https://szaghi.github.io/BARUCH/reference/conformance"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/public/infographics/conformance-dark.svg"><img src="docs/public/infographics/conformance.svg" alt="Conformance at a glance: the CommonMark examples, the round trips, GFM, VitePress, the pages, three compilers"></picture></a><br><sub><b>Conformance at a glance</b>: every count a script's output</sub></td>
</tr>
</table>

<sub>The figures are drawn by <code>scripts/docs_infographics.py</code>; the first one from the output of <code>docs/examples/src/taste.f90</code>, the counts from the conformance scripts.</sub>

**[Full documentation](https://szaghi.github.io/BARUCH/)**: [guide](https://szaghi.github.io/BARUCH/guide/) · [installation](https://szaghi.github.io/BARUCH/guide/installation) · [tutorial](https://szaghi.github.io/BARUCH/manual/tutorial/) · [cookbook](https://szaghi.github.io/BARUCH/manual/cookbook) · [reference](https://szaghi.github.io/BARUCH/reference/) · [API](https://szaghi.github.io/BARUCH/api/)

</div>

---

## Quick start

```bash
git clone https://github.com/szaghi/BARUCH && cd BARUCH
fobis fetch                                                 # PENF, StringiFor, FACE, BeFoR64 into src/third_party
fobis build --mode static-gnu                               # lib/gnu/static/libbaruch.a and its modules
fobis build --mode tests-gnu && bash scripts/run_tests.sh   # the test programs
```

or the one-line installer, the latest release into `~/.local`, usable through pkg-config (`bash scripts/install.sh
--source .` runs the same installer on a clone):

```bash
curl -fsSL https://github.com/szaghi/BARUCH/releases/latest/download/install.sh | bash
```

as a FoBiS dependency, in the `fobos` of your project (then `fobis fetch && fobis build`):

```ini
[dependencies]
deps_dir   = src/third_party
PENF       = https://github.com/szaghi/PENF :: branch=master   # BARUCH's dependencies: fobis fetch is not transitive
BeFoR64    = https://github.com/szaghi/BeFoR64 :: branch=master
FACE       = https://github.com/szaghi/FACE :: branch=master
StringiFor = https://github.com/szaghi/StringiFor :: branch=master
BARUCH     = https://github.com/szaghi/BARUCH :: branch=main
```

or as an fpm dependency, in your `fpm.toml`:

```toml
[dependencies]
BARUCH = { git = "https://github.com/szaghi/BARUCH", branch = "main" }
```

A Markdown text read into a document and written back as HTML (a fragment, ready to embed in a page):

<!-- generated: docs/examples/snippets/hello.f90 fortran -->
```fortran
program hello
!< Quick start: a Markdown text read into a document and written back as HTML.
use baruch
implicit none
type(markdown_document)   :: doc     ! the document: its source and its tree
type(markdown_options)    :: options ! what a parse does: here CommonMark alone
character(:), allocatable :: html    ! the HTML

call doc%load('# Hello, BARUCH'//new_line('a')//new_line('a')// &
              'A Markdown reader in pure Fortran:'//new_line('a')//new_line('a')// &
              '- blocks parsed'//new_line('a')//'- HTML written'//new_line('a'))
call options%parse(doc)
call options%render_html(doc, html)
write(*, '(A)', advance='no') html
endprogram hello
```
<!-- /generated -->

<!-- generated: docs/examples/output/hello.ansi text -->
```text
$ hello
<h1>Hello, BARUCH</h1>
<p>A Markdown reader in pure Fortran:</p>
<ul>
<li>blocks parsed</li>
<li>HTML written</li>
</ul>
```
<!-- /generated -->

compiled against the library as any client program is, the module files on the include path and the archive (BARUCH
and its dependencies) on the link line:

```bash
gfortran -Ilib/gnu/static/mod hello.f90 lib/gnu/static/libbaruch.a -o hello
```

The program and its output are copied here by `scripts/docs_examples.sh`, which builds and runs every example of the
documentation. The [tutorial](https://szaghi.github.io/BARUCH/manual/tutorial/) goes from a document built by hand to
an extension of your own; the [cookbook](https://szaghi.github.io/BARUCH/manual/cookbook) has short recipes, one task
each; the [reference](https://szaghi.github.io/BARUCH/reference/) has every type, procedure and kind.

## Authors

**[Stefano Zaghi](https://github.com/szaghi)** · stefano.zaghi@gmail.com
> *Chief Yak Shaver & Serial Library Resurrector* — writes everything in Markdown, refused to link one more C library
> to read it from Fortran, and so dictated a CommonMark parser instead: the yak had 652 examples

**[Claude](https://claude.ai)** (Anthropic)
> *Omniscient Code Oracle & Tireless Rubber Duck* — AI pair programmer; took the dictation, as Baruch did, read the 652
> examples back until every one matched, then round-tripped 1134 of its colleague's pages without changing a word of
> them

Contributions are welcome: see the [Contributing](https://szaghi.github.io/BARUCH/guide/contributing) page.

## License

BARUCH is available under your choice of license.

| License | SPDX | File |
|---|---|---|
| GNU General Public License v3 | `GPL-3.0-or-later` | [LICENSE.gpl3.md](LICENSE.gpl3.md) |
| BSD 2-Clause | `BSD-2-Clause` | [LICENSE.bsd-2.md](LICENSE.bsd-2.md) |
| BSD 3-Clause | `BSD-3-Clause` | [LICENSE.bsd-3.md](LICENSE.bsd-3.md) |
| MIT | `MIT` | [LICENSE.mit.md](LICENSE.mit.md) |

The CommonMark specification's examples, used by the tests, keep their own licences (the text CC-BY-SA 4.0, the test
software BSD-2-Clause): `src/tests/spec/commonmark-0.31.2/LICENSE`.

© [Stefano Zaghi](https://github.com/szaghi)
