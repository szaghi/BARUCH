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
Tables (step 5.1), strikethrough (5.2) and task lists (5.3) are written. Extended autolinks, alerts and footnotes come
with steps 5.4 to 5.6, each in its section below. Every extension is measured on the examples of the GFM spec 0.29-gfm that cmark-gfm
tags with it, run with that extension alone ([Conformance](/reference/conformance#gfm)).
:::

| Type | Name | Kinds | Plan step |
|---|---|---|---|
| `gfm_table_extension` | `table` | `NODE_GFM_TABLE` (1100), `NODE_GFM_TABLE_ROW` (1101), `NODE_GFM_TABLE_CELL` (1102) | 5.1 |
| `gfm_strikethrough_extension` | `strikethrough` | `NODE_GFM_STRIKETHROUGH` (1110) | 5.2 |
| `gfm_tasklist_extension` | `tasklist` | `NODE_GFM_TASK_MARKER` (1120) | 5.3 |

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
