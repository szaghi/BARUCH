# VitePress

The VitePress syntax measured in the owner's documentation: types a client registers in its
[options](/reference/extensions#the-options), each written through the public [extension interface](/reference/extensions)
alone. The core stays CommonMark; a parse uses the extensions registered and enabled in the options it is given.

```fortran
use baruch
type(markdown_options) :: options

call options%register(vp_container_extension())   ! name "container"
call options%parse(doc)
```

::: info Status (plan phase 6)
Written: custom containers (step 6.1), math (6.2), front matter (6.3), heading anchors (6.4), attributes (6.5),
snippet imports and includes (6.6), `[[toc]]` (6.7), fence titles (6.8). Each extension is measured on fixtures whose
HTML is VitePress's own ([Conformance](/reference/conformance#vitepress)); together, with the GFM ones, they
round-trip every page of the owner's documentation, 1134 pages (plan gate G6,
[the docs corpus](/reference/conformance#the-docs-corpus-plan-gate-g6)).
:::

| Type | Name | Kinds | Plan step |
|---|---|---|---|
| `vp_container_extension` | `container` | `NODE_VP_CONTAINER` (1200), `NODE_VP_CONTAINER_TITLE` (1201) | 6.1 |
| `vp_math_extension` | `math` | `NODE_VP_MATH_INLINE` (1210), `NODE_VP_MATH_DISPLAY` (1211) | 6.2 |
| `vp_frontmatter_extension` | `frontmatter` | `NODE_VP_FRONTMATTER` (1220) | 6.3 |
| `vp_anchor_extension` | `anchor` | `NODE_VP_ANCHOR` (1230) | 6.4 |
| `vp_attrs_extension` | `attrs` | `NODE_VP_ATTRS` (1240) | 6.5 |
| `vp_import_extension` | `import` | `NODE_VP_SNIPPET` (1250), `NODE_VP_INCLUDE` (1251) | 6.6 |
| `vp_toc_extension` | `toc` | `NODE_VP_TOC` (1260) | 6.7 |
| `vp_fence_title_extension` | `fence_title` | none: attributes of core `NODE_CODE_BLOCK` nodes | 6.8 |

The VitePress extensions number their kinds from 1200 to 1299; a client's own extensions can take any other number from
`NODE_EXTENSION_FIRST` (1000) up ([Kinds](/reference/extensions#kinds)). Their HTML is VitePress's where BARUCH can
reproduce it (the reference, its version and what is not reproduced: [Conformance](/reference/conformance#vitepress)).

## Containers

VitePress's custom containers (guide "Markdown Extensions"; markdown-it-container 4 in VitePress 1.6.4):

```markdown
::: tip Run the tests
`fobis build --mode tests-gnu`, then `bash scripts/run_tests.sh`.
:::

:::: details Nested
::: warning
Containers nest with longer markers outside.
:::
::::
```

- An **opening line** is three or more `:` (at most three spaces before them), then a name and, for the boxes, an
  optional title. The name is the first word of what follows the colons, with or without a space between (`:::tip`):
  `tip`, `info`, `warning`, `danger`, `details` (the boxes), `v-pre`, `raw`, `code-group`. Another name leaves the line
  to the core (a paragraph's text). It interrupts a paragraph; indented by four columns or more it is the core's
  indented code.
- A **closing line** is at least as many `:` as the opening line's, then nothing but spaces. It is searched on every
  line of the container, before the blocks inside are asked: a `:::` inside a fenced code block of the container
  closes the container, as markdown-it-container's line scan does. Containers nest with **longer markers outside**
  (`::::` around `:::`): a `:::` line closes every open container of three colons.
- Everything between is the **content**, read as blocks. A container never closed ends with its parent: the document,
  a list item, a block quote.

### The tree

| Node | Kind | | Fields |
|---|---|---|---|
| container | `NODE_VP_CONTAINER` (1200), block | holds the content's blocks | `SLOT_VP_CONTAINER_TYPE` (integer slot 1): `VP_CONTAINER_TIP` (1), `_INFO` (2), `_WARNING` (3), `_DANGER` (4), `_DETAILS` (5), `_V_PRE` (6), `_RAW` (7), `_CODE_GROUP` (8); for `v-pre`, `raw` and `code-group`, the text after the name (unused by VitePress) as `STRING_LITERAL` |
| container title | `NODE_VP_CONTAINER_TITLE` (1201), block of inline content | a box's title, when the source gives one: the container's first child | its inline nodes: emphasis, code spans, links (VitePress renders the title as Markdown) |

The walk reports both as blocks.

### HTML

VitePress's:

| Container | HTML |
|---|---|
| `tip`, `info`, `warning`, `danger` | `<div class="tip custom-block"><p class="custom-block-title">TIP</p>` (the title, else `TIP`, `INFO`, `WARNING`, `DANGER`), the content, `</div>` |
| `details` | `<details class="details custom-block"><summary>Details</summary>` (the title, else `Details`), the content, `</details>` |
| `v-pre` | `<div v-pre>`, the content, `</div>` |
| `raw` | `<div class="vp-raw">`, the content, `</div>` |
| `code-group` | `<div class="vp-code-group vp-adaptive-theme"><div class="tabs">` one radio input and label per tab `</div><div class="blocks">`, the content, `</div></div>` |

A code group's tabs are its fenced code blocks (the title is the info string's `[...]`, else its language, else `txt`)
and its HTML blocks with a `data-title="..."`. VitePress draws the tabs' ids at random; BARUCH numbers them in document
order (`group-1`, `tab-1`, `tab-2`, ...), so the HTML of a document is always the same.

### Written back

The opening line (`:::`, the name, the title written as inline Markdown or the literal), the content, the closing line.
The colons are the source's (three for a container built by hand), and more than those of any container inside: a
container written inside another always reads back inside it.

## Math

VitePress's math (`markdown.math: true`: markdown-it-mathjax3 4.3.2), the content kept raw: no Markdown inside, no TeX
parsed.

```markdown
When $a \ne 0$, there are two solutions to $(ax^2 + bx + c = 0)$ and they are
$$ x = {-b \pm \sqrt{b^2-4ac} \over 2a} $$
```

- **Inline**, `$...$`: at a `$` that can open (no space or tab after it), the content runs to the next `$` that no odd
  number of backslashes escapes; code spans, links and emphasis do not stop it (`$a*b$*c*` is math, then emphasis).
  That `$` must close: no space or tab before it, no digit after it. A `$` that cannot open, that finds no `$` after
  it, or whose `$` cannot close is text, and the search goes on after it; an empty `$$` is text. So `$5 and $6` stays
  text, as in the reference.
- **Display**, `$$...$$`: a line starting with `$$` (at most three spaces before it) opens a display block, which
  interrupts a paragraph. When the rest of that line, trimmed, ends with `$$`, the block is that line (`$$x$$`);
  otherwise it takes the lines up to one that, trimmed, ends with `$$`, or to the end of its container. The content:
  what follows the opening `$$` when not blank, the lines between (the opening line's indentation removed), what
  precedes the closing `$$` when not blank; a one-line block's content ends with a line feed, as markdown-it-mathjax3
  builds it.

| Node | Kind | Literal |
|---|---|---|
| inline math | `NODE_VP_MATH_INLINE` (1210), inline leaf | the content between the dollars |
| display math | `NODE_VP_MATH_DISPLAY` (1211), block leaf | the content |

The walk reports a span and a block. **HTML** is BARUCH's, since the reference typesets with MathJax into SVG: the
content, escaped, between MathJax's delimiters, `<span class="math inline">\(...\)</span>` and
`<div class="math display">\[...\]</div>`, which MathJax or KaTeX on the page typeset. **Written back**: `$` around the
inline content; a display block in the source's form (one line, its content starting on the opening line, or between
lines of `$$`). A `$` in text is escaped (`\$`): it is the extension's trigger, and the writer escapes every
extension's trigger in text, so text never reads back as math.

## Front matter

VitePress's front matter (guide "Frontmatter": @mdit-vue's plugin, which reads it with gray-matter), kept raw and
handed to the caller: BARUCH parses no YAML.

```markdown
---
title: Docs with VitePress
editLink: true
---
```

- A document whose **first line** starts with `---` (not `----`) opens it; the rest of that line is its language
  (`---yaml`, usually nothing). Anywhere else, `---` is CommonMark's (a thematic break, a setext underline).
- It takes the lines up to the first that starts with `---`, or every line when none does (gray-matter reads such a
  document as front matter only).

| Node | Kind | Fields |
|---|---|---|
| front matter | `NODE_VP_FRONTMATTER` (1220), block leaf, the document's first child | `STRING_LITERAL`: the lines between the delimiters, each ended by a line feed; `STRING_VP_FRONTMATTER_LANGUAGE` (string slot 2): what follows the opening `---`; `STRING_VP_FRONTMATTER_CLOSING` (string slot 3): what follows the closing `---` on its line |

No **HTML**: VitePress renders the page without it. The walk reports a block. **Written back** byte for byte. With the
extension enabled, what would open a front matter on the first line of a document written back is written otherwise:
a first thematic break after a blank line, a first paragraph's text starting with `---` escaped. The one difference
from gray-matter: text after the closing `---` on its line (`---text`) starts the page's Markdown for gray-matter;
BARUCH keeps it in the block (string slot 3).

Reading a key: [Cookbook](/manual/cookbook#read-the-title-from-the-front-matter).

## Heading anchors

VitePress's custom anchors (guide "Markdown Extensions", Header Anchors; markdown-it-attrs 4.3 in VitePress 1.6.4):

```markdown
# Using Custom Anchors {#my-anchor}

[Link to heading](#my-anchor)
```

- A heading, ATX or setext, whose text **ends** with `{#id}` gets that id: `#` and the id inside braces, spaces
  allowed around them (`{ #id }`), with or without a space before the braces (`Title{#id}`). Written so in the source:
  `\{#id}` is text. Braces anywhere else in the heading (`{#a} more`), or empty (`{#}`), are text; braces holding
  more than an id are [attributes](#attributes). Of `{#a}{#b}`, the last braces count.
- BARUCH computes no automatic ids (VitePress slugifies every heading): a heading without braces has no id.

| Node | Kind | Fields |
|---|---|---|
| anchor | `NODE_VP_ANCHOR` (1230), inline leaf, the heading's last child | `STRING_LITERAL`: the id; integer slot 1: the spaces before the braces in the source; string slot 2: the braces as written |

The heading gets the named attribute `id` (`doc%attribute(heading, 'id')`); the text before the braces loses its
trailing spaces. **HTML**: the heading's opening tag with its attributes, `<h2 id="my-anchor">`; the anchor node
writes nothing. The walk reports a span. **Written back** as the source wrote it; a heading's last text that would read
as an anchor (the source escaped its brace) is written with the brace escaped.

One difference from markdown-it-attrs: a heading that is the first block of a list item (`- # Title {#id}`) gives its
id to the list item there; BARUCH gives it to the heading, as VitePress's guide describes custom anchors.

## Attributes

markdown-it-attrs 4.3, always on in VitePress 1.6.4, as the owner's pages use it:

```markdown
![The cross product](/figures/cross.svg){.figure}

A lead paragraph {.lead}

*word*{.x} and [a link](#u){target=_blank}
```

- **Braces** hold `.class`, `#id`, `key=value` or `key="a value"`, separated by spaces (markdown-it-attrs's reader:
  a key's disallowed bytes skipped, `..name` a `css-module`). They need a byte inside, two for `.x` and `#x`, and no
  brace inside (`{}`, `{.}`, `{#}` are text), and must be written so in the source: `\{.x}` is text.
- Braces **directly after** an emphasis, a strong emphasis, a code span, a link or an image give it their
  attributes; several braces in a row all apply.
- Braces **ending** a paragraph or a heading (with or without a space before them; of several, the last) give them to
  it, or to the list item whose first block it is (as markdown-it-attrs does: `- item {.li}` is
  `<li class="li">`). Braces elsewhere are text (`text {.a} more`).

| Node | Kind | Fields |
|---|---|---|
| attributes | `NODE_VP_ATTRS` (1240), inline leaf: after the element, or the block's last child | `STRING_LITERAL`: the braces as written; integer slot 1: the spaces before them in the source |

The element, block or item gets the **named attributes** (`doc%attribute(node, 'class')`; `class` values joined by
spaces, another name set again replaced). **HTML**: that node's opening tag with its named attributes (an image's
`<img>` written whole, its alt text plain); the attributes node writes nothing. The walk reports a span. **Written
back** as the source wrote it; a text that would read as attributes (its source escaped the brace) is written with the
brace escaped. With the [heading anchors](#heading-anchors) registered first, a heading's lone `{#id}` is theirs and
these take the other braces; alone, these take `{#id}` too.

Not covered (the owner's pages do not use them): attributes in table cells, after a fence's info string, on a line of
their own after a block, and markdown-it-attrs's other quirks. An image's alt text with a code span keeps the code
(cmark's plain text; markdown-it drops it).

## Snippet imports and includes

VitePress's two ways of pulling a file into a page (guide "Markdown Extensions": Import Code Snippets, Markdown File
Inclusion), **recorded as nodes and never resolved**: BARUCH reads no file, and writes both back byte for byte.

```markdown
<<< @/snippets/snippet-with-region.js#snippet{1,3-5 js} [Snippet]

<!--@include: ./parts/basics.md#basic-usage-->
```

- A **snippet import** is a line starting with `<<<` (at most three spaces before it). It does not interrupt a
  paragraph (a `<<<` line right after a paragraph's line is its text). Its options, as VitePress 1.6.4's snippet rule
  reads them: the path (`@/` the source root), a region `#name`, braces with the lines to highlight and the language
  (`{2,4-6 ts}`, `{fortran}`), a title `[...]`.
- A **file inclusion** is a line holding `<!--@include: path-->` alone (spaces inside the comment and around it
  allowed): the path, a region `#name`, a range `{start,end}` of lines (either end may be empty). As the HTML comment it
  is, it interrupts a paragraph. Inside a paragraph's text it stays the core's raw HTML.

| Node | Kind | Fields |
|---|---|---|
| snippet | `NODE_VP_SNIPPET` (1250), block leaf | `STRING_LITERAL`: its line; named attributes `path`, `region`, `lines`, `lang`, `attrs`, `title`, those written |
| include | `NODE_VP_INCLUDE` (1251), block leaf | `STRING_LITERAL`: its line; named attributes `path`, `region`, `lines`, those written |

**HTML**: a snippet is `<div class="vp-snippet">` with its options as `data-path`, `data-region`, `data-lines`,
`data-lang`, `data-title` (VitePress writes the file's content, highlighted); an include is its comment, as markdown-it
writes it (VitePress replaces it with the file's content before reading the Markdown). The walk reports blocks.
**Written back** byte for byte, indentation included; a snippet after a paragraph after a blank line.

## Table of contents

VitePress's `[[toc]]` (guide "Markdown Extensions", Table of Contents; @mdit-vue/plugin-toc 2.1 in VitePress 1.6.4):

```markdown
# Guide

[[toc]]

## Install
```

- A line starting with `[[toc]]`, in any case (at most three spaces before it), is the marker; what follows on the
  line is ignored, as the plugin ignores it. It interrupts a paragraph. `[[ toc ]]` and `\[[toc]]` are text.

| Node | Kind | Fields |
|---|---|---|
| toc | `NODE_VP_TOC` (1260), block leaf | `STRING_LITERAL`: its line |

**HTML**, built from the document's headings as the plugin builds it: `<nav class="table-of-contents">`, a list of
the level 2 headings, each with the level 3 headings after it in a nested list (a level 3 heading before any level 2
heading is at the top), each item a link to `#` the heading's id with its title. The title is the heading's text, code
spans and raw HTML, the text escaped; the id is the heading's `id` attribute (a [heading anchor](#heading-anchors) or
[attribute](#attributes)), else VitePress's `slugify` of the title: decomposed (the Latin-1 letters lose their
accents), control bytes dropped, every run of white space and ASCII punctuation (curly quotes too) one `-`, none at
the ends, `_` before a leading digit, lower case. Beyond Latin-1, BARUCH decomposes nothing (VitePress applies Unicode
NFKD) and lowers ASCII only. The walk reports a block. **Written back** as the source wrote the line; a paragraph's
text that would start a line with the marker (its source escaped it) is written escaped.

## Fence titles

VitePress's titled code blocks (guide "Markdown Extensions", Code Groups):

````markdown
```ts [config.ts]
export default {}
```
````

- A fenced code block whose info string holds `[...]` has a **title**, from the first `[` to the last `]` (as
  VitePress's `extractTitle` reads it), and a **language**, the first word of what is left of the info string
  (`ts[config.ts]` too). An indented code block has neither.
- The block stays the core's: its info string is unchanged, so it is written back as it was.

| Node | Kind | Fields |
|---|---|---|
| a titled code block | the core's `NODE_CODE_BLOCK` | named attributes `language` and, when not empty, `title` |

**HTML**: VitePress drops the title from the info string before writing the block, `<pre><code class="language-ts">`
(without the extension, the core's class is the info string's first word, `ts[config.ts]` for the second form); a
[code group](#containers) shows the title on its tab.
