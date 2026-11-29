# Streaming writer

Markdown written **block by block while a program runs**, with no tree: `markdown_writer`, module `baruch_stream`.
Each block is written and the unit flushed as soon as the call that makes it returns, so the file read at any moment,
or left by a program killed between two blocks, is a document of the blocks written so far. A worked example:
[tutorial chapter 6](/manual/tutorial/06-report).

```fortran
type(markdown_writer) :: report
call report%open('run-report.md', stat=stat, errmsg=errmsg)
call report%heading(1, 'Run report')
call report%begin_table([character(9) :: 'step', 'residual'])
call report%table_row(row)                 ! one call per row, flushed
call report%end_table
call report%finish(stat=stat, errmsg=errmsg)
```

What it writes, `parse` reads back as the blocks the calls describe (a table: a paragraph to CommonMark alone, a
table with the [GFM table extension](/reference/gfm#tables)). The writer holds its own state only: any number of writers can be open at once, in any
thread ([Conventions](/guide/conventions#mpi-and-openmp-agnostic)).

## Opening and finishing

| Method | |
|---|---|
| `open(path, crlf, stat, errmsg)` | a file, created or replaced, written byte for byte (stream access, a unit of `newunit=`) |
| `open(unit, crlf, stat, errmsg)` | a unit the caller opened for writing: a formatted unit gets one record per line, an unformatted stream unit the bytes; `finish` leaves it open |
| `finish(stat, errmsg)` | closes the file the writer opened; containers or a table still open are reported (`BARUCH_ERR_ARGUMENT`, innermost first) and the writing is finished all the same: Markdown closes them at the end of the file |
| `is_open()` | true between `open` and `finish` |
| `containers()` | the number of containers open |

`crlf = .true.` ends the lines with CRLF (default LF). A writer finished can open again. Opening a writer already open,
or one not open, any call but `open`, gives `BARUCH_ERR_ARGUMENT`; a file that cannot be opened, a unit not open, open
for reading only, or unformatted but not stream `BARUCH_ERR_IO`, as do a write or a flush that fails.

## Containers

| Method | |
|---|---|
| `begin_quote()`, `end_quote()` | a block quote: the blocks in between behind `> `; an empty one is `>` alone |
| `begin_list(ordered, start, tight)`, `end_list()` | a list: bullet (default) or `ordered`, from `start` (default 1; 0 to 999999999), `tight` (default) or loose; it holds items only. A list with no item writes nothing (Markdown has no empty list) |
| `begin_item()`, `end_item()` | an item of the list open last: its marker on its first line, as many spaces on the others; an empty item is its marker alone |
| `item(text, raw)` | an item holding one paragraph: `begin_item`, `paragraph`, `end_item` |

Containers are a stack: an `end_*` that does not close the container open last (an `end_list` in a block quote, an
`end_list` with an item open), an item outside a list and a block directly in a list give `BARUCH_ERR_ARGUMENT` and
write nothing. A container's prefix is written lazily, on the first line of its content: a container opened when the
program dies writes nothing. The markers are `-` and `1.`; a list right after a list of the same marker takes another
(`*`, then `+`; `)`): two lists in a row would be one.

## Leaf blocks

| Method | |
|---|---|
| `heading(level, text, raw)` | an ATX heading, level 1 to 6 |
| `paragraph(text, raw)` | a paragraph; a line feed in the text is a line ending of the paragraph, an empty line is left out (it would end the paragraph), a text with no line writes nothing |
| `code_block(code, info)` | a fenced code block, as [the tree writer](/reference/writer#the-canonical-style) writes one: backticks, more than any fence inside; tildes when the info string holds a backtick. A code not ending with a line feed gets one |
| `thematic_break()` | `***`; `___` behind a `*` bullet (`* ***` would be a break of its own) |
| `raw(markdown)` | Markdown written as it is, its lines behind the containers' prefixes; what it means is the caller's (a link reference definition, an HTML block, a table of another syntax) |

## Tables

| Method | |
|---|---|
| `begin_table(header, widths, raw, align)` | the header row and the delimiter row (GFM); the header's cells fix the column count; `widths` pads each column's cells to a width (default: none); `align` aligns each column, `GFM_ALIGN_NONE`, `GFM_ALIGN_LEFT`, `GFM_ALIGN_CENTER` or `GFM_ALIGN_RIGHT` (default: none). `widths` or `align` of another size than the header, or an alignment out of 0..3, gives `BARUCH_ERR_ARGUMENT` and nothing written |
| `table_row(cells, raw)` | one row, flushed; as many cells as the header's, else `BARUCH_ERR_ARGUMENT` and nothing written |
| `end_table()` | the end of the table (nothing written: the blank line before the next block ends it) |

Between `begin_table` and `end_table`, any other block or container call gives `BARUCH_ERR_ARGUMENT`. Cells are
`character` arrays, trimmed: build a row in a `character` array variable (`row(1) = ...; call report%table_row(row)`).
A constructor of function results passed directly, `[character(9) :: f(x), g(y)]`, reaches the writer truncated with
gfortran 16.2 (a compiler defect: each item gets the first one's length); nvfortran and ifx pass it right.

| Widths | Written |
|---|---|
| none | `\| step \| residual \|`, `\| --- \| --- \|`, `\| 1 \| 1.0E-03 \|` |
| `widths=[4, 9]` | `\| step \| residual  \|`, `\| ---- \| --------- \|`, `\| 1    \| 1.0E-03   \|` |
| `widths=[4, 9]`, `align=[GFM_ALIGN_NONE, GFM_ALIGN_RIGHT]` | `\| step \|  residual \|`, `\| ---- \| --------: \|`, `\| 1    \|   1.0E-03 \|` |

The alignments are the values the [GFM table extension](/reference/gfm#tables) stores in each cell's
`SLOT_GFM_CELL_ALIGN`, so a table read and streamed again keeps them. The delimiter row carries the colons (`---`,
`:--`, `:-:`, `--:`), as wide as `widths` asks, at least 3; under `widths`, a cell is padded on the side its column is
aligned to: a right-aligned one on the left, a centred one on both sides (the odd space on the right), the others on
the right. The source then reads as it renders (a `tail -f` of the report). Without `widths`, nothing is padded.

## Text and raw Markdown

The `text` of a block is **text**: escaped by the tree writer's escaper, `escape_markdown(text, line_start=.true.,
line_end=.true.)` ([Tree writer](/reference/writer#escaping)), its most cautious reading (whatever is written around a text,
it reads back as that text), and every bracket too (a definition written with `raw` could make a pair of them a link):

| Text | Written |
|---|---|
| `# of steps` | `\# of steps` |
| `1. not a list` | `1\. not a list` |
| `[x] *y* <z> a  ` | `\[x\] \*y\* \<z> a&#32;&#32;` |

With `raw = .true.` the text is **Markdown**, written as it is: the white space at the ends of its lines is written as
references (the parser would strip it), nothing else changes. The helpers compose it, each returning inline Markdown
(they need no open writer):

| Helper | Returns |
|---|---|
| `md_text(text)` | the text escaped as above, its white space at both ends as it is (the block protects the ends of its lines), a final `!` escaped (a link after it would make an image) |
| `md_code(code)` | a code span: the shortest backtick string the code does not hold, a space inside each when the code starts or ends with a backtick, or with a space at both ends; a line feed becomes a space; an empty code returns an empty text |
| `md_link(text, destination, title, raw)` | an inline link: the text escaped (Markdown with `raw`); the destination between `<` and `>` when it holds white space, a control character, `<` or `>`, or is empty, else its parentheses escaped; the title between `"` |
| `md_emph(text, raw)` | `*` around the text escaped (Markdown with `raw`), `_` when it starts or ends with `*` |
| `md_strong(text, raw)` | `**` around it, `__` when it starts or ends with `*` |

```fortran
call report%paragraph('Solver '//report%md_strong('Jacobi')//', '//report%md_code('dt = 1e-3'), raw=.true.)
! Solver **Jacobi**, `dt = 1e-3`
```

The helpers do not see what is written around them: an emphasis follows CommonMark's flanking rules, so its text
should not start or end with white space, and one starting or ending with punctuation needs white space or
punctuation outside it; two emphases of the same character side by side are best separated by a space.

## Between blocks

A blank line separates two blocks, but:

- between the items of a **tight** list, none (a loose list has one);
- between two blocks of an item of a tight list, none where the second cannot continue the first: after a heading, a
  code block, a thematic break, a block quote; after a paragraph (a table, a raw block), a heading, a code block, a
  thematic break, a block quote, a bullet list and an ordered list from 1 can follow at once. A paragraph after a
  paragraph, or an ordered list from another number, needs the blank line, which makes the list **loose** (Markdown
  has no other way);
- a block quote ending with a paragraph, in an item of a tight list, is closed by an empty `>` line, so a block after
  it does not continue the paragraph lazily.

## Flushing

Each call that completes a block (a leaf block, a table row, the end of an empty container, the closing `>` line)
writes its bytes and flushes the unit before it returns: the bytes are in the operating system's hands, and a program
killed afterwards, even by SIGKILL, leaves them in the file. The test kills a child process after each of 6 blocks
(a heading, a paragraph, a list, a code block, a quote, a table still open) and reads exactly that many back
(`baruch_test_stream`); `bash scripts/stream_memory.sh` writes 10^6 table rows and checks that the memory does not grow
(the resident set size within 1 MB; measured: 0 kB of growth, about 3 s).

A flush per block is a system call per block: a report of a few thousand blocks costs nothing measurable, a table of
10^6 rows about 3 s. A program that writes a row per time step of a long run writes a few rows per second at most.

The driver of the benchmark writes a 9.49 MB report (headings, paragraphs, nested lists, code blocks, a table of
100000 rows) at 25.7 MB/s into a file with the gfortran build, 14.5 MB/s with ifx's, 11.3 MB/s with nvfortran's
([Performance](/reference/performance#the-streaming-writer)): a table row costs about 29000 instructions with gfortran,
most of them the escaping of its cells and the allocations behind it, and the flushes 4 % of the instructions
([Performance analysis](/reference/performance-analysis#the-streaming-writer)).
