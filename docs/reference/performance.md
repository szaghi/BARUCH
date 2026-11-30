# Performance

How fast BARUCH parses, renders and writes, measured against [cmark](https://github.com/commonmark/cmark), the
CommonMark reference implementation in C, on the same inputs and the same machine. There is no target: the numbers
are a baseline, so that a later change can be compared with them (`--compare`). cmark is a local measuring aid, never
a dependency and never run in CI.

Where the time goes inside each stage, function by function and on each compiler, is the subject of
[Performance analysis](/reference/performance-analysis).

## Running the benchmark

```bash
# gfortran, nvfortran and ifx (each on PATH), and cmark
bash scripts/bench.sh --cmark PATH
# one compiler, no cmark unless it is on PATH
bash scripts/bench.sh --mode tests-gnu
# add a docs corpus, a repository left out
bash scripts/bench.sh --docs ~/fortran --exclude NAME
# store scripts/bench/baselines/DATE.tsv and DATE.md
bash scripts/bench.sh --save
# the results over a baseline
bash scripts/bench.sh --compare scripts/bench/baselines/2026-11-28.tsv
# every timed process on the logical CPU 2 alone (taskset)
bash scripts/bench.sh --cpu 2
```

`bench.sh --help` prints every option. The script builds the driver,
[`src/tests/bench/baruch_bench.F90`](https://github.com/szaghi/BARUCH/blob/main/src/tests/bench/baruch_bench.F90),
with each compiler's release test mode (`tests-gnu`, `tests-nvf`, `tests-intel`) into `build/bench/MODE/`. A baseline
is never overwritten: a second one the same day is `DATE-2`. `DATE.tsv` holds the numbers; `DATE.md`, included below,
is its tables (`bench.sh --table DATE.tsv`), where gfortran, nvfortran and ifx name the compiler BARUCH was built with.

## What is measured

| Measure | BARUCH | cmark |
|---|---|---|
| Parse | `markdown_document%load` of the bytes in memory, then `markdown_options%parse`: bytes to tree | no command |
| Render | `render_html` of the parsed tree into a `character` | no command |
| Write | `write_markdown` of the parsed tree into a `character` (recorded style) | no command |
| Parse + render | the sum of the two | `cmark --unsafe FILE` |
| Parse + write | the sum of the two | `cmark --to commonmark FILE` |
| Stream | the streaming writer (`markdown_writer`) writing a 10 MB report into a file, and into `/dev/null` | no counterpart |

- **Time.** Wall clock, best of 5 (`--repeat`). BARUCH's is taken inside the driver (`system_clock`, 64-bit counts),
  the file already in memory. cmark's is the wall clock of its process minus that of cmark on an empty file (the
  start of the process); its file read stays in, a few milliseconds per 10 MB from the page cache.
- **Rate.** The input's bytes over the time, in MB/s with MB = 10⁶ bytes, for every column (the rendering and the
  writing too are rated by the input they stand for, as cmark's own benchmark does).
- **HTML = cmark.** Whether BARUCH's HTML is cmark's byte for byte: `yes`; `U+FFFD` when it is once each ill-formed
  UTF-8 sequence of cmark's output is replaced as BARUCH replaces it on input ([Input](/reference/input)), cmark
  passing such bytes through; `no` otherwise.
- **The machine.** The header of a baseline records the load average before the runs and the CPU the processes
  were bound to (`--cpu`, none by default): on a shared machine a time is compared with another only when a repeat
  agrees with it (within 5% on the 6 to 10 MB corpora), and instruction counts
  ([Performance analysis](/reference/performance-analysis)) carry the analysis.

### The streaming writer

The streaming writer writes no tree and reads no input: the driver's report
([`src/tests/bench/baruch_bench_report.F90`](https://github.com/szaghi/BARUCH/blob/main/src/tests/bench/baruch_bench_report.F90))
is made beforehand from a seed, the same bytes with every compiler: a title, 4600 sections (a heading, a plain
paragraph, a paragraph composed with the inline helpers `md_text`, `md_strong`, `md_code`, `md_link`, `md_emph`, a
bullet list of 4 items each holding a paragraph and an ordered list of 2 items, a fenced code block of 6 lines) and,
in the middle, a table of 100000 rows and 4 columns. `bench.sh` times it written `N` times into a file
(`build/bench/MODE/stream.md`, row `stream`) and into a unit open on `/dev/null` (row `stream-null`: the writer
without the disk), rated by the report's bytes, in the Write column. The writer flushes after each block, every
table row included, as [Streaming writer](/reference/stream) says. The driver then reads the file back with the GFM
table extension and counts its headings, lists, items, code blocks and table rows against the content it wrote, and
fails when one differs.

The first measure, `scripts/bench/baselines/2026-11-28-2.tsv` (a machine at load 10, so the rates are low bounds):
the report of 9.49 MB is written at 25.7 MB/s into a file and 27.6 MB/s into `/dev/null` by the gfortran build,
14.5 and 16.3 MB/s by ifx's, 11.3 and 11.4 MB/s by nvfortran's. The disk costs little: the writer's own work, the
escaping of every text above all, is the time ([Performance analysis](/reference/performance-analysis)).

### One stage alone

`baruch_bench --stage load|parse|render|write FILE` runs one stage `N` times (`--repeat`) after the untimed setup
it needs (render and write: the load and the parse), and `--stage stream --stream REPORT` the streaming writer
alone (`--sink null` for `/dev/null`): a sampling profiler then sees that stage only. There `parse` is
`markdown_options%parse` alone; the benchmark's Parse column is the load and the parse together.

## The corpora

| Corpus | What | Size |
|---|---|---|
| `spec` | the CommonMark 0.31.2 specification, `spec.txt`, pinned by its SHA-256 (`src/tests/spec/commonmark-0.31.2/`) | 0.2 MB |
| `generated` | a synthetic document, [`scripts/bench/generate.py`](https://github.com/szaghi/BARUCH/blob/main/scripts/bench/generate.py), seed 20261128: headings, paragraphs with every inline construct, nested lists and quotes, code, HTML blocks, reference definitions | 10 MB |
| `docs` | with `--docs ROOT`: every hand-written page under `ROOT/*/docs` (as [`scripts/corpus.sh`](/reference/conformance#the-docs-corpus) lists them) concatenated into one document | a few MB |
| `docs+ext` | the same document with the GFM and VitePress extensions enabled but `[[toc]]` | |

The `docs+ext` row leaves `[[toc]]` out because in a concatenation each marker lists the headings of every page, an
output no real page produces. Each corpus is parsed as one document; the baseline records its size and the first
16 hex digits of its SHA-256, so two baselines are comparable when those agree (the docs corpus changes with the
repositories it is made from).

## The baseline

The baseline of v0.2.0 (2026-11-30, commit `f306b3b`: v0.2.0's library and two commits of scripts and tests after the
tag), taken on a machine at load 2.6 to 3.9 shared with other work, so the rates are low bounds:

<!--@include: ../../scripts/bench/baselines/2026-11-30.md-->

A run repeated after it (`--compare`) agreed within 5 % on the generated document and the docs corpus but for five
rates: the gfortran build's parse of the generated document (1.06 times the baseline's) and rendering of the docs
corpus (1.07) and of the docs corpus with the extensions (0.89), nvfortran's rendering with the extensions (1.06), and
cmark's parse + render of the docs corpus (1.20); the specification, 0.2 MB, moved by up to 18 %.

The first baseline, before the optimisation, is `scripts/bench/baselines/2026-11-28.md`, the one after phases 1 to 3
is `2026-11-29-4.md` and the one after the plan (szaghi/BARUCH#6, phases 1 to 4: v0.1.0 and the steps after it)
`2026-11-29-5.md`; `bash scripts/bench.sh --compare scripts/bench/baselines/2026-11-28.tsv` prints a run over the
first. The docs corpus of `2026-11-29-5` is made from the same frozen pages as `2026-11-29-4`'s but is two bytes longer
(its SHA-256 differs), so the two docs rows compare as close corpora, not the same one; `2026-11-30` reads the corpus
of `2026-11-29-5` (the same SHA-256), so their rows compare as they are. Between the two the instructions moved by
0.38 % at most ([Performance analysis](/reference/performance-analysis#the-sweep)), while most rates of `2026-11-30`
are higher, by up to 59 %, and a few lower (the rendering of the specification, 0.80 and 0.83 times with gfortran and
nvfortran); cmark's are 7 to 23 % higher too: the machine, not the library.

## Reading the numbers

What the 2026-11-30 baseline says (one run: on this shared machine the instruction counts of the
[analysis](/reference/performance-analysis#after-the-optimisation) are the measure of a change, the rates its
consequence):

- **cmark is faster, by less.** On parse + render it runs 1.3 to 1.6 times faster than BARUCH built with gfortran, 1.5
  to 1.9 times with ifx, 1.8 to 2.5 times with nvfortran; on parse + write 1.7 to 1.8, 2.1 to 2.3 and 2.9 to 3.2 times
  (before the optimisation: 2.6 to 3.2 and 3.0 to 3.3 times with gfortran). A C library tuned for over a decade against a
  Fortran one written for conformance first. Stage by stage, in instructions per input byte, the analysis compares the
  two, at v0.1.0 and now ([Against cmark](/reference/performance-analysis#against-cmark)): with gfortran the parse
  runs 1.6 to 2.4 times cmark's instructions, the rendering 1.5 to 2.1 times, the writer 1.2 to 1.6 times.
- **The parse dominates the reading.** Rendering the tree runs at 263 to 613 MB/s, 3.5 to 8.5 times the parse
  (CommonMark alone, 43 to 110 MB/s). Inline parsing is about half of the parse's instructions
  ([The parse](/reference/performance-analysis#the-parse)).
- **The writer is the slowest stage:** 26 to 85 MB/s (CommonMark alone). It escapes each text against the rules of
  every construct it could be read back as, and keeps the recorded style ([Tree writer](/reference/writer)).
- **gfortran builds the fastest BARUCH** on every stage and corpus, ifx the next, nvfortran the slowest (in the
  2026-11-29-5 baseline nvfortran rendered the specification and the generated document a little faster than ifx;
  ifx runs fewer instructions there, and the repeat agrees with this order).
- **The extensions cost** 2.8 to 2.9 times the parse and 8.8 to 13 times the rendering on the docs corpus, depending on
  the compiler (2.1 to 2.3 and 3.3 to 5.1 before the optimisation, which made the core faster than the hooks): their
  hooks are called at every line, every inline trigger and every node rendered
  ([Extensions](/reference/extensions#the-hooks)).
- **The HTML is cmark's.** On the specification and the generated document the bytes are equal; on the docs corpus
  they are equal but for one page written in windows-1252, whose bytes cmark passes through and BARUCH replaces with
  U+FFFD.

The benchmark found one defect on its first run: `[[toc]]` built its HTML by concatenation, so its time grew as the
square of the headings (2.9 s for the docs corpus with the toc extension, 0.06 s without it). It now writes into a
buffer that doubles when full, linear in the headings, with the same bytes.
