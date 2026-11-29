# 6. A run report

A simulation writes its report while it runs: the parameters at the start, a row of residuals every so many
iterations, the outcome at the end. `markdown_writer` writes Markdown **block by block**, with no tree, and flushes
the file after each block: the report can be read (previewed, `tail -f`, rendered by another program) at any moment,
and a run killed in the middle leaves a report of everything written until then. This chapter writes the report of a
small solver, a Jacobi iteration on a one-dimensional Poisson problem.

## Open the report

<<< @/examples/snippets/t06_report-open.f90

`open` creates (or replaces) the file and returns a status, never stops ([Conventions](/guide/conventions)). A
heading is one call. The text of a block is **text**: what Markdown would read as syntax is escaped, so a heading
`# of steps` stays a heading's text. With `raw=.true.` the text is **Markdown**, here composed with the helpers:
`md_strong` and `md_code` return the Markdown of a strong emphasis and of a code span (the code span takes the
backtick string its code needs: `-u'' = 1` holds none).

## Containers

<<< @/examples/snippets/t06_report-parameters.f90

A list is a container: `begin_list`, its items, `end_list`. `item` is an item holding one paragraph; an item holding
more is `begin_item`, its blocks (a paragraph, a code block, a nested list), `end_item`. Block quotes are the same
(`begin_quote`, `end_quote`). The containers are a stack, and an `end_*` that does not match the container open last
is an error (`stat`), not a guess.

## A table, row by row

<<< @/examples/snippets/t06_report-loop.f90

`begin_table` writes the header and the delimiter row; its cells fix the column count, and `widths` pads the cells so
the columns line up in the file (the default writes them unpadded). `align` sets each column's alignment, here
`GFM_ALIGN_RIGHT` for both, so the numbers line up on the right: the delimiter row gets its colons (`--:`) and the
padding goes on the left of each cell, so the file reads as the table renders. Each `table_row` writes one row and flushes it:
the row is in the file before the next iteration starts. A row is a `character` array (here `row`, filled with the
iteration and the residual); a row with another number of cells is refused (`stat`), and nothing is written.

## Close the report

<<< @/examples/snippets/t06_report-close.f90

`code_block` writes a fenced code block as the tree writer does (the fence longer than any inside). `finish` closes
the file; a container left open would be reported in `stat` (the file is complete all the same).

## Read it back

<<< @/examples/snippets/t06_report-check.f90

## Running it

<figure class="baruch-figure">
  <img class="baruch-day" src="../../examples/images/t06_report-stream.svg" alt="An animation of run-report.md as the program writes it, block by block, the table row by row">
  <img class="baruch-night" src="../../examples/images/t06_report-stream-dark.svg" alt="An animation of run-report.md as the program writes it, block by block, the table row by row">
  <figcaption>The report on disk while the program runs (animated): each block appears when the call that completes it returns.</figcaption>
</figure>

<<< @/examples/output/t06_report.ansi{ansi}

The report:

<<< @/examples/output/t06_report-file.ansi{ansi}

What the output shows:

- **Blocks are separated as Markdown needs**: a blank line between two blocks, none between the items of a tight
  list. The nine blocks read back as nine blocks.
- **The table is a GFM table**: to CommonMark alone it reads as a paragraph (the [GFM table extension](/reference/gfm#tables)
  reads it as a table), and VitePress and GitHub render it as one.
- **Nothing is held back**: every call that completes a block writes it and flushes the file. A run killed after the
  third row leaves a report ending with that row; the test suite kills a writer with SIGKILL after each block of a
  script and reads back exactly the blocks written ([Flushing](/reference/stream#flushing)).

The whole program:

<<< @/examples/snippets/t06_report.f90

::: tip What you learned
`markdown_writer` writes Markdown block by block with no tree: `open`, one call per leaf block, `begin_*`/`end_*` for
the containers and the table, `table_row` per row, `finish`. Each call that completes a block writes it and flushes the
file, so the report is a document at any moment; text is escaped unless `raw=.true.`, and a misuse is a status.
Reference: [Streaming writer](/reference/stream).
:::
