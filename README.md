<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)"  srcset="docs/public/logo/baruch-mark-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/public/logo/baruch-mark.svg">
  <img src="docs/public/logo/baruch-mark.svg" alt="BARUCH, a leaning igeta holding 文 in a brushed ring" width="320">
</picture>

</div>

# BARUCH

**B**idirectional **A**ST **R**eader and **U**nparser for **C**ommonMark, **H**ookable: a Markdown parser and emitter
in pure Fortran.

[![CI](https://github.com/szaghi/BARUCH/actions/workflows/ci.yml/badge.svg)](https://github.com/szaghi/BARUCH/actions/workflows/ci.yml)
[![Matrix](https://github.com/szaghi/BARUCH/actions/workflows/matrix.yml/badge.svg)](https://github.com/szaghi/BARUCH/actions/workflows/matrix.yml)

BARUCH reads Markdown into a document tree and writes a tree back to Markdown:

- **Reader**: CommonMark 0.31.2, block structure first and inlines second, checked against the spec's examples; the
  tree is read through its accessors or as a walk of events (enter and leave a block or a span, text).
- **HTML**: the tree as cmark writes it, an HTML fragment to embed in a page (no wrapper, no style sheet, no script)
  or a standalone page.
- **Writer**: the tree back to CommonMark. The round trip is semantic: re-reading what BARUCH writes gives the same
  tree, though not necessarily the same bytes.
- **Streaming writer**: Markdown emitted block by block, for reports produced while a program runs, with no tree.
- **Hookable**: GitHub's extensions (tables, strikethrough, task lists, autolinks, alerts, footnotes: written, each
  conforming to its cmark-gfm tests alone and with the others) and VitePress syntax (custom containers, math, front
  matter, anchors, attributes, snippet imports and includes, `[[toc]]`, fence titles: written) as opt-in extensions,
  all through one public interface; the CommonMark core does not change when they are off.

Text is handled with [StringiFor](https://github.com/szaghi/StringiFor) and kinds come from
[PENF](https://github.com/szaghi/PENF), both fetched by `fobis fetch`.

Work in progress: the document tree, its input, the extension interface, the CommonMark block parser (the block
structure of CommonMark 0.31.2, source style recorded), the inline parser (escapes, character references, code
spans, autolinks, raw HTML, line breaks, emphasis, links, images, references), the HTML renderer and the event walk
are written, with the conformance harness that runs the 652 CommonMark 0.31.2 examples
(`bash scripts/spec.sh commonmark`: 652/652), and the tree writer, recorded or canonical style
(`bash scripts/spec.sh --roundtrip commonmark`: 652/652 read back to the same tree), fuzzed (mutations of the examples
and random trees, `bash scripts/fuzz.sh`), the streaming writer (`markdown_writer`: a report written block by block
while a program runs, flushed after each block), and the GFM extensions: tables, strikethrough, task lists, extended autolinks, GitHub alerts and footnotes
(`gfm_*_extension`: the GFM spec's examples 8/8, 2/2, 2/2, 11/11, alerts 27/27, cmark-gfm's footnote tests 5/5,
`bash scripts/spec.sh gfm-table gfm-strikethrough gfm-tasklist gfm-autolink gfm-alert gfm-footnote
gfm-footnote-regression`), and the VitePress extensions: custom containers, math, front matter, heading anchors,
attributes, snippet imports and includes, `[[toc]]`, fence titles (`vp_*_extension`, measured on fixtures whose HTML
is VitePress's own; together with the GFM ones they round-trip the owner's 1134 documentation pages,
`bash scripts/corpus.sh --exclude adam ~/fortran`). The plan is [#1](https://github.com/szaghi/BARUCH/issues/1).

## Quick start

A Markdown text read into a document and written back as HTML (an HTML fragment, ready to embed in a page):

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

Build the library and compile the program against it:

```bash
fobis fetch && fobis build --mode static-gnu
gfortran -Ilib/gnu/static/mod hello.f90 lib/gnu/static/libbaruch.a -o hello
```

The program and its output are generated by `scripts/docs_examples.sh` from `docs/examples/src/hello.f90`. The tests:

```bash
fobis fetch && fobis build --mode tests-gnu && bash scripts/run_tests.sh
```

Baruch, son of Neriah, was Jeremiah's scribe: he wrote the scroll at the prophet's dictation and read it aloud
(Jeremiah 36), the two directions of this library.

Documentation: https://szaghi.github.io/BARUCH. License: your choice of GPL-3.0-or-later, BSD-2-Clause,
BSD-3-Clause or MIT.
