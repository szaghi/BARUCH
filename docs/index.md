---
layout: home

hero:
  name: BARUCH
  text: Bidirectional AST Reader and Unparser for CommonMark, Hookable
  tagline: A Markdown parser and emitter in pure Fortran. It reads what you write into a tree and writes the tree back, as HTML or as Markdown, like the scribe it is named after; GitHub's and VitePress's syntax come as opt-in extensions.
  image:
    light: /logo/baruch-mark.svg
    dark: /logo/baruch-mark-dark.svg
    alt: BARUCH, a leaning igeta holding 文 in a brushed ring
  actions:
    - theme: brand
      text: Quick start
      link: /guide/quickstart
    - theme: alt
      text: Installation
      link: /guide/installation

# the pills under the headline (HomePills.vue): the first one in the brand colour
pills:
  - text: Guide
    link: /guide/
  - text: Tutorial
    link: /manual/tutorial/
  - text: Cookbook
    link: /manual/cookbook
  - text: Reference
    link: /reference/
  - text: API
    link: /api/
  - text: GitHub
    link: https://github.com/szaghi/BARUCH

features:
  - icon:
      light: /icons/light/commonmark-reader.svg
      dark: /icons/dark/commonmark-reader.svg
      width: 48
      height: 48
    title: CommonMark, checked
    details: CommonMark 0.31.2, the block structure first and the inlines second, as the specification describes it. All 652 examples of the specification pass, and cmark's pathological inputs are read in linear time. Every input is a document; parsing never fails.
    link: /reference/conformance
    linkText: Conformance
  - icon:
      light: /icons/light/document-tree.svg
      dark: /icons/dark/document-tree.svg
      width: 48
      height: 48
    title: A flat tree
    details: One document holds every node in flat arrays, a node is an integer handle, and the handles stay valid while you edit. No recursion and no polymorphism in the tree, so nesting is bounded by memory, not by the stack. Read it through its accessors or as a walk of events.
    link: /reference/document
    linkText: The document
  - icon:
      light: /icons/light/round-trip.svg
      dark: /icons/dark/round-trip.svg
      width: 48
      height: 48
    title: Read and write
    details: HTML as cmark writes it, a fragment to embed or a whole page; and the tree back to Markdown, in the style it was read in or in a canonical one. Re-reading what BARUCH writes gives the same tree, on all 652 examples.
    link: /reference/writer
    linkText: Writer
  - icon:
      light: /icons/light/hookable-extensions.svg
      dark: /icons/dark/hookable-extensions.svg
      width: 48
      height: 48
    title: Hookable
    details: Six GitHub Flavored Markdown extensions (tables, strikethrough, task lists, autolinks, alerts, footnotes) and eight for VitePress's syntax (containers, math, front matter, anchors, attributes, snippet imports, [[toc]], fence titles), all written through one public interface, which your own extensions use too.
    link: /reference/extensions
    linkText: Extensions
  - icon:
      light: /icons/light/streaming-writer.svg
      dark: /icons/dark/streaming-writer.svg
      width: 48
      height: 48
    title: Reports while the run runs
    details: The streaming writer emits Markdown block by block as a program produces it, headings, paragraphs, lists, quotes and tables, with no tree in memory, and flushes after each block, so the report of a run that dies is complete up to its last block.
    link: /reference/stream
    linkText: Streaming writer
  - icon:
      light: /icons/light/spec-examples.svg
      dark: /icons/dark/spec-examples.svg
      width: 48
      height: 48
    title: Pure Fortran, three compilers
    details: Fortran 2018 and nothing else, no C binding; gfortran 16.2, nvfortran 26.9 and ifx 2026.2, tested on every push, and in debug builds with every runtime check on. Errors come back as stat and errmsg, never as a stop; no module state. Built with FoBiS or fpm.
    link: /guide/installation
    linkText: Installation
---

<script setup>
import { withBase } from 'vitepress'
import { VPTeamMembers } from 'vitepress/theme-without-fonts'

const authors = [
  {
    avatar: 'https://github.com/szaghi.png',
    name: 'Stefano Zaghi',
    title: 'Chief Yak Shaver & Dictating Prophet',
    desc: 'Writes everything in Markdown, refused to link one more C library to read it from Fortran, and so dictated a CommonMark parser instead: the yak had 652 examples.',
    links: [{ icon: 'github', link: 'https://github.com/szaghi' }],
  },
  {
    avatar: withBase('/avatars/claude.svg'),
    name: 'Claude',
    org: 'Anthropic',
    orgLink: 'https://claude.ai',
    title: 'Tireless Rubber Duck & Scribe at Dictation',
    desc: "AI pair programmer; took the dictation, as Baruch did, read the 652 examples back until every one matched, then round-tripped 1134 of its colleague's pages without changing a word of them.",
  },
]
</script>

<div class="baruch-home">

## From Markdown to a tree, and back

<p class="baruch-lead">One program, run as these pages are built: a text with a table and a task list is parsed into the
document tree, then written as HTML and back as Markdown, in the canonical style. The extension kinds are the GFM
table's and task list's, registered in the options for this parse.</p>

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/taste.svg')" alt="A Markdown text read into the document tree, written as HTML and back as canonical Markdown">
  <img class="baruch-night" :src="withBase('/infographics/taste-dark.svg')" alt="A Markdown text read into the document tree, written as HTML and back as canonical Markdown">
</figure>

<p class="baruch-lead">The program is <code>docs/examples/src/taste.f90</code>: the figure is drawn from its output.</p>

::: details The program
<<< @/examples/snippets/taste.f90
:::

## What it reads

<p class="baruch-lead">The CommonMark core is always on; every other syntax is an extension, written through the same
public interface a client's own would use, registered in the options and enabled per parse.</p>

<div class="baruch-gallery">
<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/families.svg')" alt="The CommonMark core and the extension families: GFM, VitePress, the md4c underline, and a client's own">
  <img class="baruch-night" :src="withBase('/infographics/families-dark.svg')" alt="The CommonMark core and the extension families: GFM, VitePress, the md4c underline, and a client's own">
</figure>
<figure class="baruch-figure">
  <img class="baruch-day" :src="withBase('/infographics/conformance.svg')" alt="Conformance at a glance: 652/652 CommonMark, 652/652 round trips, 55/55 GFM, 189/189 VitePress, 1134/1134 pages, three compilers">
  <img class="baruch-night" :src="withBase('/infographics/conformance-dark.svg')" alt="Conformance at a glance: 652/652 CommonMark, 652/652 round trips, 55/55 GFM, 189/189 VitePress, 1134/1134 pages, three compilers">
  <figcaption>Every count is a script's output: <a href="./reference/conformance">Conformance</a> says which and how.</figcaption>
</figure>
</div>

## How fast

<p class="baruch-lead">Each stage, the parse, the HTML, the Markdown written back and the streaming writer, is timed
against cmark on the CommonMark specification, a 10 MB generated document and a corpus of real documentation pages
(<a href="./reference/performance">Performance</a>), and broken down to the functions it runs on the three compilers,
with what each bottleneck is worth when removed (<a href="./reference/performance-analysis">Performance
analysis</a>).</p>

## Quick start

<p class="baruch-lead">A Markdown text read into a document and written back as HTML, a fragment ready to embed in a
page.</p>

::: code-group

<<< @/examples/snippets/hello.f90{fortran} [hello.f90]

<<< @/examples/output/hello.ansi{ansi} [Output]

:::

```bash
fobis fetch && fobis build --mode static-gnu                          # lib/gnu/static/libbaruch.a
gfortran -Ilib/gnu/static/mod hello.f90 lib/gnu/static/libbaruch.a -o hello
```

<p class="baruch-lead">The <a href="./manual/tutorial/">tutorial</a> goes from a document built by hand to an
extension of your own; the <a href="./reference/">reference</a> has every type, procedure and kind.</p>

## Install

::: code-group

```bash [One-line installer]
# the latest release into ~/.local, with pkg-config files (--help: every option)
curl -fsSL https://github.com/szaghi/BARUCH/releases/latest/download/install.sh | bash
# the same installer on a clone, before a release or for the current main
bash scripts/install.sh --source .
```

```bash [FoBiS]
git clone https://github.com/szaghi/BARUCH && cd BARUCH
fobis fetch                                                 # PENF, StringiFor, FACE, BeFoR64 into src/third_party
fobis build --mode static-gnu                               # lib/gnu/static/libbaruch.a and its modules
fobis build --mode tests-gnu && bash scripts/run_tests.sh   # the test programs
```

```toml [fpm]
# fpm.toml of your project
[dependencies]
BARUCH = { git = "https://github.com/szaghi/BARUCH", branch = "main" }
```

:::

<p class="baruch-lead"><a href="./guide/installation">Installation</a> has the requirements, every option of the
installer, the build modes of the three compilers and how to check the result.</p>

## Authors

</div>

<VPTeamMembers size="medium" :members="authors" />

<div class="baruch-home">

<p class="baruch-lead">Contributions are welcome: see the <a href="./guide/contributing">Contributing</a> page.</p>

## License

<p class="baruch-lead">BARUCH is available under your choice of license.</p>

| License | SPDX | File |
|---|---|---|
| GNU General Public License v3 | `GPL-3.0-or-later` | [LICENSE.gpl3.md](https://github.com/szaghi/BARUCH/blob/main/LICENSE.gpl3.md) |
| BSD 2-Clause | `BSD-2-Clause` | [LICENSE.bsd-2.md](https://github.com/szaghi/BARUCH/blob/main/LICENSE.bsd-2.md) |
| BSD 3-Clause | `BSD-3-Clause` | [LICENSE.bsd-3.md](https://github.com/szaghi/BARUCH/blob/main/LICENSE.bsd-3.md) |
| MIT | `MIT` | [LICENSE.mit.md](https://github.com/szaghi/BARUCH/blob/main/LICENSE.mit.md) |

<p class="baruch-lead">© <a href="https://github.com/szaghi">Stefano Zaghi</a></p>

</div>
