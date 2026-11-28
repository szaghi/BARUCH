# Quick start

The block structure is read ([tutorial chapter 3](/manual/tutorial/03-read)) and written as HTML
([tutorial chapter 4](/manual/tutorial/04-render)), with the inline content
([tutorial chapter 5](/manual/tutorial/05-inlines)): the reader passes the 652 CommonMark examples, and a tree is
written back as Markdown ([tutorial chapter 6](/manual/tutorial/06-write)), and a report is written block by block
while a program runs ([tutorial chapter 7](/manual/tutorial/07-report)). This page shows how a program uses the library
today, and grows with it.

## A first program

A Markdown text read into a document and written back as HTML:

<<< @/examples/snippets/hello.f90

- `load` puts the text in the document (sanitised UTF-8, [Input](/reference/input)); `load_file` reads a file.
- `parse` and `render_html` belong to the options, the object that says which extensions take part: here none,
  CommonMark alone.
- The HTML is a fragment, ready to embed in a page; `standalone=.true.` gives a whole page
  ([HTML](/reference/html)).

Build the library, then compile the program against it as any client does: the module files on the include path, the
archive (which holds BARUCH and its dependencies) on the link line.

```bash
fobis fetch && fobis build --mode static-gnu
gfortran -Ilib/gnu/static/mod hello.f90 lib/gnu/static/libbaruch.a -o hello
```

<figure class="baruch-figure">
  <img class="baruch-day" src="../examples/images/hello-session.svg" alt="A terminal session: the program hello typed and run, its HTML printed" style="width: auto; max-width: 100%">
  <img class="baruch-night" src="../examples/images/hello-session-dark.svg" alt="A terminal session: the program hello typed and run, its HTML printed" style="width: auto; max-width: 100%">
</figure>

The program and its output come from `docs/examples/src/hello.f90`, built and run by `scripts/docs_examples.sh`: the
examples of these pages are never pasted by hand. The README's quick start is the same program, copied into it by the
same script.

## Tests

```bash
fobis fetch
fobis build --mode tests-gnu && bash scripts/run_tests.sh
fobis rule --ex makecoverage-analysis   # what CI runs: coverage into docs/public/coverage.json
```

`exe/` is shared by the test modes: clean it before switching mode or compiler.

## Documentation

```bash
bash scripts/docs_examples.sh             # rebuild and rerun the examples: snippets, outputs, images
python3 -I scripts/docs_infographics.py   # the infographics of the home page and of About
fobis rule --ex makedoc                   # the API pages (formal) and the site (VitePress) into docs/.vitepress/dist
```

An example program in `docs/examples/src` declares what the pages show of it with marker comments: `!run ID COMMAND`
(a run, its output in `docs/examples/output/ID.ansi`), `!region NAME` ... `!endregion NAME` (a part of the program,
`docs/examples/snippets/PROGRAM-NAME.f90`), `!image ID` (a run as the image of a terminal) and `!cast NAME ID ...` (runs
as one animated terminal session, `docs/examples/images/NAME.svg`). The figures of the tutorial and the cookbook are
drawn from the runs by `scripts/docs_figures.py`, which the same script calls; every image comes as `NAME.svg` for the
light theme and `NAME-dark.svg` for the dark one, in the palette of `docs/brand/tokens.json`.
