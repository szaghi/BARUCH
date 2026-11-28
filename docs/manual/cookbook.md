# Cookbook

Short recipes, one task each, every one a program built and run by `scripts/docs_examples.sh` (unless it says
otherwise), with a figure drawn from its run. They assume the [Tutorial](/manual/tutorial/); each ends with its
reference page and the whole program.

| Reading | Writing |
|---|---|
| [Read a file in another encoding](#read-a-file-in-another-encoding) | [Change a heading with a small diff](#change-a-heading-with-a-small-diff) |
| [List every link of a page](#list-every-link-of-a-page) | [Change a table cell with a small diff](#change-a-table-cell-with-a-small-diff) |
| [Read a table into arrays](#read-a-table-into-arrays) | [Report a residual table while the run goes](#report-a-residual-table-while-the-run-goes) |
| [Read the title from the front matter](#read-the-title-from-the-front-matter) | [One report per MPI rank](#one-report-per-mpi-rank) |

## Read a file in another encoding

A Markdown file written by an old Windows editor, in windows-1252 (`notes-1252.md`: `Caff`, the byte `E8`, ...):
`encoding=` says so, and the document's source is UTF-8.

<<< @/examples/snippets/read_encoding-declared.f90

Without `encoding=` the bytes are read as UTF-8: the ones that are not UTF-8 each become U+FFFD, and the load still
succeeds (every byte sequence is a document):

<<< @/examples/snippets/read_encoding-undeclared.f90

A file that cannot be read is a status, not a stop:

<<< @/examples/snippets/read_encoding-missing.f90

<<< @/examples/output/read_encoding.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/read_encoding-bytes.svg" alt="A line of the windows-1252 file byte by byte: declared, each byte becomes its character in UTF-8; undeclared, the non-UTF-8 bytes become U+FFFD">
  <img class="baruch-night" src="../examples/images/read_encoding-bytes-dark.svg" alt="A line of the windows-1252 file byte by byte: declared, each byte becomes its character in UTF-8; undeclared, the non-UTF-8 bytes become U+FFFD">
</figure>

- A UTF-16 or UTF-32 file with a byte order mark needs no `encoding=`: the mark says it. A UTF-8 byte order mark is
  removed.
- The line endings are kept as they are (a CRLF file stays CRLF); `line(i)`, `line_first(i)` and `line_last(i)` give
  each line without its ending, as byte positions in the UTF-8 source.
- `load` does the same on text already in memory, a `character` or a StringiFor `string`.

Reference: [Input](/reference/input). The whole program:

<<< @/examples/snippets/read_encoding.f90

## List every link of a page

Every link and image of a page, whatever its form, with the line it is on, its destination, its title, its text and,
for a reference, the label as written (`page.md`). The [walk](/reference/walk) visits the tree in document order; a
link or an image is a span, so its text is a second walk over its subtree (`top=`).

<<< @/examples/snippets/list_links-walk.f90

<<< @/examples/snippets/list_links-text.f90

<<< @/examples/output/list_links.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/list_links-refs.svg" alt="page.md with its reference links joined to their definitions, the undefined ones crossed out">
  <img class="baruch-night" src="../examples/images/list_links-refs-dark.svg" alt="page.md with its reference links joined to their definitions, the undefined ones crossed out">
</figure>

- The four forms are one kind: `[the paper][paper]` is `full`, `[latest release][]` `collapsed`, `[FAQ]` `shortcut`,
  the others `inline` or `autolink` (`SLOT_LINK_FORM`). The destination and the title come from the definition, which
  the label matches case-insensitively and with its white space collapsed (`[faq]` defines `[FAQ]`).
- A reference whose label has no definition is not a link: `[link with an undefined label][nowhere]` and `[this]`
  stay text, and are not listed.
- An image inside a link is listed after it: the walk enters the link, then the image in its text. The text of an
  image is its alt text.

Reference: [Links and references](/reference/links), [Walk](/reference/walk). The whole program:

<<< @/examples/snippets/list_links.f90

## Change a heading with a small diff

A page written by hand, in its author's style (`guide.md`: setext headings, `+` bullets, `1)` with two spaces, a `~~~`
fence, `___`, a collapsed reference, two blank lines before the definition): change one heading's text and write the
page back. In the recorded style ([Tree writer](/reference/writer#the-recorded-style)) every line that was not edited comes
back as it was, so the diff is the one line.

<<< @/examples/snippets/edit_heading-edit.f90

<<< @/examples/output/edit_heading.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/edit_heading-diff.svg" alt="guide.md written back after the heading edit: the one changed line">
  <img class="baruch-night" src="../examples/images/edit_heading-diff-dark.svg" alt="guide.md written back after the heading edit: the one changed line">
</figure>

- The heading's text is the literal of its text node; a heading holding emphasis or code has more inline nodes (walk
  them, [Walk](/reference/walk)).
- The setext underline stays as long as it was: any length underlines a heading. A text needing escapes gets them, and
  only them ([the escaping rules](/reference/writer#escaping)).
- `canonical=.true.` writes the whole page in the canonical style instead: a page normalised once, then edited in small
  diffs.

Reference: [Tree writer](/reference/writer). The whole program:

<<< @/examples/snippets/edit_heading.f90

## Change a table cell with a small diff

A page with a GFM table aligned by hand (`results.md`): change one cell and write the page back. The table extension
writes each row with the padding its line has in the source, as long as the line still reads as the same cells, so
the diff is the edited row and nothing else.

<<< @/examples/snippets/edit_table-edit.f90

<<< @/examples/output/edit_table.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/edit_table-diff.svg" alt="results.md written back after the cell edit: the one changed row, its padding kept">
  <img class="baruch-night" src="../examples/images/edit_table-diff-dark.svg" alt="results.md written back after the cell edit: the one changed row, its padding kept">
</figure>

- The cell's text is the literal of its text node: a cell holding emphasis, code or a link has more inline nodes.
- The padding is the source's, not recomputed: a longer text pushes its row's pipes to the right (still a table), and
  the delimiter row is written as it was when it still reads as the same columns and alignments.
- Without `gfm_table_extension` the page is CommonMark: the table is a paragraph.

Reference: [GFM tables](/reference/gfm#tables), [Tree writer](/reference/writer). The whole program:

<<< @/examples/snippets/edit_table.f90

## Read a table into arrays

A page holding a table of results (`runs.md`): read its rows into a character, an integer and a real array. The
table is a tree ([GFM tables](/reference/gfm#the-tree)): the table, its rows (the header row first), their cells, each
cell's inline content.

<<< @/examples/snippets/read_table-read.f90

A cell's text is its text nodes and code spans in order, emphasis and links walked through, with no stack: depth
first, inside the cell.

<<< @/examples/snippets/read_table-cell_text.f90

<<< @/examples/output/read_table.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/read_table-arrays.svg" alt="The table of runs.md read into a character, an integer and a real array">
  <img class="baruch-night" src="../examples/images/read_table-arrays-dark.svg" alt="The table of runs.md read into a character, an integer and a real array">
</figure>

- `SLOT_GFM_CELL_ALIGN` of each cell gives its column's alignment, `SLOT_GFM_ROW_HEADER` tells the header row.
- Every row has as many cells as the header: a short row's last cells are empty (no child), a long row's extra cells
  are dropped by the parser.

Reference: [GFM tables](/reference/gfm#tables), [The document](/reference/document). The whole program:

<<< @/examples/snippets/read_table.f90

## Report a residual table while the run goes

A table of residuals written row by row while a run goes, readable at any moment: by a previewer, by `tail -f`, by a
program that plots it. Each `table_row` writes its row and flushes the file before it returns, so the file in the
middle of the run is a document of the rows written so far. Here the program reads it itself after step 3, as another
program would:

<<< @/examples/snippets/residual_table-table.f90

<<< @/examples/snippets/residual_table-peek.f90

<<< @/examples/output/residual_table.ansi{ansi}

<<< @/examples/output/residual_table-file.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/residual_table-stream.svg" alt="An animation of residuals.md as the program writes it, a row a step, the program reading the file after step 3">
  <img class="baruch-night" src="../examples/images/residual_table-stream-dark.svg" alt="An animation of residuals.md as the program writes it, a row a step, the program reading the file after step 3">
  <figcaption>The file on disk while the run goes (animated).</figcaption>
</figure>

- `widths` pads the cells so the columns line up in the file; without it the cells are written as they are (the table
  means the same).
- A row is a `character` array variable, filled from the numbers of the step. Passing a constructor of function
  results directly (`[character(9) :: f(x), g(y)]`) is truncated by gfortran 16.2, a compiler defect
  ([Tables](/reference/stream#tables)).
- A run killed by the scheduler leaves the rows written until then; the last line is a whole row.
- The table is a GFM table: CommonMark alone reads it as a paragraph, the [GFM extension](/reference/gfm#tables),
  GitHub and VitePress as a table.

Reference: [Streaming writer](/reference/stream). The whole program:

<<< @/examples/snippets/residual_table.f90

## One report per MPI rank

Each rank of an MPI program writes its own report, and rank 0 a summary: BARUCH knows nothing of MPI (no MPI linked,
no module state, units from `newunit=`), so a writer per rank is all it takes. The code is shown, not run (the
examples have no MPI).

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/ranks_reports.svg" alt="Four ranks, each with its own writer and file; rank 0 also writes the summary">
  <img class="baruch-night" src="../examples/images/ranks_reports-dark.svg" alt="Four ranks, each with its own writer and file; rank 0 also writes the summary">
</figure>

```fortran
program ranks_report
use, intrinsic :: iso_fortran_env, only : real64
use mpi_f08
use baruch
implicit none
type(markdown_writer) :: report
character(16)         :: row(2)
character(8)          :: tag
real(real64)          :: local_residual, global_residual
integer               :: rank, ranks, step

call MPI_Init()
call MPI_Comm_rank(MPI_COMM_WORLD, rank)
call MPI_Comm_size(MPI_COMM_WORLD, ranks)
write(tag, '(I0)') rank
! one file per rank: no two ranks write the same file
call report%open('report-rank-'//trim(tag)//'.md')
call report%heading(1, 'Rank '//trim(tag)//' of a run')
call report%begin_table([character(16) :: 'step', 'local residual'])
do step=1, 10
   local_residual = 1.0_real64 / (step + rank)      ! the rank's own work
   write(row(1), '(I0)') step
   write(row(2), '(ES10.3)') local_residual
   call report%table_row(row)                       ! flushed: readable while the run goes
   call MPI_Allreduce(local_residual, global_residual, 1, MPI_DOUBLE_PRECISION, MPI_MAX, MPI_COMM_WORLD)
enddo
call report%end_table
call report%finish
! the summary: rank 0 only, with what the collectives gathered
if (rank == 0) then
   call report%open('report.md')
   call report%heading(1, 'Run summary')
   call report%paragraph('Ranks: '//report%md_code(itoa(ranks))//'; the per-rank reports are '// &
                         report%md_code('report-rank-N.md')//'.', raw=.true.)
   call report%finish
endif
call MPI_Finalize()
contains
   function itoa(i) result(s)
   integer, intent(in)       :: i
   character(:), allocatable :: s
   character(16)             :: buf
   write(buf, '(I0)') i
   s = trim(buf)
   endfunction itoa
endprogram ranks_report
```

- One writer per rank and per file: two ranks writing the same file would interleave their blocks. A shared report is
  gathered first (`MPI_Gather` of the rows) and written by one rank.
- A writer flushes after each block: a rank killed by the scheduler leaves the rows it wrote.
- In OpenMP threads, the same holds per thread (one writer each), with the compilers of
  [Conventions](/guide/conventions#mpi-and-openmp-agnostic).

Reference: [Streaming writer](/reference/stream), [Conventions](/guide/conventions#mpi-and-openmp-agnostic).

## Read the title from the front matter

A VitePress page starts with its front matter (`guide-page.md`): read its title. BARUCH keeps the front matter raw
and parses no YAML ([front matter](/reference/vitepress#front-matter)): the block is the page's first, its literal the
lines between the `---` delimiters, and a client reads the keys it needs.

<<< @/examples/snippets/frontmatter_title-read.f90

<<< @/examples/output/frontmatter_title.ansi{ansi}

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/frontmatter_title-page.svg" alt="guide-page.md: the front matter block and the heading, and what the recipe reads from each">
  <img class="baruch-night" src="../examples/images/frontmatter_title-page-dark.svg" alt="guide-page.md: the front matter block and the heading, and what the recipe reads from each">
</figure>

- Without `vp_frontmatter_extension` the page is CommonMark: the first `---` is a thematic break and the keys a setext
  heading.
- A value spread over several lines (a YAML block scalar, a list) is the client's to read: the literal holds every
  line as written.

Reference: [VitePress](/reference/vitepress#front-matter). The whole program:

<<< @/examples/snippets/frontmatter_title.f90
