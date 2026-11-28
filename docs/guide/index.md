# About

<script setup>
import { withBase } from 'vitepress'
</script>

BARUCH (**B**idirectional **A**ST **R**eader and **U**nparser for **C**ommonMark, **H**ookable) reads Markdown into a
document tree and writes the tree back, as HTML or as Markdown. It is written in Fortran, all of it: no C library
underneath, no binding, nothing to install but a Fortran compiler and two Fortran libraries it fetches as sources.

## Why it exists

Scientific programs write Markdown more often than their authors notice: the report of a run, the notes a tool
leaves next to its output, the pages of a documentation site. Some also need to read it, to turn a page into HTML, to
pick the figures and tables out of a document, or to edit a page and write it back. A Fortran program that wanted to
do this had two choices: build the text by hand, one string at a time, and never read it back; or link a C parser
such as cmark or md4c through a binding, with a C toolchain in every build and a tree it cannot hold in its own types.

BARUCH is the third choice. It parses CommonMark as the specification describes it, checked against every example of
the specification; it keeps the result in a tree a Fortran program can read, walk and edit with integer handles; and
it writes that tree out again, as HTML or as Markdown that reads back to the same tree. The syntax of GitHub and of
VitePress, which real documentation uses, comes as extensions, written through the same public interface a program's
own extensions use. It was written for the author's programs (FIGURE, whose Markdown came from md4c; ADAM, whose
runs write their reports in Markdown; foresight, which reads Markdown into its pages), and works for any other.

## How it works

<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/pipeline.svg')" alt="Markdown loaded as sanitised UTF-8, parsed into the document tree, written as HTML, as Markdown, or walked as events; the streaming writer on its own lane">
  <img class="baruch-night" :src="withBase('/infographics/pipeline-dark.svg')" alt="Markdown loaded as sanitised UTF-8, parsed into the document tree, written as HTML, as Markdown, or walked as events; the streaming writer on its own lane">
</figure>

A program gives BARUCH a text or a file: `load` and `load_file` put it in a document as sanitised UTF-8 (any byte
sequence is accepted: a malformed one is repaired, never rejected, [Input](/reference/input)). `parse` reads it in the
two passes of the specification: the block structure first, line by line (paragraphs, headings, lists, quotes, code,
[Blocks](/reference/blocks)), then the inline content of each block (emphasis, links, code spans, raw HTML,
[Inlines](/reference/inlines)). The result is the document tree.

From the tree, three ways out. `render_html` writes HTML as cmark writes it, a fragment to embed in a page or a
standalone page ([HTML](/reference/html)). `write_markdown` writes Markdown back, in the style the source was written
in or in a canonical one ([Writer](/reference/writer)). `walk` hands the tree to the program as a sequence of events,
enter and leave a block or a span, and text, each with its bytes in the source ([Walk](/reference/walk)).

The streaming writer is the fourth piece, and needs no tree: a program calls it once per block (a heading, a
paragraph, a list, a quote, a table, a row of a table) and each block is written and flushed as the call returns, so
a report is readable while the run is still going and complete up to its last block if the run dies
([Streaming writer](/reference/stream)).

### The document tree

<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/tree-model.svg')" alt="The heading and the paragraph of a document drawn as a tree, and the same nodes as rows of the flat arrays: kind, parent, first child, next sibling, literal">
  <img class="baruch-night" :src="withBase('/infographics/tree-model-dark.svg')" alt="The heading and the paragraph of a document drawn as a tree, and the same nodes as rows of the flat arrays: kind, parent, first child, next sibling, literal">
  <figcaption>The first nodes of the document on the <a :href="withBase('/')">home page</a>, as its program prints them.</figcaption>
</figure>

One `markdown_document` holds every node in flat arrays, and a node is an integer: the index of its row. The tree is
in the links of each row (parent, first and last child, previous and next sibling), the source in each node's span
(its first and last byte), and the processed text in one string pool. There is no node object, no pointer, no
polymorphism and no recursion: the parser and the walk are iterative, so the depth of nesting is bounded by memory,
not by the stack. Handles stay valid while a program edits the document: a node removed is a tombstone until an
explicit compaction, which returns the map from old handles to new ones ([The document](/reference/document)).

### The round trip

Re-reading what BARUCH writes gives the same tree: `parse(write(parse(x))) == parse(x)`, on every example of the
specification. The round trip is semantic, not byte for byte; to come close to the bytes, the reader records how each
construct was written, and the writer reuses it:

| Construct | Style recorded |
|---|---|
| Emphasis, strong emphasis | `*` or `_` |
| Bullet list | `-`, `+` or `*` |
| Ordered list | `.` or `)` |
| Heading | ATX or setext; the closing `#`s of an ATX heading |
| Fenced code | the fence character and length |
| Thematic break | `-`, `*` or `_` |
| Link | inline, full, collapsed or shortcut reference, and its label |

Where nothing is recorded (a tree built by hand) the writer is canonical, and the `canonical` option ignores what was
recorded. Link reference definitions stay in the tree, where they were. The writer escapes exactly what the reader
would otherwise take for syntax, no more: the reader defines what needs escaping. [Tree equality](/reference/equality)
compares two trees ignoring the spans and the styles.

### Extensions

<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/hooks.svg')" alt="The hooks of markdown_extension by stage: identity and kinds, blocks, content rules, inlines, post-processing, output">
  <img class="baruch-night" :src="withBase('/infographics/hooks-dark.svg')" alt="The hooks of markdown_extension by stage: identity and kinds, blocks, content rules, inlines, post-processing, output">
</figure>

An extension is a type that extends `markdown_extension`, an abstract type with one hook for each place the syntax
can change: opening and continuing a block, what a block may hold, the characters that open an inline construct, the
runs that take part in the emphasis algorithm, an edit of the whole document after the parse, and the output as HTML,
as Markdown and as walk events. Every hook but two has a default that answers "not mine", so an extension overrides
only the hooks its syntax needs; the two without a default are its name and how its nodes are written back as
Markdown, because everything BARUCH reads it can also write ([Extensions](/reference/extensions)).

<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/families.svg')" alt="The CommonMark core and the extension families written through the one extension interface">
  <img class="baruch-night" :src="withBase('/infographics/families-dark.svg')" alt="The CommonMark core and the extension families written through the one extension interface">
</figure>

BARUCH's own extensions go through the same interface as a program's:

| Family | Extensions |
|---|---|
| [GitHub Flavored Markdown](/reference/gfm) | tables, strikethrough, task lists, extended autolinks, alerts, footnotes |
| [VitePress](/reference/vitepress) | custom containers, math, front matter, heading anchors, `{.class}` attributes, `<<<` snippet imports and `<!--@include:-->` (kept as nodes, never resolved), `[[toc]]`, fence titles |
| [md4c dialect](/reference/extensions#the-md4c-underline) | underline (not CommonMark: off unless registered) |

A program registers the extensions it wants in a `markdown_options` object and passes the options to `parse`, to the
writers and to the walk. With none registered, BARUCH is a CommonMark processor, and the core does not change when the
extensions are off. The options hold no state of a parse, and BARUCH has no module state at all: one options object
can serve parses running at the same time, in threads or MPI ranks ([Conventions](/guide/conventions)).

### Every input is a document

There is no Markdown syntax error, so parsing never fails: a malformed input is read as CommonMark reads it, and a
malformed byte sequence is repaired. The procedures that can fail (a file that cannot be opened, a node of the wrong
kind passed to an accessor) return a status and a message in optional `stat` and `errmsg` arguments; BARUCH never
stops a program ([Conventions](/guide/conventions#errors-are-returned-never-stopped-on)).

### Conformance

<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/conformance.svg')" alt="Conformance at a glance: 652/652 CommonMark, 652/652 round trips, 55/55 GFM, 189/189 VitePress, 1134/1134 pages, three compilers">
  <img class="baruch-night" :src="withBase('/infographics/conformance-dark.svg')" alt="Conformance at a glance: 652/652 CommonMark, 652/652 round trips, 55/55 GFM, 189/189 VitePress, 1134/1134 pages, three compilers">
</figure>

Each number is measured by a script anyone can run: the 652 examples of CommonMark 0.31.2 rendered and compared with
the HTML of the specification, the same examples written back and read again, the examples of the GFM specification
and cmark-gfm's tests for each GitHub extension, fixtures whose expected HTML is VitePress's own for each VitePress
extension, and 1134 pages of real documentation written back with every extension on. cmark's pathological inputs,
the ones that make a naive parser quadratic, are read in linear time. Every suite runs with gfortran, nvfortran and
ifx ([Conformance](/reference/conformance)).

### Pure Fortran

Fortran 2018, compiled by gfortran 16.2, nvfortran 26.9 and ifx 2026.2. Text, UTF-8, the Unicode classes and the
encodings come from [StringiFor](https://github.com/szaghi/StringiFor) (with FACE and BeFoR64, which StringiFor uses),
the kinds from [PENF](https://github.com/szaghi/PENF); both are fetched as sources and compiled with BARUCH, and the
static library holds them, so a program links one archive. The HTML5 entity table, percent-encoding and HTML escaping
are BARUCH's own. cmark and md4c are references to compare against, never dependencies.

## The name

Baruch, son of Neriah, was the scribe of the prophet Jeremiah. In the thirty-sixth chapter of the book of Jeremiah he
writes the words of the prophet on a scroll as Jeremiah dictates them, and then reads the scroll aloud in the temple:
he writes, and he reads back what was written. A library that reads Markdown and writes it back is in the same trade;
the acronym says it in a programmer's words, a reader and an unparser, bidirectional.

The mark is a leaning igeta, the Japanese crest of the timber frame round a well and the Japanese name of the `#`
sign: it leans like a typed `#`, the heading mark of Markdown, and holds 文 (text, writing) in its centre, inside a
brushed ring.

## How to read this documentation

| If you want to | Read |
|---|---|
| install it and run a first program | [Installation](./installation), then the [Quick start](./quickstart) |
| learn to use it, from a tree built by hand to a report written while a program runs | the [Tutorial](/manual/tutorial/), in order |
| solve one task (read a table, list the links, edit a heading, compare two documents) | the [Cookbook](/manual/cookbook) |
| know the rules every page assumes (input, errors, threads and ranks, handles, names) | [Conventions](./conventions) |
| look up a type, a procedure, a kind, an extension | the [Reference](/reference/), and the generated [API](/api/) |
| know how far to trust it | [Conformance](/reference/conformance): every count a script's output |

The pages follow one another in that order: the *Next* link at the foot of each page reads the documentation
straight through.
