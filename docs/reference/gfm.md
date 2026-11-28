# GFM

The GitHub Flavored Markdown extensions: types a client registers in its [options](/reference/extensions#the-options),
each written through the public [extension interface](/reference/extensions) alone, as a client's own extension would be.
The core stays CommonMark; a parse uses the extensions registered and enabled in the options it is given.

```fortran
use baruch
type(markdown_options) :: options

call options%register(gfm_table_extension())   ! name "table"
call options%parse(doc)
```

::: info Status (plan phase 5)
The six GFM extensions of the plan are written: tables (step 5.1), strikethrough (5.2), task lists (5.3), extended
autolinks (5.4), alerts (5.5) and footnotes (5.6). Every extension is measured on the examples of the GFM spec 0.29-gfm that cmark-gfm
tags with it, run with that extension alone ([Conformance](/reference/conformance#gfm)).
:::

| Type | Name | Kinds | Plan step |
|---|---|---|---|
| `gfm_table_extension` | `table` | `NODE_GFM_TABLE` (1100), `NODE_GFM_TABLE_ROW` (1101), `NODE_GFM_TABLE_CELL` (1102) | 5.1 |
| `gfm_strikethrough_extension` | `strikethrough` | `NODE_GFM_STRIKETHROUGH` (1110) | 5.2 |
| `gfm_tasklist_extension` | `tasklist` | `NODE_GFM_TASK_MARKER` (1120) | 5.3 |
| `gfm_autolink_extension` | `autolink` | none: core `NODE_LINK` nodes, `SLOT_LINK_FORM` = `LINK_GFM_AUTOLINK` (101) | 5.4 |
| `gfm_alert_extension` | `alert` | `NODE_GFM_ALERT` (1130) | 5.5 |
| `gfm_footnote_extension` | `footnote` | `NODE_GFM_FOOTNOTE_DEFINITION` (1140), `NODE_GFM_FOOTNOTE_REFERENCE` (1141) | 5.6 |

All six together:

```fortran
call options%register(gfm_table_extension())
call options%register(gfm_strikethrough_extension())
call options%register(gfm_tasklist_extension())
call options%register(gfm_autolink_extension())
call options%register(gfm_alert_extension())
call options%register(gfm_footnote_extension())
```

The GFM extensions number their kinds from 1100 to 1199; a client's own extensions can take any other number from
`NODE_EXTENSION_FIRST` (1000) up ([Kinds](/reference/extensions#kinds)).

## Tables

The GFM spec's "Tables (extension)", as cmark-gfm 0.29.0.gfm.14 reads them:

```markdown
| Solver | Steps | Residual |
| :----- | :---: | -------: |
| Jacobi |  412  |   9.8e-7 |
| SOR    |   61  |   8.1e-7 |
```

- A **delimiter row** (cells of `-`, each optionally led and ended by `:`, between pipes; a leading and a trailing pipe
  optional) under a paragraph turns the paragraph's last line into the **header row**, when both have the same number
  of cells; the paragraph keeps its other lines. A paragraph whose last line fails is not tried again.
- Each following line that is not blank and that CommonMark does not read as a block start (a block quote, a heading,
  a fence, an HTML block, a thematic break, a list item, an indented code block) is a **body row**: the cells past the
  header's count are dropped, the missing ones are empty.
- A **cell** is the text between two pipes that no backslash precedes, trimmed: `\|` is a pipe inside a cell, in a
  code span too, the backslash removed before the cell's inline content is read. `:--`, `:-:`, `--:` align a column
  left, center, right.
- The extension's block start is tried after the core's ([`block_start_after_core`](/reference/extensions#opening-a-block)),
  as cmark-gfm tries its extensions: `---` under a paragraph stays a setext underline, `- | -` a list item.

### The tree

```
table                    NODE_GFM_TABLE        block; SLOT_GFM_TABLE_COLUMNS: the header's cells
  table_row              NODE_GFM_TABLE_ROW    SLOT_GFM_ROW_HEADER: 1 for the header row (first), 0 for a body row
    table_cell           NODE_GFM_TABLE_CELL   SLOT_GFM_CELL_ALIGN: GFM_ALIGN_NONE, _LEFT, _CENTER, _RIGHT
      text, emph, code...                      the cell's inline content (none for an empty cell)
```

Every row has as many cells as the table has columns. Rows and cells are registered as **inline** kinds, so that the
[writer](/reference/writer#extensions) writes a row on one line, its cells side by side; the [walk](/reference/walk)
reports them as blocks (`EVENT_ENTER_BLOCK`, `EVENT_LEAVE_BLOCK`), as md4c reports its rows and cells. The spans: the
table's from its header row to its last row, a row's its line, a cell's its trimmed content.

| Constant | Value | |
|---|---|---|
| `NODE_GFM_TABLE`, `NODE_GFM_TABLE_ROW`, `NODE_GFM_TABLE_CELL` | 1100, 1101, 1102 | the kinds, named `table`, `table_row`, `table_cell` |
| `SLOT_GFM_TABLE_COLUMNS` | 1 | integer slot of a table: its columns |
| `SLOT_GFM_ROW_HEADER` | 1 | integer slot of a row: 1 for the header row |
| `SLOT_GFM_CELL_ALIGN` | 1 | integer slot of a cell: its column's alignment |
| `GFM_ALIGN_NONE`, `GFM_ALIGN_LEFT`, `GFM_ALIGN_CENTER`, `GFM_ALIGN_RIGHT` | 0, 1, 2, 3 | the alignments |

A program reading a table walks it as any tree: the [cookbook](/manual/cookbook#read-a-table-into-arrays) reads one
into arrays. While the blocks are parsed a table holds two more kinds (`table_row_line`, `table_cell_block`: a row's
line and its cells as blocks of inline content, [`contains_inlines`](/reference/extensions#inline-content-of-a-block));
the extension's `post_process` replaces them, so a parsed document holds none.

### HTML, Markdown

The HTML is cmark-gfm's: `<table>`, the header row in `<thead>`, the body rows in `<tbody>` (none without one),
`<th>` and `<td>` with `align="left"`, `"center"` or `"right"`.

Written back, a table is `| a | b |` rows, the delimiter row after the header row (`---`, `:--`, `:-:`, `--:`), one
space around each cell's content: the recorded style does not keep the source's padding. The extension declares `|`
an [inline trigger](/reference/extensions#inline-triggers) it never claims, so the writer escapes every `|` of a text
as `\|`, in a table and out of it (an unescaped one could make a paragraph a table); in a cell it writes a code span and
raw HTML itself, with their pipes escaped (a cell's `\|` is read before its code spans). A table after a paragraph needs
no blank line ([`interrupts_paragraph`](/reference/extensions#the-hooks)); a paragraph after a table gets one (it would
be read as a row).

### Differences from cmark-gfm

| Input | cmark-gfm | BARUCH |
|---|---|---|
| a link reference definition on the lines before a header row | the definition left as paragraph text (`<p>[x]: /u</p>`): the header row is taken before the definitions are read | read as a definition, as anywhere else |

Not written back: a `|` in a link's destination or title, or in an autolink, inside a cell (the cell would split there).

## Strikethrough

The GFM spec's "Strikethrough (extension)", as cmark-gfm 0.29.0.gfm.14 reads it:

```markdown
The ~~Jacobi~~ SOR solver converges in 61 steps; ~Gauss-Seidel~ was not tried.
```

- `~` is a [delimiter character](/reference/extensions#delimiter-participation) of the extension: its runs go through
  the core's delimiter algorithm, as `*` does. A run of one or two `~` opens when it is left-flanking and closes when
  it is right-flanking; a run of three or more is text.
- A closer pairs with the nearest opener below it of **the same length** that the rule of 3 allows (cmark-gfm applies
  it to `~` as to `*`: when either run can both open and close, the sum of their lengths must not be a multiple of 3
  unless both are): `~a~~b~` is `a~~b` struck, the `~~` in the middle being refused by both its neighbours.
- The content between them goes into a `strikethrough` node (`NODE_GFM_STRIKETHROUGH`, 1110, inline), which can hold
  any inline content: emphasis, links, code, other strikethroughs.

HTML: `<del>...</del>`. The walk reports a span. Written back between `~~`, or between single `~` when the source
wrote the node so (read through its span); a `~` in text is escaped (`\~`), as every delimiter character of an enabled
extension is.

### Differences from cmark-gfm

| Input | cmark-gfm | BARUCH |
|---|---|---|
| `~a ~~b~` | text: the closer `~` meets the opener `~~` first, of another length, and cmark-gfm then drops both runs as text and stops | `<del>a ~~b</del>`: the opener of another length is refused and the search goes on below it, where `~` matches |

The extension interface lets `delimiter_match` refuse an opener (the search goes on, as the rule of 3 does) but not end
the search with both runs as text; the difference shows only when a refused opener has a matching one below it. The plan
step 2.5 noted it on `~a~~b~`, which in fact agrees: cmark-gfm's rule of 3 refuses the `~~` there before the lengths
are compared.

## Task lists

The GFM spec's "Task list items (extension)":

```markdown
- [x] read the mesh
- [ ] run the solver
  - [ ] on 4 ranks
```

- A list item whose first block is a paragraph starting, on the item's first line, with a **task list item marker**
  (`[ ]`, `[x]` or `[X]`) and a space or a tab is a task, checked or not. `[x]` read as a link (a definition of `x` in
  the document) is a marker all the same, as cmark-gfm takes it before the inline content.
- The extension finds them in its [`post_process`](/reference/extensions#post-processing) hook, once the document is
  parsed: the marker and the white space after it are cut from the paragraph's first text and replaced by a
  `task_marker` node, the paragraph's first child; the item and the list are unchanged.

| Constant | Value | |
|---|---|---|
| `NODE_GFM_TASK_MARKER` | 1120 | the kind, named `task_marker`: an inline leaf, the first child of the item's first paragraph |
| `SLOT_GFM_TASK_CHECKED` | 1 | its integer slot: 1 checked (`[x]`, `[X]`), 0 unchecked |

A program asks an item whether it is a task by its first paragraph's first child:

```fortran
p = doc%first_child(item)
if (doc%node_kind(p) == NODE_PARAGRAPH) then
   if (doc%node_kind(doc%first_child(p)) == NODE_GFM_TASK_MARKER) &
      done = doc%int_slot(doc%first_child(p), SLOT_GFM_TASK_CHECKED) == 1
endif
```

HTML: `<input type="checkbox" disabled="" /> `, with `checked=""` for a checked task, as cmark-gfm writes it. The walk
reports a span. Written back as `[ ] ` or `[x] `, or as the source wrote it (`[X]`, the white space after the marker)
when the marker's span says the same; a paragraph that is no task but whose first text starts with a marker (the
source escaped it: `\[ ] e`, or a tree built by hand) has that text written escaped, so it does not read back as one.

### Differences from cmark-gfm

| Input | cmark-gfm | BARUCH |
|---|---|---|
| a task in a loose list | the checkbox before the item's `<p>` | the checkbox first in the `<p>` (as GitHub writes it) |
| `> - [ ] x`: a task in a list inside a block quote (or another container) | not a task: cmark-gfm's scanner reads the marker from the start of the line, where the `>` stands | a task, as the GFM spec defines it and GitHub renders it |

## Extended autolinks

The GFM spec's "Autolinks (extension)", as cmark-gfm 0.29.0.gfm.14 reads them (its `extensions/autolink.c`, ported):
links found in text, with no `<` `>` around them.

```markdown
Mesh at www.example.org/mesh, logs at https://example.org/run(42). Mail the.owner@example.org.
```

| Form | Starts with | Destination |
|---|---|---|
| www | `www.` at the start of a text, after white space or one of `*` `_` `~` `(` | `http://` and the text |
| URL | `http://`, `https://`, `ftp://` (any case), after letters only | the text |
| email | letters, digits and `.+-_` before an `@`, a domain after it; `mailto:` or `xmpp:` before it kept | `mailto:` and the text, or the text |

The domain is segments of letters, digits, `-` and `_` (none in the last two) separated by `.`, at least one for www and
email; the link then runs to white space or `<`, and its end is trimmed: `?!.,:*_~'"` at the end, a `)` with no `(` in
the link to match it, an entity-like `&name;`.

- The extension's [`post_process`](/reference/extensions#post-processing) reads the text nodes of the parsed document,
  outside links and images, and splits each where a link stands: www and URL links first, then emails in the texts left,
  as cmark-gfm finds them. A link found is a core link node (`NODE_LINK`, its destination, a text child), so the HTML
  renderer, the walk and a client see a link; its `SLOT_LINK_FORM` is `LINK_GFM_AUTOLINK` (101), a style value of the
  extension's ([equality](/reference/equality) ignores it).
- The extension declares no character and claims no inline position: its links are plain text to the inline parser,
  and the writer writes them back as their text (the `write_markdown` hook writes nothing around a link of that form).

| Constant | Value | |
|---|---|---|
| `LINK_GFM_AUTOLINK` | 101 | `SLOT_LINK_FORM` of a link the extension found |

### Differences from cmark-gfm

cmark-gfm reads www and URL links from the raw bytes while it parses the inlines; BARUCH reads them from the parsed text.

| Input | cmark-gfm | BARUCH |
|---|---|---|
| `www.a.com/*b*` | the link takes `www.a.com/*b` (the emphasis is not parsed) | the link is `www.a.com/`, the emphasis stays: a link ends where an emphasis, a code span or raw HTML starts |
| `www.a.com&amp;x` | the destination holds `&amp;x`, as written | the destination holds `&x`: the text's character reference is decoded first |
| `[ www.a.com ]` (no link) | no autolink inside an open bracket | an autolink: the brackets are text by then |

## Alerts

GitHub's alerts, from its documented syntax ("Basic writing and formatting syntax", Alerts): GitHub publishes no formal
spec, so the [suite](/reference/conformance#gfm) is BARUCH's own, written from that page.

```markdown
> [!WARNING]
> The mesh file is overwritten.
```

- A **block quote of the document's own** whose first line is `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` or
  `[!CAUTION]` alone, followed by content in the same block quote, is an alert. "Alerts cannot be nested within other
  elements": a block quote in a list, in another block quote or in an alert stays a block quote.
- The type is read in any case (`[!note]`). A marker not on the first line, with text after it on its line, of
  another type, escaped (`\[!NOTE]`), or with nothing after it, leaves a block quote.
- The extension finds them in its [`post_process`](/reference/extensions#post-processing) hook: the marker's line leaves
  the block quote's first paragraph (a paragraph left empty goes), and an `alert` block takes the block quote's place
  and its content.

| Constant | Value | |
|---|---|---|
| `NODE_GFM_ALERT` | 1130 | the kind, named `alert`: a block holding blocks |
| `SLOT_GFM_ALERT_TYPE` | 1 | its integer slot: the type |
| `GFM_ALERT_NOTE`, `GFM_ALERT_TIP`, `GFM_ALERT_IMPORTANT`, `GFM_ALERT_WARNING`, `GFM_ALERT_CAUTION` | 1 to 5 | the types |

HTML: GitHub's, without its icon (an `<svg>` in the title) and its `dir="auto"` attributes:

```html
<div class="markdown-alert markdown-alert-warning">
<p class="markdown-alert-title">Warning</p>
<p>The mesh file is overwritten.</p>
</div>
```

The walk reports a block. Written back as a block quote: `> [!WARNING]` (the type as the source wrote it, read through
the span), then the content behind `> `, after an empty `>` line when the content does not start with a paragraph (a
list, a code block, a table would not follow the marker's line as the content). A block quote whose first text would
read as a marker (the source escaped it) is written with the marker escaped.

These choices are BARUCH's where GitHub's page says nothing: the type in any case, no alert with no content, a lazy
continuation line taken as for any block quote.

## Footnotes

cmark-gfm's footnotes (its footnotes option; not in the GFM spec), as cmark-gfm 0.29.0.gfm.14 reads them:

```markdown
The solver converges in 61 steps[^sor].

[^sor]: With a relaxation factor of 1.9; see the
    [convergence study](study.md).
```

- A **definition** opens at `[^label]:` (the label one or more bytes, none of them `]`, white space or NUL), not
  indented by 4: a block holding blocks, which continues on the lines indented by 4 columns or more (the 4 are taken:
  8 make an indented code block) and on empty lines, takes lazy continuation lines as a block quote does, and
  interrupts a paragraph. Its block start is tried before the core's.
- A **reference** is `[^label]` in text, not made into a link, whose label names a definition (matched as link labels
  are: case folded, white space collapsed). Another `[^label]` stays text, as does `\[^label]`. A label holding raw
  HTML is read on the source's bytes, as cmark-gfm reads it.
- The extension's [`post_process`](/reference/extensions#post-processing) numbers the definitions in the order of their
  first reference in the document (references inside definitions counted where the definitions stand), gives every
  reference its rank among the references to its definition, **drops the definitions no reference names**, and
  **moves the others to the end** of the document in their numbers' order: the tree cmark-gfm makes. The first
  definition of a label wins. The labels are sorted once and searched by halves, the texts split with each byte stored
  once, the back references written into a buffer that doubles: a document of 2·10^4 references parses and renders in
  a time linear in its size.

| Constant | Value | |
|---|---|---|
| `NODE_GFM_FOOTNOTE_DEFINITION` | 1140 | the kind, named `footnote_definition`: a block holding blocks; string slot 1 its label as written |
| `NODE_GFM_FOOTNOTE_REFERENCE` | 1141 | the kind, named `footnote_reference`: an inline leaf; `STRING_LITERAL` its label as written, string slot 2 its definition's label as written (the HTML's anchors) |
| `SLOT_GFM_FOOTNOTE_INDEX` | 1 | integer slot of both: the definition's number |
| `SLOT_GFM_FOOTNOTE_RANK` | 2 | integer slot: a reference's rank among the references to its definition; a definition's references |

HTML: cmark-gfm's. A reference is `<sup class="footnote-ref"><a href="#fn-L" id="fnref-L" data-footnote-ref>n</a></sup>`
(`id="fnref-L-r"` for the r-th reference to the same definition, `L` the definition's label escaped as a URL); the
definitions, at the end, are a `<section class="footnotes" data-footnotes>` holding an `<ol>`, each `<li id="fn-L">`
ending with its back references (`↩`, then `↩<sup class="footnote-ref">r</sup>` for the later references) inside its
last paragraph, or after its last block.

Written back: `[^label]`; a definition as `[^label]: ` followed by its content when that is one paragraph on one line,
else `[^label]:` and its blocks on the next lines, indented by 4. Since the parsed tree holds the definitions at the
end, that is where they are written back. A text that would read as a reference (its source escaped it) is written
with the `[` escaped.

### Differences from cmark-gfm

| Input | cmark-gfm | BARUCH |
|---|---|---|
| a label holding inline syntax other than raw HTML (`[^*a*]`, defined) | a reference, its label the bytes | text: the emphasis is parsed first, the label is not one text |
| `Hello[^"><script>alert(1)</script>]`, defined | a reference (its own test, `test/extensions.txt`); the 0.29.0.gfm.14 binary, run on it, leaves text | a reference, as the test expects |
