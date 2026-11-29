# Performance analysis

<script setup>
import { withBase } from 'vitepress'
</script>

Where BARUCH spends its time and its memory: each stage (load, parse, render, tree writer, streaming writer,
extensions) broken down to the functions it runs, with gfortran 16.2, nvfortran 26.9 and ifx 2026.2, on the corpora
of the [benchmark](/reference/performance#the-corpora); what removing each of the largest bottlenecks gains,
measured on patched copies of the library ([What-if](#what-if)); and the optimisations ranked by that gain
([Backlog](#backlog)). [Performance](/reference/performance) gives the throughput of each stage; this page gives the
reasons behind it. Every number here comes from a summary committed under `scripts/bench/profiles/`, a baseline under
`scripts/bench/baselines/` or an experiment under `scripts/bench/experiments/`, and the script that wrote it, so that
the analysis can be run again and checked (`scripts/docs_perf_trace.py` finds each number of the page in them).

## Summary

The findings, the largest first; each section below gives the measurements behind its line. They describe the
library at the base of this analysis, before the optimisation plan they led to (szaghi/BARUCH#6); where the library
stands since is [After the optimisation](#after-the-optimisation).

1. **The tree writer is the slowest stage.** It runs 724.1 instructions per input byte on the generated document
   with gfortran (1602.5 with nvfortran, 1149.3 with ifx), against 528.6 for the load and the parse together and
   130.9 for the rendering. No phase of it dominates: the inline pass is 71.7 % of it, and inside that pass entering
   the inline nodes (escaping included) is 38.7 % and the pre-pass that chooses the emphasis delimiters 20.9 %
   ([Writing](#writing)).
2. **The library reads its own tree through the public checks.** The handle and status checks and the typed
   accessors are 12-20 % of the parse, 24-30 % of the gfortran rendering and 19-28 % of the gfortran writer;
   `node_ok` runs 0.97, 0.36 and 2.1-2.2 times per input byte in these three stages, and no compiler inlines it
   ([The parse](#the-parse), [Compilers](#compilers)). Without the checks and their dynamic dispatch the parse, the
   rendering and the writer together run 15.4 % fewer instructions with gfortran and 8.0 % fewer with nvfortran
   (what-if 02, [What-if](#what-if)): the largest bound of the [backlog](#backlog).
3. **One line makes 77 % of the parse's heap blocks.** `status_ok` sets the caller's optional `errmsg` to `''` on
   success, and the parser asks for it in its own calls: 0.446 blocks per input byte, 6.7 % of the gfortran parse,
   19.3 % of the nvfortran one and 16.7 % of the ifx one ([Memory](#memory)). Without it the load and the parse run
   1.146 times fewer instructions with gfortran and 1.303 times fewer with nvfortran (what-if 01).
4. **The allocator and the copies are a fifth to a third of every stage**: 19-29 % of the parse, 18-34 % of the
   rendering, 27-33 % of the tree writer and 33-45 % of the streaming writer, for blocks that are small and
   short-lived (24 bytes on average in the gfortran writer). The string accessors allocate their result twice:
   allocating it once makes the writer run 1.056 times fewer instructions with gfortran, 1.084 with nvfortran
   (what-if 03).
5. **The compilers differ in the cost of a call, not in the calls.** Every procedure is called as often with the three
   compilers; nvfortran's parse runs 281.5 more instructions per input byte than gfortran's, 41 % of them in
   `status_ok`, through its runtime's allocation and string copies; ifx's rendering runs 154.2 more, 61 % of them in
   `escape_href`, whose comparisons of characters ifx compiles into calls of its runtime: comparing the bytes as
   integers makes its rendering run 1.327 times fewer instructions (what-if 06, [Compilers](#compilers)).
6. **cmark runs 3.9-4.8 times fewer instructions in the parse**, 3.5-6.4 times fewer in the rendering and 2.7-3.7 times
   fewer in the writing than the gfortran build, and allocates 0.09-0.18 heap blocks per input byte in its parse
   against 0.29-0.58 ([Against cmark](#against-cmark)).
7. **The work is linear in the size; the memory hierarchy is not.** The instructions per byte stay put from 1 to
   10 MB, but the parse loses 17-20 % of its throughput from 10 to 100 MB, as its heap of 14-15 bytes per input byte
   outgrows the 36 MiB last-level cache ([Scaling](#scaling)).
8. **Six of the experiments together** (01-05 and 08, all on the library alone, conformance unchanged) make the load
   and the parse run 1.615 times fewer instructions with gfortran (1.625 with nvfortran), the rendering 1.278 (1.159)
   and the tree writer 1.446 (1.322). In time, where the two rounds repeat within 5 %: gfortran's rendering 1.32 times faster and its tree writer 1.33 on the generated document, nvfortran's parse 1.31, rendering 1.29 and writer 1.29 on the docs corpus. The [backlog](#backlog) ranks them, with the candidates no experiment
   measured yet.

## After the optimisation

The optimisation plan (szaghi/BARUCH#6) took the backlog below in three phases: the changes without an API (one
allocation per string accessor, byte loops for the line and text scans, the writer's plain runs, `escape_href` on
integers, one compaction per parse), the internal API (trusted reads inside the library, no allocation for a status
that succeeded), then link-time optimisation for `static-gnu`, `escape_html` into the output buffer, the tree's
arrays reserved from the input size and integers written without an internal `write`. Each step was kept when its
instructions reached at least half of the gain its what-if experiment bounded (experiments 01 to 13). The callgrind
sweep run again after the last of them (`profile.sh --all --save`, the same corpora: the docs corpus of sha256
5d648f0c), in instructions per input byte, at the base and now:

| Compiler | Stage | generated | | docs | | spec | |
|---|---|--:|--:|--:|--:|--:|--:|
| gfortran | load | 48.55 | 29.38 | 132.5 | 113.3 | 54.84 | 35.24 |
| gfortran | parse | 480.1 | 278.3 | 349.0 | 192.0 | 302.3 | 174.1 |
| gfortran | render | 130.9 | 60.31 | 120.6 | 49.03 | 79.24 | 40.9 |
| gfortran | write | 724.1 | 382.0 | 541.8 | 282.7 | 415.3 | 235.5 |
| nvfortran | load | 65.97 | 46.5 | 347.8 | 329.1 | 70.84 | 47.64 |
| nvfortran | parse | 761.6 | 401.5 | 546.9 | 280.0 | 457.3 | 252.6 |
| nvfortran | render | 255.5 | 137.8 | 211.9 | 111.3 | 152.0 | 97.02 |
| nvfortran | write | 1602 | 982.1 | 1162 | 676.5 | 911.9 | 583.7 |
| ifx | load | 47.34 | 27.47 | 215.1 | 195.7 | 54.54 | 32.69 |
| ifx | parse | 617.1 | 324.3 | 439.9 | 221.9 | 378.9 | 199.0 |
| ifx | render | 285.2 | 92.2 | 200.9 | 74.18 | 119.0 | 60.96 |
| ifx | write | 1149 | 648.9 | 870.5 | 477.5 | 643.1 | 377.9 |

Each pair is the base, then now. The streaming writer's report: gfortran 544.9 to 461.3, nvfortran 1245 to 1040.0,
ifx 951.8 to 807.5. The load and the parse of the generated document, 528.6 instructions per input byte together with
gfortran at the base, are 29.38 and 278.3 now, under the combined what-if's 327.4 (experiment 09): the trusted reads
went beyond the handle checks experiment 02 removed, and the reservation of the arrays (12) and the steps of the
third phase were not in it. gfortran's and ifx's renderings run less than half of the base's instructions on the
generated and docs corpora (ifx's about a third), nvfortran's a little more than half. The benchmark's baseline after these changes is `2026-11-29-4`
([Performance](/reference/performance#the-baseline)).

The fourth phase reads the strings in place: the renderer and the tree writer append a literal, a destination or a
title from the document's pool to their output (through a 256-entry escape table for the HTML) and ask its length,
its backticks or its first and last character without copying it ([Document](/reference/document#errors)). The
rendering of the generated document allocated 1004380 heap blocks, one per text written, and now allocates 24072
(DHAT, gfortran); its instructions per input byte went from 60.31 to 42.10 with gfortran, 137.8 to 71.77 with
nvfortran and 92.2 to 54.69 with ifx, the tree writer's from 382.0 to 307.7, 982.1 to 662.9 and 648.8 to 477.0
(experiment 14). The parse then keeps the nodes it is done with (a block's text node, a delimiter run all used, the
`[` of a link) for its next ones instead of unlinking them, and the compaction moves the nodes in one loop: the
generated document's parse left 201689 tombstones and leaves 527, and its compaction, 44.86 instructions per input
byte with gfortran, costs 8.59; the parse went from 278.3 to 236.6 (experiment 15, no compaction at all, bounds it at
233.4). Last, the parsers write the tree through internal trusted writes: the handle and link checks of a parse,
3688933 and 863728 calls at v0.1.0, are 527 and 0, and the parse runs 186.8 instructions per input byte with
gfortran, 309.9 with nvfortran and 246.4 with ifx (experiment 16, the checks answering at once, bounded the gain at
207.1, 340.8 and 278.6: the trusted writes also skip the status and the dispatch).

The figures and the tables of this page are computed from the latest summaries (`docs_perf_figures.py`, its
`--tables`): the stage breakdowns, the functions, the extensions, the cache simulations of the three corpora, the
comparison with cmark and the what-if describe the library after the optimisation. The call trees, the allocations and heap peaks (DHAT,
massif), the callers and the matches across compilers were not measured again and are the base's. The prose of the
sections below was written at the base: where a sentence quotes a number its table no longer shows, the table is
the current library. The plan measures the structural costs against cmark again, and rewrites that analysis, at its
gate G4.

## How it is measured

### The profile modes

The fobos modes `profile-gnu`, `profile-nvf` and `profile-intel` build the benchmark driver,
[`src/tests/bench/baruch_bench.F90`](https://github.com/szaghi/BARUCH/blob/main/src/tests/bench/baruch_bench.F90),
into `build/profile/MODE/`. Each keeps the optimisation of the test mode the benchmark times, so a profile describes
the code whose speed [Performance](/reference/performance) reports, and adds the debug information a profiler needs
to name functions and lines:

| Mode | Compiler | Flags | The benchmark's flags |
|---|---|---|---|
| `profile-gnu` | gfortran | `-O3 -funroll-loops -g -fno-omit-frame-pointer` | `-O3 -funroll-loops` |
| `profile-nvf` | nvfortran | `-O4 -fast -gopt` | `-O4 -fast` |
| `profile-intel` | ifx | `-O3 -g -fno-omit-frame-pointer` | `-O3` |

nvfortran's `-gopt` writes the debug information without lowering the optimisation, as `-g` would. The frame
pointer kept by the gfortran and ifx builds lets a sampling profiler walk the stack (the stacks of the nvfortran
build walk without the flag);
without it, the stacks nsys records from the ifx build are broken.

### One stage at a time

```bash
# the parse of the specification, gfortran, instructions by function
bash scripts/profile.sh --mode profile-gnu --corpus spec --stage parse
# the rendering of the generated document, ifx, and the summary stored under scripts/bench/profiles/
bash scripts/profile.sh --mode profile-intel --corpus generated --stage render --save
# the docs corpus with the GFM table extension
bash scripts/profile.sh --mode profile-nvf --corpus docs --docs ~/fortran --stage parse --extension table
```

`profile.sh --help` prints every option. The driver runs the stage once (`--stage STAGE --repeat 1`, after the
untimed setup the stage needs: see [One stage alone](/reference/performance#one-stage-alone)) under
[callgrind](https://valgrind.org/docs/manual/cl-manual.html), valgrind's tool that counts every instruction executed
(Ir) and the calls between functions, in the program and in the shared libraries it calls (libgfortran, the
nvfortran and ifx runtimes, libc). The counts are exact, so the same run counted twice gives the same totals,
whatever else the machine is doing; their price is a slower run (60 times, 63 s against 1.0 s, for the whole
gfortran driver on the generated document). Each stage is one procedure of the library, which the driver calls once:
callgrind zeroes its counters when the procedure is entered and writes them when it returns (`--dump-before` and
`--dump-after` on it), so that the profile holds the stage's instructions and calls alone:

| Stage | Procedure | What it does |
|---|---|---|
| `load` | `markdown_document%load` | the bytes in memory sanitised (UTF-8, line endings) and indexed by line |
| `parse` | `markdown_options%parse` | the indexed source to the tree: blocks, inlines, references, post-process, compaction |
| `render` | `markdown_options%render_html` | the tree to an HTML fragment, into a `character` |
| `write` | `markdown_options%write_markdown` | the tree to Markdown in its recorded style, into a `character` |
| `stream` | the driver's `write_report` | the [streaming writer](/reference/performance#the-streaming-writer) writing its 10 MB report into a file (no `--corpus`) |
| `all` | the whole run | the start of the process and the read of the file included |

The parse column of the benchmark is `load` followed by `parse`. The setup runs outside the collection, and the
stage runs alone: a stage's profile holds no instruction of another, and a sampling profiler (which cannot toggle)
sees the stage alone when the driver runs it many times (`baruch_bench --stage STAGE --repeat N`): on the generated
document, the best times of `--stage load` and `--stage parse` add up to the benchmark's parse column within 10% (the
ratio 1.005 with gfortran, 0.910 with nvfortran, 1.025 with ifx, 2026-11-28, best of 5 on one CPU). A procedure's
symbol depends on the compiler: `__baruch_options_MOD_parse` for gfortran, `baruch_options_parse_` for nvfortran,
`baruch_options_MP_parse_` for ifx; `profile.sh` holds the map and checks the symbol in the driver (`nm`) before the
run.

### The collectors

`--tool` picks what is measured; every tool runs the same driver on the same stage:

| Tool | What it measures | How | What it cannot see |
|---|---|---|---|
| `callgrind` (default) | instructions executed and calls, by function | valgrind, collected inside the stage's procedure | time: an instruction that misses the cache costs as much as one that hits |
| `cachegrind` | first-level data (D1) and last-level (LL) cache misses, mispredicted branches, by function | cachegrind's cache and branch simulation run by callgrind (`--cache-sim=yes --branch-sim=yes`), so that it too collects inside the stage alone | the real machine: two cache levels modelled on the host (D1 48 KiB 12-way, the 36 MiB L3 as LL; no L2), no prefetcher, no out-of-order execution |
| `dhat` | heap blocks and bytes allocated, their mean size and lifetime, by allocation site | valgrind's DHAT; it cannot be restricted to a procedure, so the stage runs once and twice and the summary is the difference: one repetition, its setup cancelled out | the stack and the static data; the allocations of the setup |
| `massif` | the heap at its peak, and the allocation sites holding it | valgrind's massif (threshold 0.1%) on one run of the stage | a peak inside the stage alone: the peak is the run's, the setup's data included (a tree being rendered is on the heap) |
| `nsys` | wall time, as CPU samples by function, self and inclusive | NVIDIA Nsight Systems CPU sampling (user mode) of the stage repeated N times (`--repeat`, default 10), exported to SQLite; only the samples with the stage's procedure on their stack count | functions too short to be sampled often (about 1 sample per ms); the kernel |
| `vtune` | CPU time by function | Intel VTune hotspots, user-mode sampling | nothing here: it does not start under WSL2, where `kernel.yama.ptrace_scope` is 1 (VTune 2026.6 asks for 0) |
| `phases` | instructions by phase of the stage, and by group of functions | callgrind with `--separate-callers=40`: each function is counted apart for each chain of its callers, and its instructions go to the phase of the innermost phase root on the chain | what callgrind cannot see; a chain deeper than 40 frames with no root on it (counted apart, `truncated`: 0 in every run of this page) |
| `callers` | instructions by compiled function, each with the runtime and libc functions it calls, and its calls of the allocation and copy entry points | callgrind's call graph: a function with a Fortran source file owns its instructions and the inclusive instructions of its calls of functions without one | the runtime's own split: a `malloc` and a string copy both charged to the function that asked for them |
| `tree` | the call tree of the stage: each procedure with its inclusive instructions under each chain of callers | the run of `phases`; each chain's instructions added into every procedure on it, from the stage's procedure down (the nodes of 0.5 % or more, 12 levels) | what callgrind cannot see; the procedures under the 0.5 % floor (listed in no row) |

The allocation site of `dhat` and `massif` is the first frame of a stack that is neither an allocator nor a compiler's
runtime (`malloc`, libgfortran's `_gfortran_*`, nvfortran's `pgf90*`, ifx's `for_*`): the line of BARUCH that
allocates, whatever runtime routine it goes through.

Instructions, cache misses and allocations are exact counts: the same run counted twice gives the same numbers on
the same build, in the same environment. The environment matters: it sits on the stack the program starts with, its
size moves the stack's alignment, and with it the instructions of a few copies inside libc. The gfortran parse of
the specification counts 61988383 instructions run from the repository and from a copy of it at a path of 103
bytes, 61988404 from a copy at a path of 99 bytes; the streaming writer's report counts 5171536415 instructions from
the repository and 5172172008 from both copies (1.2 in 10<sup>4</sup>). Between two shells the nvfortran parse of the
generated document counted 7622962090 and 7622978552 instructions (2 in 10<sup>6</sup>). All of it is far below any
difference the page reads, and the summaries of the page were collected from the repository's directory, where
[the sweep](#the-sweep) reproduces them exactly. Sampled time is not exact, and it is there to check that the
instruction counts rank the functions as the clock does.

### The summary

The raw profile stays in `build/profile/out/` (not tracked: about 100 KB to a few MB per run, the paths of the
machine in it); `scripts/profile/summarise.py` reduces it to a table of tab-separated values,
`build/profile/summaries/COMPILER-CORPUS-STAGE.tsv` for callgrind, `COMPILER-CORPUS-STAGE-TOOL.tsv` for the other
tools, which `--save` copies to `scripts/bench/profiles/DATE-...` (never overwriting one: a second the same day is
`-2`). Its header lines (`#`) name the mode and the compiler's version, the corpus (bytes and SHA-256), the stage,
the extensions, the runtime libraries the driver loaded, the profiler's version and the totals; then one row per
entry, the 40 largest, and a row `other` for the rest. The callgrind table:

| Column | Meaning |
|---|---|
| `function` | the symbol, as the compiler names it |
| `object` | the executable or the shared library holding it |
| `exclusive` | the instructions executed in the function itself |
| `inclusive` | those and the instructions of the functions it calls |
| `calls` | the times it was called inside the stage |
| `exclusive/byte`, `inclusive/byte`, `calls/byte` | the same over the bytes of the input document |

The exclusive column adds up to the total collected (the script checks it, within 0.1%). A recursive call is counted
once in the inclusive column; a cycle of functions calling each other counts its members more than once, as
`callgrind_annotate --inclusive=yes` does. The other tables (`summarise.py --help` describes each):

| Tool | Rows | Columns |
|---|---|---|
| `cachegrind` | functions, by instructions | data references, D1 misses, LL misses, branches, mispredicted; the D1 and LL miss rates and the misprediction rate, in % |
| `dhat` | allocation sites, by bytes | blocks, bytes, mean size, mean lifetime (instructions), blocks of short-lived sites (mean lifetime under 500 instructions, DHAT's threshold), per input byte |
| `massif` | allocation sites at the peak, by bytes | bytes, share of the peak, per input byte; the sites under the threshold in one row |
| `nsys` | functions, by self samples | self samples and share, inclusive samples and share |
| `phases` | the phases of the stage (their roots listed in `profile.sh`), a row `rest` (no root on the chain) and a row `truncated`; then the groups and the counted calls | instructions, share of the stage, per input byte; for a counted call, the calls and the calls per input byte |
| `callers` | the compiled functions, by the instructions they own; a row `other` and a row `not owned` (0: checked within 0.1 %) | exclusive, charged and owned instructions, owned share, calls, the calls of each entry point (`alloc`, `copy`), per input byte, owned per call |

The phases of a stage are given by their root procedures, and a function's instructions go to the innermost root on
its chain of callers: a root called from inside another phase counts for its own phase (the reference lookup made
while parsing inlines is the phase `references`, not `inlines`). The phase rows and `rest` add up to the stage's
total (the script checks it). A group sums the exclusive instructions of the functions whose name and object match
it, whatever their phase: `validation` (the handle checks `node_ok`, `kind_ok`, `link_ok`, `line_ok`, `sibling_ok`,
`slot_ok` and the status reset `status_ok`), `accessors` (the typed accessors of the tree: `node_kind`, `parent`,
`next_sibling`, `literal`... without the checks they call), `runtime` (the compiler's library: libgfortran,
nvfortran's libnvf and libnvc, ifx's `for_*` routines), `libc`, `allocator` (`malloc`, `free`, `realloc` and the
compilers' wrappers around them) and `copies` (`memcpy`, `memmove`, `memset` and the compilers' versions). The
groups overlap: the allocator is in libc, its wrappers in the runtime; the copies are in libc or the runtime.

### The sweep

```bash
# every stage of the three corpora and the streaming writer, gfortran, against the committed summaries
bash scripts/profile.sh --all --mode profile-gnu
```

`profile.sh --all` runs callgrind on every stage (load, parse, render, write) of the specification, the generated
document and the docs corpus, and on the streaming writer, four runs at a time, and compares each total with the
committed summary it reproduces (the latest `DATE-COMPILER-CORPUS-STAGE.tsv`): `same`, `DIFFERS` (exit status 1),
or `other corpus` when the input is not the summary's (its SHA-256: the docs corpus is made from repositories that
change, and the committed summaries read the one of SHA-256 `5d648f0c`, kept in `build/bench/corpus/docs.md`). Run
from the repository's directory with that docs corpus, it reproduces the 13 gfortran totals exactly; from a copy of
the repository at another path, the totals that depend on the stack's alignment can move by the amounts above.

## The parse

The benchmark's parse column is two stages: `load` (the bytes sanitised into valid UTF-8 with one kind of line
ending, then indexed by line) and `parse` (the indexed source to the tree). The `phases` tool splits each into the
procedures that do its work: `sanitize`, `index_lines` and `set_source` for the load; for the parse, block parsing
(`parse_blocks`), inline parsing (`parse_inlines`), the link references (`build` and `lookup`), the extensions'
post-process and the compaction of the tree (`compact`, which removes the nodes a phase left as tombstones: run once
after the blocks when they left any, once after the inlines). The figure stacks them, in instructions per input
byte, for each corpus and compiler, without extensions:

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-parse.svg')" alt="The parse of each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: load, block parsing, inline parsing, references, compaction, other">
  <img class="baruch-night" :src="withBase('/infographics/perf-parse-dark.svg')" alt="The parse of each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: load, block parsing, inline parsing, references, compaction, other">
</figure>

Instructions per input byte, load and parse together (Ir/B), then by phase; `attributed` is the share of the two
stages' instructions the named phases hold (the rest is the parse procedure's own setup, a few thousand
instructions):

| Corpus | Compiler | Ir/B | load | blocks | inlines | references | post-process | compaction | attributed |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 209.3 | 35.2 | 86.6 | 64.5 | 0.5 | 0.0 | 22.4 | 99.97 % |
| spec | nvfortran | 300.3 | 47.6 | 123.1 | 108.4 | 0.6 | 0.0 | 20.3 | 99.94 % |
| spec | ifx | 231.7 | 32.7 | 101.2 | 84.7 | 0.7 | 0.0 | 12.2 | 99.94 % |
| generated | gfortran | 307.7 | 29.4 | 86.1 | 141.0 | 6.3 | 0.0 | 44.9 | 100.00 % |
| generated | nvfortran | 448.0 | 46.5 | 123.0 | 219.3 | 18.8 | 0.0 | 40.3 | 100.00 % |
| generated | ifx | 351.7 | 27.5 | 106.5 | 182.7 | 11.6 | 0.0 | 23.5 | 100.00 % |
| docs | gfortran | 305.3 | 113.3 | 47.3 | 109.5 | 1.5 | 0.0 | 33.8 | 100.00 % |
| docs | nvfortran | 609.1 | 329.1 | 68.7 | 177.7 | 2.9 | 0.0 | 30.7 | 100.00 % |
| docs | ifx | 417.6 | 195.7 | 59.7 | 142.3 | 2.1 | 0.0 | 17.9 | 100.00 % |

Inline parsing is the largest phase everywhere: 40-45 % of the load and parse on the specification, 54-60 % on the
generated document, whose paragraphs are dense with emphasis, links and code spans, 43-48 % on the docs corpus. Block
parsing is 13-40 %, the compaction 3-10 %, and the post-process nothing, as no extension is registered. The
references stay under 3.3 %.

The load costs 47-71 instructions per byte when the input is valid UTF-8 (spec, generated), and 2.7 times more
(gfortran; 5.3 times with nvfortran, 4.5 with ifx) on the docs corpus, which is not: one page of the corpus holds
Latin-1 bytes (`Caff\xe8`, 11 invalid bytes at offset 168129 of 6.3 MB). One invalid byte sends the whole document
through StringiFor's repair (`to_valid_utf8`), which walks it a code point at a time: two calls of `utf8_unit_len`
per byte, and one copy of one character per byte (`memcpy` with gfortran, `pgf90_str_copy_klen` with nvfortran,
`for_cpystr` with ifx): the phase `sanitize` costs 97 instructions per byte with gfortran, 306 with nvfortran and 175
with ifx, against 13 for the check alone on valid input (gfortran, generated). On valid input the load is `index_lines`: libgfortran's `scan` over each remaining slice for the next
line ending (34 instructions per byte) and one `index` over the whole text (12).

The same instructions by group, as a share of the load and the parse together (the groups overlap: see
[The summary](#the-summary)):

| Corpus | Compiler | sanitise | index_lines | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 7.9 % | 8.4 % | 6.3 % | 0.5 % | 10.8 % | 13.3 % | 6.6 % | 6.6 % |
| spec | nvfortran | 8.0 % | 7.8 % | 6.8 % | 0.5 % | 34.4 % | 5.1 % | 12.0 % | 1.3 % |
| spec | ifx | 4.6 % | 9.1 % | 7.5 % | 0.5 % | 15.8 % | 9.0 % | 8.2 % | 5.5 % |
| generated | gfortran | 4.2 % | 5.3 % | 8.9 % | 0.3 % | 10.5 % | 8.2 % | 5.4 % | 2.6 % |
| generated | nvfortran | 5.3 % | 5.1 % | 9.4 % | 0.3 % | 32.6 % | 4.3 % | 10.0 % | 1.4 % |
| generated | ifx | 2.0 % | 5.8 % | 10.1 % | 0.3 % | 18.7 % | 4.7 % | 7.5 % | 1.7 % |
| docs | gfortran | 31.8 % | 5.2 % | 6.2 % | 0.4 % | 10.0 % | 11.5 % | 4.0 % | 7.4 % |
| docs | nvfortran | 50.3 % | 3.7 % | 4.8 % | 0.3 % | 47.3 % | 2.0 % | 5.2 % | 0.5 % |
| docs | ifx | 42.0 % | 4.9 % | 5.9 % | 0.3 % | 17.3 % | 3.3 % | 4.8 % | 1.3 % |

The validation of handles and statuses (`node_ok` and `status_ok` above all) is 9-14 % of the instructions, and the
typed accessors that call it 3-8 % more: together 12-20 %, the library reading its own tree through the public
checks. `node_ok` runs about once per input byte (0.97-0.98 calls per byte on the generated document, on all three
compilers: none inlines it), `status_ok` 1.2 times. The compiler's runtime is 19-23 % with gfortran (`scan` and
`index` for the most) and 43-52 % with nvfortran, whose allocation (`pgf90_alloc04a_i8` alone is 9 % of the parse),
string copies and `allocated` inquiries go through libnvf; the allocator is 11-14 % with gfortran, 17-25 % with
nvfortran and 17-23 % with ifx. The number of blocks allocated is nearly the same on every compiler: the
cost of each is what differs (`malloc` is called 0.55-0.59 times per byte in the parse stage).

The 20 functions of the parse stage (load excluded) with the most exclusive instructions, on the generated document,
with their share of the stage, their instructions and calls per input byte:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `__baruch_document_MOD_compact` | baruch_bench | 14.72 % | 40.95 | 9.99e-08 |
| 2 | `__baruch_document_MOD_node_ok` | baruch_bench | 4.77 % | 13.27 | 0.368 |
| 3 | `_gfortran_string_index` | libgfortran.so.5.0.0 | 3.89 % | 10.81 | 0.0217 |
| 4 | `__baruch_blocks_MOD_incorporate_line` | baruch_bench | 3.44 % | 9.56 | 0.023 |
| 5 | `__baruch_document_MOD_clear_node` | baruch_bench | 2.95 % | 8.196 | 0.106 |
| 6 | `__baruch_inlines_MOD_parse_inline` | baruch_bench | 2.80 % | 7.781 | 0.0673 |
| 7 | `__baruch_blocks_state_MOD_find_nonspace` | baruch_bench | 2.70 % | 7.523 | 0.116 |
| 8 | `__baruch_document_MOD_link_ok` | baruch_bench | 2.48 % | 6.91 | 0.0863 |
| 9 | `__baruch_inlines_MOD_add_node` | baruch_bench | 2.47 % | 6.864 | 0.0419 |
| 10 | `__baruch_document_MOD_new_node` | baruch_bench | 2.36 % | 6.558 | 0.0863 |
| 11 | `_int_free` | libc.so.6 | 2.27 % | 6.322 | 0.116 |
| 12 | `__baruch_document_MOD_append_child` | baruch_bench | 2.17 % | 6.04 | 0.0851 |
| 13 | `_gfortran_string_len_trim` | libgfortran.so.5.0.0 | 2.13 % | 5.926 | 0.494 |
| 14 | `__baruch_document_MOD_set_span` | baruch_bench | 2.01 % | 5.592 | 0.0902 |
| 15 | `malloc` | libc.so.6 | 1.72 % | 4.793 | 0.111 |
| 16 | `__baruch_document_MOD_put_string` | baruch_bench | 1.71 % | 4.767 | 0.0636 |
| 17 | `__memcpy_avx_unaligned_erms` | libc.so.6 | 1.68 % | 4.678 | 0.245 |
| 18 | `__baruch_blocks_MOD_try_core_starts` | baruch_bench | 1.59 % | 4.434 | 0.0241 |
| 19 | `__baruch_document_MOD_kind_ok.constprop.0` | baruch_bench | 1.55 % | 4.325 | 0.0672 |
| 20 | `__baruch_blocks_MOD_continue_core` | baruch_bench | 1.55 % | 4.302 | 0.0688 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 14.36 % | 57.65 | 0.267 |
| 2 | `baruch_document_compact_` | baruch_bench | 5.90 % | 23.67 | 9.99e-08 |
| 3 | `baruch_document_node_ok_` | baruch_bench | 4.41 % | 17.69 | 0.368 |
| 4 | `pgf90_alloc04a_i8` | libnvf.so | 3.66 % | 14.69 | 0.119 |
| 5 | `__builtin_va_gparg1` | libnvc.so | 2.93 % | 11.77 | 0.49 |
| 6 | `pgf90_str_index_klen` | libnvf.so | 2.89 % | 11.59 | 0.0217 |
| 7 | `baruch_status_status_ok_` | baruch_bench | 2.49 % | 9.997 | 0.455 |
| 8 | `baruch_inlines_source_byte_` | baruch_bench | 2.48 % | 9.962 | 0.143 |
| 9 | `baruch_document_clear_node_` | baruch_bench | 2.31 % | 9.26 | 0.106 |
| 10 | `baruch_inlines_parse_inline_` | baruch_bench | 2.23 % | 8.952 | 0.0673 |
| 11 | `baruch_document_link_ok_` | baruch_bench | 2.04 % | 8.203 | 0.0863 |
| 12 | `baruch_blocks_incorporate_line_` | baruch_bench | 2.04 % | 8.175 | 0.023 |
| 13 | `_int_free` | libc.so.6 | 1.74 % | 6.982 | 0.129 |
| 14 | `baruch_document_new_node_` | baruch_bench | 1.70 % | 6.817 | 0.0863 |
| 15 | `baruch_blocks_state_find_nonspace_` | baruch_bench | 1.64 % | 6.596 | 0.116 |
| 16 | `pgf90_dealloc03a_i8` | libnvf.so | 1.60 % | 6.429 | 0.117 |
| 17 | `baruch_document_append_child_` | baruch_bench | 1.59 % | 6.381 | 0.0851 |
| 18 | `malloc` | libc.so.6 | 1.45 % | 5.818 | 0.129 |
| 19 | `baruch_document_set_span_` | baruch_bench | 1.42 % | 5.682 | 0.0902 |
| 20 | `baruch_document_kind_ok_` | baruch_bench | 1.35 % | 5.412 | 0.0672 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `for_cpstr_eq` | baruch_bench | 5.76 % | 18.69 | 0.635 |
| 2 | `baruch_document_MP_compact_` | baruch_bench | 5.67 % | 18.39 | 9.99e-08 |
| 3 | `baruch_inlines_MP_add_node_` | baruch_bench | 4.33 % | 14.05 | 0.0605 |
| 4 | `baruch_document_MP_node_ok_` | baruch_bench | 4.09 % | 13.27 | 0.368 |
| 5 | `baruch_document_MP_clear_node_` | baruch_bench | 3.51 % | 11.39 | 0.106 |
| 6 | `baruch_blocks_MP_incorporate_line_` | baruch_bench | 3.03 % | 9.832 | 0.023 |
| 7 | `baruch_inlines_MP_parse_inline_` | baruch_bench | 2.81 % | 9.109 | 0.0673 |
| 8 | `baruch_status_MP_status_ok_` | baruch_bench | 2.80 % | 9.087 | 0.455 |
| 9 | `baruch_document_MP_kind_ok_` | baruch_bench | 2.07 % | 6.724 | 0.0672 |
| 10 | `baruch_blocks_MP_add_text_` | baruch_bench | 1.95 % | 6.329 | 0.0228 |
| 11 | `for_allocate_handle` | baruch_bench | 1.92 % | 6.235 | 0.0904 |
| 12 | `baruch_blocks_MP_try_core_starts_` | baruch_bench | 1.88 % | 6.091 | 0.0241 |
| 13 | `baruch_document_MP_link_ok_` | baruch_bench | 1.84 % | 5.959 | 0.0863 |
| 14 | `baruch_blocks_MP_continue_core_` | baruch_bench | 1.79 % | 5.819 | 0.0688 |
| 15 | `for_cpystr` | baruch_bench | 1.76 % | 5.693 | 0.261 |
| 16 | `for_index` | baruch_bench | 1.75 % | 5.691 | 0.0217 |
| 17 | `baruch_blocks_state_MP_find_nonspace_` | baruch_bench | 1.75 % | 5.686 | 0.116 |
| 18 | `baruch_document_MP_append_child_` | baruch_bench | 1.65 % | 5.36 | 0.0851 |
| 19 | `baruch_document_MP_new_node_` | baruch_bench | 1.65 % | 5.35 | 0.0863 |
| 20 | `baruch_document_MP_set_span_` | baruch_bench | 1.53 % | 4.961 | 0.0902 |

:::

The compaction is the largest single function with gfortran (10 % of the parse in two calls): it renumbers every
node and copies every string into a new pool after each phase that left tombstones, so its cost grows with the tree,
not with the number of nodes removed. `grow_ints_2d` (3 % with gfortran, 42 calls) is the growth of the tree's integer arrays, copied at each
doubling.

### The call tree

`profile.sh --tool tree` keeps, for each function, the chain of its callers (callgrind `--separate-callers=40`, as
the phases do), and adds each chain's instructions into every procedure on it, from the stage's procedure down: the
call tree of the stage, exact (every chain of the parse reaches `parse`; none is cut). The icicle draws it, each row
the calls of the row above, the width of a box its inclusive instructions; the generated document, gfortran:

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-tree-parse.svg')" alt="Icicle chart of the call tree of the parse of the generated document, gfortran: each row the calls of the row above, widths the inclusive instructions">
  <img class="baruch-night" :src="withBase('/infographics/perf-tree-parse-dark.svg')" alt="Icicle chart of the call tree of the parse of the generated document, gfortran: each row the calls of the row above, widths the inclusive instructions">
</figure>

The procedures holding 3 % of the parse or more, with their caller:

| Depth | Procedure | Called from | Inclusive | Ir/B |
|--:|---|---|--:|--:|
| 2 | `parse_inlines` | `parse` | 71.6 % | 343.5 |
| 3 | `parse_block` | `parse_inlines` | 59.3 % | 284.6 |
| 4 | `parse_inline` | `parse_block` | 41.5 % | 199.5 |
| 5 | `handle_delim` | `parse_inline` | 9.8 % | 47.3 |
| 6 | `add_text_node` | `handle_delim` | 8.9 % | 42.9 |
| 7 | `add_node` | `add_text_node` | 6.0 % | 28.9 |
| 5 | `handle_newline` | `parse_inline` | 9.8 % | 47.0 |
| 6 | `add_node` | `handle_newline` | 8.4 % | 40.1 |
| 7 | `new_node` | `add_node` | 3.6 % | 17.5 |
| 5 | `_gfortran_string_scan` | `parse_inline` | 7.5 % | 36.1 |
| 5 | `handle_close_bracket` | `parse_inline` | 6.6 % | 31.8 |
| 6 | `add_link` | `handle_close_bracket` | 4.0 % | 19.4 |
| 5 | `push_bracket` | `parse_inline` | 3.1 % | 14.9 |
| 4 | `merge_texts` | `parse_block` | 4.6 % | 22.1 |
| 4 | `map_lines` | `parse_block` | 4.6 % | 22.0 |
| 4 | `process_emphasis` | `parse_block` | 4.5 % | 21.6 |
| 5 | `insert_emph` | `process_emphasis` | 4.1 % | 19.8 |
| 3 | `compact` | `parse_inlines` | 9.3 % | 44.7 |
| 2 | `parse_blocks` | `parse` | 28.4 % | 136.5 |
| 3 | `incorporate_line` | `parse_blocks` | 26.0 % | 124.8 |
| 4 | `try_core_starts` | `incorporate_line` | 8.4 % | 40.2 |
| 5 | `open_core` | `try_core_starts` | 5.9 % | 28.2 |
| 6 | `close_blocks` | `open_core` | 3.2 % | 15.2 |
| 4 | `add_text` | `incorporate_line` | 7.9 % | 37.8 |
| 5 | `close_blocks` | `add_text` | 4.1 % | 19.9 |
| 6 | `finish_paragraph` | `close_blocks` | 3.9 % | 18.5 |

The inline parsing is 71.6 % of the parse, and `parse_inline`, the loop over the bytes of a paragraph, 41.5 %. Its
largest calls are not the inline syntax but the tree being built: the text runs cut at each delimiter
(`handle_delim`) and each line ending (`handle_newline`), 9.8 % each, are mostly `add_node` (6.0 and 8.4 %), the
node appended to the tree through the checked edits; libgfortran's `scan`, which finds the next special byte of a
text run, is 7.5 %. The compaction after the inlines is 9.3 % and the one after the blocks 2.0 %. The block parsing
(28.4 %) is the line loop, `incorporate_line`, split between opening blocks (`try_core_starts`, 8.4 %) and adding
the text of paragraphs (`add_text`, 7.9 %), each closing the blocks a line ends.

## Rendering

`render_html` walks the tree once (`walk_step`, the same iterator as [the walk](/reference/walk), events entering
and leaving each node) and, for each event, offers it to the extensions' `write_html` hooks and otherwise writes the
core's HTML (`render_core`, a `select case` on the node's kind), escaping texts with `escape_html` and destinations
with `escape_href`, into an output buffer (`put`) whose capacity starts at twice the source and doubles when full;
the result is then copied out of the buffer. The phases: `walk` (`walk_step`), `nodes` (`render_tree`,
`render_core` and its helpers: `code_block`, `plain_text`, `in_tight_list`, `istr`...), `escaping`, `buffer` (`put`,
`cr`), `hooks` (the extensions' `write_html`, none registered here) and `other` (the copy of the result and the
stage's own instructions). The walk is `walk` and `nodes` together: the traversal, and the code that reads each node
to write it.

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-render.svg')" alt="The rendering of each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: the walk, the per-node code, escaping, the output buffer, the extension hooks, other">
  <img class="baruch-night" :src="withBase('/infographics/perf-render-dark.svg')" alt="The rendering of each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: the walk, the per-node code, escaping, the output buffer, the extension hooks, other">
</figure>

Instructions per input byte by phase; `attributed` is the share of the walk, the escaping, the buffer and the hooks;
an event is one call of `render_core` (a node entered or left, or a text), and the buffer allocations are those made
by `put`:

| Corpus | Compiler | Ir/B | walk | nodes | escaping | buffer | hooks | other | attributed | events/B | Ir/event | buffer allocations | per MB of output |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 40.9 | 5.9 | 26.3 | 0.2 | 7.3 | 0.0 | 1.1 | 97.23 % | 0.0408 | 1003 | 0 | 0.00 |
| spec | nvfortran | 97.0 | 7.7 | 53.8 | 0.5 | 34.9 | 0.0 | 0.2 | 99.79 % | 0.0408 | 2379 | 0 | 0.00 |
| spec | ifx | 61.0 | 8.8 | 39.8 | 0.3 | 10.9 | 0.0 | 1.1 | 98.13 % | 0.0408 | 1495 | 0 | 0.00 |
| generated | gfortran | 60.3 | 13.0 | 38.5 | 3.1 | 5.6 | 0.0 | 0.1 | 99.79 % | 0.0870 | 693 | 0 | 0.00 |
| generated | nvfortran | 137.8 | 16.9 | 86.8 | 6.5 | 27.4 | 0.0 | 0.2 | 99.87 % | 0.0870 | 1584 | 0 | 0.00 |
| generated | ifx | 92.2 | 19.5 | 60.8 | 3.8 | 8.0 | 0.0 | 0.1 | 99.86 % | 0.0870 | 1059 | 0 | 0.00 |
| docs | gfortran | 49.0 | 8.7 | 34.2 | 1.3 | 4.7 | 0.0 | 0.1 | 99.73 % | 0.0590 | 831 | 0 | 0.00 |
| docs | nvfortran | 111.3 | 11.3 | 73.9 | 2.7 | 23.2 | 0.0 | 0.2 | 99.83 % | 0.0590 | 1887 | 0 | 0.00 |
| docs | ifx | 74.2 | 13.1 | 52.5 | 1.5 | 6.9 | 0.0 | 0.1 | 99.82 % | 0.0590 | 1258 | 0 | 0.00 |

Since the escaping writes into the buffer (szaghi/BARUCH#6, step 3.2), most of the rendering is the walk and the
per-node code, 5.9 to 19.5 and 26.3 to 86.8 instructions per input byte of the 40.9 to 137.8, then the buffer (4.7
to 34.9: most with nvfortran); the escaping's own procedures are 0.2 to 6.5. An event costs 693 to 1003 instructions with gfortran,
1059 to 1495 with ifx and 1584 to 2379 with nvfortran. The buffer never grows: its first
capacity, twice the source, holds every HTML of the three corpora (1.11-1.18 bytes of HTML per input byte), so 0
reallocations per MB of output on the three compilers. The hooks cost nothing here, no extension being registered
([Extensions](#extensions) measures them).

The groups, as shares of the rendering:

| Corpus | Compiler | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 0.0 % | 4.5 % | 2.4 % | 27.0 % | 17.5 % | 9.5 % |
| spec | nvfortran | 0.0 % | 3.0 % | 60.2 % | 7.3 % | 20.3 % | 0.0 % |
| spec | ifx | 0.0 % | 3.5 % | 26.7 % | 17.0 % | 25.7 % | 6.4 % |
| generated | gfortran | 0.0 % | 5.7 % | 0.5 % | 26.3 % | 21.5 % | 4.8 % |
| generated | nvfortran | 0.0 % | 3.9 % | 52.5 % | 9.0 % | 24.5 % | 0.0 % |
| generated | ifx | 0.0 % | 4.3 % | 24.1 % | 15.2 % | 29.0 % | 2.6 % |
| docs | gfortran | 0.0 % | 5.6 % | 0.5 % | 27.9 % | 22.4 % | 5.4 % |
| docs | nvfortran | 0.0 % | 3.9 % | 54.5 % | 9.4 % | 25.8 % | 0.0 % |
| docs | ifx | 0.0 % | 4.3 % | 25.4 % | 16.6 % | 30.6 % | 3.3 % |

Each event reads its node through the checked accessors: validation and accessors are 24-30 % of
the rendering with gfortran, 19-23 % with nvfortran, 17-20 % with ifx; `node_ok` runs 0.36 times per input
byte on the generated document (0.17 on the specification, 0.25 on the docs corpus), on all three compilers. Every string is copied before it is escaped: `literal`, `destination`, `title` return a new allocatable
string, and `literal` alone is 15 % of the gfortran rendering of the generated document (inclusive); `escape_html`
and `escape_href` allocate their result too. `istr`, the integer written
into an ordered list's `start` or a heading's id through an internal `write`, costs about 9000 instructions a call.

ifx renders the generated document with more instructions than nvfortran (285 against 256 per byte) because of one
function: `escape_href` tests each byte of a destination against the letter and digit ranges (`c >= 'a' .and. c <=
'z'`), and ifx compiles each comparison of two characters into a call of its runtime (`for_cpstr_le`,
`for_cpstr_ge`: 0.6 calls each per input byte, 22 % of the stage). gfortran and nvfortran compare the bytes inline.

The 10 functions of the rendering with the most exclusive instructions, generated document:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `__baruch_html_MOD_put_escaped` | baruch_bench | 13.49 % | 8.135 | 0.0346 |
| 2 | `__baruch_walk_MOD_walk_step` | baruch_bench | 11.64 % | 7.021 | 0.0877 |
| 3 | `_int_free` | libc.so.6 | 8.98 % | 5.418 | 0.1 |
| 4 | `__baruch_html_MOD_render_tree` | baruch_bench | 8.30 % | 5.006 | 9.99e-08 |
| 5 | `malloc` | libc.so.6 | 7.31 % | 4.408 | 0.1 |
| 6 | `__baruch_html_MOD_render_core` | baruch_bench | 7.25 % | 4.373 | 0.0871 |
| 7 | `__baruch_html_MOD_put` | baruch_bench | 6.78 % | 4.089 | 0.0974 |
| 8 | `free` | libc.so.6 | 5.16 % | 3.111 | 0.1 |
| 9 | `go_to.1` | baruch_bench | 4.98 % | 3.001 | 0.0861 |
| 10 | `__baruch_html_MOD_escape_href` | baruch_bench | 4.81 % | 2.904 | 0.00412 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 28.38 % | 39.12 | 0.188 |
| 2 | `pgf90_alloc04a_i8` | libnvf.so | 8.10 % | 11.17 | 0.0909 |
| 3 | `__builtin_va_gparg1` | libnvc.so | 6.77 % | 9.334 | 0.392 |
| 4 | `baruch_walk_walk_step_` | baruch_bench | 5.23 % | 7.215 | 0.0877 |
| 5 | `baruch_html_put_escaped_` | baruch_bench | 4.56 % | 6.282 | 0.0346 |
| 6 | `baruch_html_escape_href_` | baruch_bench | 4.10 % | 5.655 | 0.00412 |
| 7 | `_int_free` | libc.so.6 | 3.74 % | 5.158 | 0.0955 |
| 8 | `pgf90_dealloc03a_i8` | libnvf.so | 3.63 % | 5.001 | 0.0909 |
| 9 | `baruch_html_render_core_` | baruch_bench | 3.36 % | 4.632 | 0.0871 |
| 10 | `baruch_html_put_` | baruch_bench | 3.27 % | 4.501 | 0.0978 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `baruch_walk_MP_walk_step_` | baruch_bench | 9.82 % | 9.054 | 0.0877 |
| 2 | `baruch_html_MP_render_core_` | baruch_bench | 7.24 % | 6.676 | 0.0871 |
| 3 | `for_allocate_handle` | baruch_bench | 6.80 % | 6.274 | 0.0909 |
| 4 | `baruch_html_MP_put_escaped_` | baruch_bench | 6.66 % | 6.142 | 0.0346 |
| 5 | `baruch_html_MP_render_tree_` | baruch_bench | 5.51 % | 5.078 | 9.99e-08 |
| 6 | `_int_free` | libc.so.6 | 5.33 % | 4.91 | 0.0909 |
| 7 | `baruch_html_MP_put_` | baruch_bench | 5.20 % | 4.794 | 0.0978 |
| 8 | `baruch_document_MP_literal_trusted_` | baruch_bench | 4.80 % | 4.424 | 0.0316 |
| 9 | `malloc` | libc.so.6 | 4.44 % | 4.092 | 0.0909 |
| 10 | `for_cpystr` | baruch_bench | 4.30 % | 3.969 | 0.183 |

:::

## Writing

### The tree writer

`write_markdown` walks the tree over its links (`enter_block`, `leave_block`, and for the inline content of each
block a pass over its nodes, `inline_pass`, with `enter_inline` and `leave_inline`), and for each text decides which
characters must be escaped so that the parser reads the same tree back (`escape_text`, `escape_markdown`, and
`fence_line` for the fences of code blocks); after choosing the emphasis delimiters it reads them back with the
parser's algorithm (`emphasis_reads_back` and the checks of flanking and clashes around it) and, when they would not
read back, tries other choices, one more pass over the block per choice. The phases: `traversal` (the walk, the
inline passes and the code that writes each node), `escaping`, `read-back` (the checks), `output` (the buffer: `put`,
`put_raw`, `emit_text`, `emit_line`, the container prefixes), `style` (the recorded style read back: list markers,
setext or ATX, fences, indentation, blank lines, the emphasis pre-pass that chooses the delimiters) and `hooks`
(`offer`, which hands every node to the extensions' `write_markdown`: none registered, the loop alone).

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-write.svg')" alt="The tree writer on each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: traversal, escaping, read-back checks, output, style, hooks, other">
  <img class="baruch-night" :src="withBase('/infographics/perf-write-dark.svg')" alt="The tree writer on each corpus by phase, instructions per input byte, for gfortran, nvfortran and ifx: traversal, escaping, read-back checks, output, style, hooks, other">
</figure>

Instructions per input byte by phase; the escaping cost per text byte divides the escaping and the read-back checks
by the bytes of the text nodes' literals; the retries are the passes of the search for other delimiters (gfortran's
and nvfortran's counts: ifx inlines the search and its calls cannot be counted); the buffer allocations are those
made by `put` and `ensure`, per MB of Markdown written:

| Corpus | Compiler | Ir/B | traversal | escaping | read-back | output | style | hooks | other | attributed | escaping Ir per text byte | retries | buffer allocations per MB |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 235.5 | 60.0 | 85.9 | 3.7 | 52.4 | 28.9 | 4.5 | 0.0 | 100.00 % | 189.7 | 0 | 1111 |
| spec | nvfortran | 583.7 | 155.8 | 176.8 | 6.0 | 118.3 | 110.2 | 16.5 | 0.0 | 100.00 % | 387.0 | 0 | 1111 |
| spec | ifx | 377.9 | 102.2 | 131.5 | 7.8 | 56.3 | 69.7 | 10.5 | 0.0 | 100.00 % | 294.8 | 0 | 1111 |
| generated | gfortran | 382.0 | 113.4 | 92.8 | 48.9 | 55.1 | 62.4 | 9.4 | 0.0 | 100.00 % | 214.0 | 0 | 2401 |
| generated | nvfortran | 982.1 | 345.4 | 157.3 | 85.5 | 129.5 | 230.1 | 34.3 | 0.0 | 100.00 % | 366.6 | 0 | 2401 |
| generated | ifx | 648.9 | 187.5 | 151.0 | 98.5 | 62.7 | 127.3 | 21.9 | 0.0 | 100.00 % | 376.8 | 0 | 2401 |
| docs | gfortran | 282.7 | 88.2 | 76.9 | 13.1 | 52.3 | 45.3 | 6.9 | 0.0 | 100.00 % | 131.1 | 3 | 2857 |
| docs | nvfortran | 676.5 | 245.4 | 120.5 | 14.2 | 116.3 | 154.9 | 25.2 | 0.0 | 100.00 % | 196.2 | 3 | 2857 |
| docs | ifx | 477.5 | 151.6 | 128.9 | 27.9 | 56.8 | 96.1 | 16.1 | 0.0 | 100.00 % | 228.4 | 0 | 2857 |

The writer is the slowest stage on every compiler: 415-724 instructions per input byte with gfortran, against
357-529 for the load and the parse together and 79-131 for the rendering. Its phases are all named (100 %), and none
dominates: on the generated document with gfortran the traversal is 37 %, the escaping 16 %, the read-back checks
11 % (1 % on the specification, whose emphasis is sparse), the output 18 %, the style 17 %, the hooks' empty loop
1.3 %. Escaping costs 175-294 instructions per byte of text with gfortran, 278-504 with nvfortran, 303-513 with ifx.
The search for other delimiters almost never runs: 0 retries on the specification and the generated document, 3
blocks on the docs corpus.

| Corpus | Compiler | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 0.0 % | 4.5 % | 2.4 % | 27.0 % | 17.5 % | 9.5 % |
| spec | nvfortran | 0.0 % | 3.0 % | 60.2 % | 7.3 % | 20.3 % | 0.0 % |
| spec | ifx | 0.0 % | 3.5 % | 26.7 % | 17.0 % | 25.7 % | 6.4 % |
| generated | gfortran | 0.0 % | 5.7 % | 0.5 % | 26.3 % | 21.5 % | 4.8 % |
| generated | nvfortran | 0.0 % | 3.9 % | 52.5 % | 9.0 % | 24.5 % | 0.0 % |
| generated | ifx | 0.0 % | 4.3 % | 24.1 % | 15.2 % | 29.0 % | 2.6 % |
| docs | gfortran | 0.0 % | 5.6 % | 0.5 % | 27.9 % | 22.4 % | 5.4 % |
| docs | nvfortran | 0.0 % | 3.9 % | 54.5 % | 9.4 % | 25.8 % | 0.0 % |
| docs | ifx | 0.0 % | 4.3 % | 25.4 % | 16.6 % | 30.6 % | 3.3 % |

The groups say why every phase is expensive. The allocator is 23-32 % of the writer on every compiler, more than in the
parse or the rendering: the escaped text is appended about one call per text byte (`put_raw` and `put`, 0.68 and 0.71
calls per input byte on the generated document), and the inline content of each block has its own buffer, grown from
empty (2401 allocations per MB written on the generated document). The tree is read through the checked accessors
twice as often as by the parse: `node_ok` runs 2.1-2.2 times per input byte (0.97 in the parse), and validation and accessors are
19-28 % of the gfortran writer. libgfortran's `index` (1.4 calls per input byte: a character looked up in a set) is
8 % of it.

The 10 functions of the tree writer with the most exclusive instructions, generated document:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `__baruch_html_MOD_put_escaped` | baruch_bench | 13.49 % | 8.135 | 0.0346 |
| 2 | `__baruch_walk_MOD_walk_step` | baruch_bench | 11.64 % | 7.021 | 0.0877 |
| 3 | `_int_free` | libc.so.6 | 8.98 % | 5.418 | 0.1 |
| 4 | `__baruch_html_MOD_render_tree` | baruch_bench | 8.30 % | 5.006 | 9.99e-08 |
| 5 | `malloc` | libc.so.6 | 7.31 % | 4.408 | 0.1 |
| 6 | `__baruch_html_MOD_render_core` | baruch_bench | 7.25 % | 4.373 | 0.0871 |
| 7 | `__baruch_html_MOD_put` | baruch_bench | 6.78 % | 4.089 | 0.0974 |
| 8 | `free` | libc.so.6 | 5.16 % | 3.111 | 0.1 |
| 9 | `go_to.1` | baruch_bench | 4.98 % | 3.001 | 0.0861 |
| 10 | `__baruch_html_MOD_escape_href` | baruch_bench | 4.81 % | 2.904 | 0.00412 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 28.38 % | 39.12 | 0.188 |
| 2 | `pgf90_alloc04a_i8` | libnvf.so | 8.10 % | 11.17 | 0.0909 |
| 3 | `__builtin_va_gparg1` | libnvc.so | 6.77 % | 9.334 | 0.392 |
| 4 | `baruch_walk_walk_step_` | baruch_bench | 5.23 % | 7.215 | 0.0877 |
| 5 | `baruch_html_put_escaped_` | baruch_bench | 4.56 % | 6.282 | 0.0346 |
| 6 | `baruch_html_escape_href_` | baruch_bench | 4.10 % | 5.655 | 0.00412 |
| 7 | `_int_free` | libc.so.6 | 3.74 % | 5.158 | 0.0955 |
| 8 | `pgf90_dealloc03a_i8` | libnvf.so | 3.63 % | 5.001 | 0.0909 |
| 9 | `baruch_html_render_core_` | baruch_bench | 3.36 % | 4.632 | 0.0871 |
| 10 | `baruch_html_put_` | baruch_bench | 3.27 % | 4.501 | 0.0978 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `baruch_walk_MP_walk_step_` | baruch_bench | 9.82 % | 9.054 | 0.0877 |
| 2 | `baruch_html_MP_render_core_` | baruch_bench | 7.24 % | 6.676 | 0.0871 |
| 3 | `for_allocate_handle` | baruch_bench | 6.80 % | 6.274 | 0.0909 |
| 4 | `baruch_html_MP_put_escaped_` | baruch_bench | 6.66 % | 6.142 | 0.0346 |
| 5 | `baruch_html_MP_render_tree_` | baruch_bench | 5.51 % | 5.078 | 9.99e-08 |
| 6 | `_int_free` | libc.so.6 | 5.33 % | 4.91 | 0.0909 |
| 7 | `baruch_html_MP_put_` | baruch_bench | 5.20 % | 4.794 | 0.0978 |
| 8 | `baruch_document_MP_literal_trusted_` | baruch_bench | 4.80 % | 4.424 | 0.0316 |
| 9 | `malloc` | libc.so.6 | 4.44 % | 4.092 | 0.0909 |
| 10 | `for_cpystr` | baruch_bench | 4.30 % | 3.969 | 0.183 |

:::

#### The call tree

The tree writer on the generated document, gfortran, drawn as the parse's call tree above (a procedure that calls
one other with all its instructions shares its box: `write_markdown_character › write_markdown_document`):

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-tree-write.svg')" alt="Icicle chart of the call tree of the tree writer on the generated document, gfortran: each row the calls of the row above, widths the inclusive instructions">
  <img class="baruch-night" :src="withBase('/infographics/perf-tree-write-dark.svg')" alt="Icicle chart of the call tree of the tree writer on the generated document, gfortran: each row the calls of the row above, widths the inclusive instructions">
</figure>

| Depth | Procedure | Called from | Inclusive | Ir/B |
|--:|---|---|--:|--:|
| 2 | `write_markdown_document` | `write_markdown_character` | 100.0 % | 724.1 |
| 3 | `enter_block` | `write_markdown_document` | 94.0 % | 680.6 |
| 4 | `write_inline_lines` | `enter_block` | 78.9 % | 571.2 |
| 5 | `inline_content` | `write_inline_lines` | 75.6 % | 547.5 |
| 6 | `inline_pass` | `inline_content` | 71.7 % | 519.1 |
| 7 | `enter_inline` | `inline_pass` | 38.7 % | 280.2 |
| 8 | `escape_text` | `enter_inline` | 25.2 % | 182.7 |
| 7 | `prepass` | `inline_pass` | 20.9 % | 151.4 |
| 8 | `next_in_range` | `prepass` | 6.0 % | 43.3 |
| 8 | `literal` | `prepass` | 3.1 % | 22.8 |
| 7 | `leave_inline` | `inline_pass` | 9.6 % | 69.7 |
| 8 | `finish_link` | `leave_inline` | 4.9 % | 35.6 |
| 6 | `emphasis_reads_back` | `inline_content` | 3.1 % | 22.1 |
| 5 | `emit_text` | `write_inline_lines` | 3.2 % | 22.9 |
| 4 | `item_padding` | `enter_block` | 4.8 % | 35.0 |
| 5 | `column` | `item_padding` | 3.9 % | 28.2 |
| 3 | `build` | `write_markdown_document` | 4.5 % | 32.6 |

The inline content of the paragraphs and headings is 75.6 % of the writer, and its pass over the inline nodes,
`inline_pass`, 71.7 %: entering each inline node (`enter_inline`, 38.7 %, of which the escaping of texts,
`escape_text`, 25.2 %), the pre-pass that chooses the emphasis delimiters of a block before it is written
(`prepass`, 20.9 %) and leaving each node (`leave_inline`, 9.6 %: the links' destinations and titles,
`finish_link`). The read-back checks of the emphasis (`emphasis_reads_back`) are 3.1 %. At the block level, the
padding of list items (`item_padding`, 4.8 %, most of it `column`, which measures the line written so far) and the
reference map rebuilt for the writer (`build`, 4.5 %) are the rest.

### The streaming writer

The [streaming writer](/reference/stream) writes the driver's report (9.49 MB: 4602 headings, 27600 paragraphs, 23000
lists with 55200 items, 4600 code blocks, a table of 100000 rows) block by block, flushing after each. Its phases are
the procedures of each block kind (what a call does, the escaping of its text included), the flushes (`output`: the
buffer written line by line, then `flush`) and the opening and closing of the file (`session`); into a file, and
into `/dev/null` (`--sink null`: the writer has no `character` sink, so `/dev/null` stands for the writer without
the disk).

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-stream.svg')" alt="The streaming writer writing its report by block kind, instructions per byte written, for gfortran, nvfortran and ifx, into a file and into /dev/null: headings, paragraphs, lists, code blocks, the table, the flushes, other">
  <img class="baruch-night" :src="withBase('/infographics/perf-stream-dark.svg')" alt="The streaming writer writing its report by block kind, instructions per byte written, for gfortran, nvfortran and ifx, into a file and into /dev/null: headings, paragraphs, lists, code blocks, the table, the flushes, other">
</figure>

Instructions per byte written, by phase; the rest (0.06-0.6 %) is the driver's loop that hands the report's
content to the writer:

| Compiler | Sink | Ir/B | heading | paragraph | list | code_block | table | flush | session | attributed |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| gfortran | file | 461.0 | 4.85 | 84.47 | 50.45 | 20.93 | 274.03 | 23.00 | 0.00 | 99.30 % |
| gfortran | null | 460.6 | 4.84 | 84.45 | 50.10 | 20.96 | 274.03 | 23.00 | 0.00 | 99.30 % |
| nvfortran | file | 1040.0 | 10.88 | 188.68 | 45.97 | 52.90 | 636.88 | 103.91 | 0.05 | 99.93 % |
| nvfortran | null | 1040.0 | 10.88 | 188.68 | 45.97 | 52.90 | 636.89 | 103.91 | 0.05 | 99.93 % |
| ifx | file | 807.5 | 8.82 | 143.40 | 30.16 | 31.28 | 541.53 | 51.47 | 0.00 | 99.90 % |
| ifx | null | 807.4 | 8.82 | 143.40 | 30.16 | 31.28 | 541.53 | 51.47 | 0.00 | 99.90 % |

Instructions per block (a list counts once and once per item; a flush is one of the 173603 that write: gfortran
calls `output` only then, nvfortran and ifx also 55200 times with nothing to write):

| Compiler | Sink | Ir per heading | Ir per paragraph | Ir per list or item | Ir per code block | Ir per table row | Ir per flush |
|---|---|--:|--:|--:|--:|--:|--:|
| gfortran | file | 9997 | 29045 | 8006 | 43179 | 26006 | 1257 |
| gfortran | null | 9987 | 29037 | 7951 | 43239 | 26006 | 1257 |
| nvfortran | file | 22446 | 64874 | 7295 | 109129 | 60440 | 5680 |
| nvfortran | null | 22446 | 64874 | 7295 | 109129 | 60441 | 5680 |
| ifx | file | 18182 | 49308 | 4786 | 64530 | 51391 | 2814 |
| ifx | null | 18182 | 49308 | 4786 | 64530 | 51391 | 2814 |

The table is most of the instructions (274.03 of 461.0 per byte with gfortran): 100000 rows at 26006 instructions
each with gfortran (60440 with nvfortran, 51391 with ifx), each row's 4 cells escaped and joined; a paragraph costs
29045, a heading 9997. Each
text goes through the tree writer's escaping (`escape_markdown`), whose own code is 19-29 % of the instructions, and
the allocator is 29-36 %:

| Compiler | Sink | validation | accessors | runtime | libc | allocator | copies | escaping | lines | buffer |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| gfortran | file | 0.3 % | 0.0 % | 16.3 % | 52.9 % | 42.8 % | 8.1 % | 20.8 % | 3.4 % | 0.2 % |
| gfortran | null | 0.3 % | 0.0 % | 16.3 % | 52.9 % | 42.7 % | 8.1 % | 20.8 % | 3.4 % | 0.2 % |
| nvfortran | file | 0.4 % | 0.0 % | 54.1 % | 25.6 % | 40.2 % | 9.7 % | 13.5 % | 2.3 % | 0.1 % |
| nvfortran | null | 0.4 % | 0.0 % | 54.1 % | 25.6 % | 40.2 % | 9.7 % | 13.5 % | 2.3 % | 0.1 % |
| ifx | file | 0.3 % | 0.0 % | 46.3 % | 17.5 % | 34.5 % | 4.2 % | 15.6 % | 2.2 % | 0.1 % |
| ifx | null | 0.3 % | 0.0 % | 46.3 % | 17.5 % | 34.5 % | 4.2 % | 15.6 % | 2.2 % | 0.1 % |

The flushes are 4.2 % of the instructions with gfortran (1257 per flush), 8.3 % with nvfortran, 5.4 % with ifx:
`output` writes the buffer a line at a time through the runtime's formatted `write`. A file and `/dev/null` cost the
same instructions (within 0.03 %): what the disk costs is in the kernel, which callgrind does not see. The clock
does: the report is written at 25.7 MB/s into a file and 27.6 MB/s into `/dev/null` by the gfortran build, 11.3 and
11.4 MB/s by nvfortran's, 14.5 and 16.3 MB/s by ifx's (`scripts/bench/baselines/2026-11-28-2.tsv`, a machine at load
10): the disk is 1-11 % of the time.

## Extensions

Each of the 15 built-in extensions registered alone on the docs corpus, all 15 together, and `noop`, the driver's own
extension (`src/tests/bench/baruch_bench_noop.F90`, `baruch_bench --extension noop`) whose every hook answers "not
mine": it parses and renders the same tree and the same HTML as no extension, so what it adds is the interface
alone, the parser offering each line to `block_start` and each trigger byte to `inline_start` (it declares `|`, `$`
and `~`), the renderer each event to `write_html`. callgrind totals of the parse (the load excluded) and of the
rendering, over the same stage without extensions:

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-extensions.svg')" alt="The cost of each extension registered alone on the docs corpus, all 15 together and the no-op extension, gfortran: parse and render instructions per input byte over the run without extensions">
  <img class="baruch-night" :src="withBase('/infographics/perf-extensions-dark.svg')" alt="The cost of each extension registered alone on the docs corpus, all 15 together and the no-op extension, gfortran: parse and render instructions per input byte over the run without extensions">
</figure>

The instructions of each stage over the same stage without extensions, docs corpus:

| Extension | gfortran parse | gfortran render | nvfortran parse | nvfortran render | ifx parse | ifx render |
|---|--:|--:|--:|--:|--:|--:|
| table | +85.2 % | +120.4 % | +99.2 % | +105.2 % | +94.1 % | +113.6 % |
| strikethrough | +1.9 % | +36.8 % | +2.6 % | +36.8 % | +2.6 % | +41.9 % |
| tasklist | +5.9 % | +36.6 % | +6.5 % | +36.3 % | +7.3 % | +42.1 % |
| autolink | +49.4 % | +23.7 % | +67.1 % | +30.4 % | +59.5 % | +33.9 % |
| alert | +19.7 % | +36.6 % | +13.8 % | +36.2 % | +11.0 % | +41.5 % |
| footnote | +12.6 % | +38.2 % | +12.8 % | +38.4 % | +14.0 % | +43.9 % |
| container | +22.9 % | +37.1 % | +17.4 % | +37.2 % | +21.7 % | +41.5 % |
| math | +6.7 % | +44.3 % | +6.9 % | +44.3 % | +7.7 % | +49.6 % |
| frontmatter | +1.8 % | +35.8 % | +2.3 % | +36.7 % | +2.5 % | +41.7 % |
| anchor | +23.2 % | +37.3 % | +17.5 % | +37.3 % | +15.2 % | +42.7 % |
| attrs | +39.8 % | +90.5 % | +40.6 % | +70.6 % | +36.6 % | +90.9 % |
| import | +5.7 % | +44.9 % | +14.0 % | +43.7 % | +11.6 % | +47.5 % |
| toc | +2.3 % | +2219.5 % | +5.8 % | +1798.2 % | +7.9 % | +2005.7 % |
| fence_title | +8.7 % | +59.3 % | +13.6 % | +64.9 % | +14.8 % | +77.1 % |
| underline | +24.7 % | +36.8 % | +18.5 % | +36.8 % | +16.5 % | +41.9 % |
| all 15 | +242.5 % | +3014.8 % | +293.1 % | +2506.4 % | +291.7 % | +2862.5 % |
| noop | +4.1 % | +23.6 % | +4.9 % | +30.2 % | +6.4 % | +33.8 % |

Every extension with a `write_html` of its own costs the rendering at least 14.5 % with gfortran (19 % with
nvfortran, 15 % with ifx), whatever it parses: its hook is offered every event and tests the node's kind (the no-op's
dispatch alone is 9.5 %); the autolink, which has none and keeps the interface's default, costs 10-16 %. The parse
is cheaper to extend: 1-14 % for most, attrs 20-23 %, the autolink 30-38 %, the GFM table 57-60 % (with one more
compaction of the tree, 364 M instructions with gfortran: the paragraphs it turns into tables leave tombstones). One
number is not the extension's own cost:

- **toc, +745 to +949 % of the rendering**, is the concatenation: each `[[toc]]` of the corpus's pages lists every
  heading of the whole 6.3 MB document, as a page's would list its own (`toc_write_html`, with `slugify` and `link`
  per heading: 89 % of the rendering). The work is proportional to the HTML written, not quadratic.

The container extension cost +103 to +115 % of the rendering until szaghi/BARUCH#7: each `::: code-group` numbered its
tabs by walking the document from the root up to itself (`tabs`, 45 % of the rendering in 8 calls), so the rendering
was quadratic in the number of groups (100 groups in twice the bytes of 50: 3.94 times the overhead). The groups are
now numbered once per parse, in the extension's `post_process`, and its row above is measured after the fix: the
rendering of the docs corpus with the containers went from 252.7 to 138.7 instructions per input byte with gfortran (`tabs`
under 1 %), the same HTML bytes, and the parse pays the numbering pass (+12.6 % over none, +11.7 % before).

The 15 overheads added one by one against the 15 together:

| Compiler | sum of the 15 alone, parse | all 15 together, parse | difference | sum alone, render | together, render | difference |
|---|--:|--:|--:|--:|--:|--:|
| gfortran | 596.3 Ir/B | 465.6 Ir/B | -130.7 Ir/B | 1420.9 Ir/B | 1478.2 Ir/B | +57.3 Ir/B |
| nvfortran | 948.0 Ir/B | 820.9 Ir/B | -127.2 Ir/B | 2730.6 Ir/B | 2790.0 Ir/B | +59.5 Ir/B |
| ifx | 716.7 Ir/B | 647.3 Ir/B | -69.4 Ir/B | 2043.9 Ir/B | 2123.3 Ir/B | +79.4 Ir/B |

Together the parse costs 70-134 instructions per byte less than the sum: the extensions whose post-process leaves
tombstones (alert, anchor, attrs, table, underline) each add a third compaction of the tree when alone (212 M
instructions with gfortran, 364 M for the table, which also removes paragraphs), and the 15 together add one, which
accounts for the whole gfortran difference (193 against 59 instructions per byte of compaction). The rendering costs
58-79 per byte more together: the nodes of one extension are offered to the hooks of the others registered before
it, which a run with that extension alone does not do.

The no-op extension against none, by phase (the parse's extra instructions all fall in block and inline parsing: the
column `blocks + inlines`); per line divides the block phase's extra by the lines of the source, per `block_start`
call by the calls the no-op received, per trigger the inline phase's extra by the `inline_start` calls (none on the
specification and the generated document, which hold no `|`, `$` or `~` in inline content), per rendered event the
rendering's extra by the `write_html` calls:

| Corpus | Compiler | per line | per block_start call | per trigger | per rendered event | blocks + inlines / parse delta | parse over none | render over none |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 95.1 | 185.8 | - | 196.0 | 100.0 % | +2.74 % | +19.54 % |
| spec | nvfortran | 163.0 | 318.5 | - | 570.0 | 100.1 % | +3.15 % | +23.95 % |
| spec | ifx | 133.2 | 260.2 | - | 425.0 | 99.9 % | +3.31 % | +28.43 % |
| generated | gfortran | 202.8 | 193.3 | - | 196.0 | 99.9 % | +1.83 % | +28.29 % |
| generated | nvfortran | 339.5 | 323.6 | - | 570.0 | 100.0 % | +2.03 % | +35.99 % |
| generated | ifx | 281.4 | 268.2 | - | 425.0 | 100.0 % | +2.12 % | +40.12 % |
| docs | gfortran | 185.5 | 188.4 | 312.2 | 196.0 | 100.0 % | +4.11 % | +23.57 % |
| docs | nvfortran | 315.8 | 320.8 | 549.7 | 570.0 | 100.0 % | +4.89 % | +30.20 % |
| docs | ifx | 258.9 | 263.0 | 658.4 | 425.0 | 100.0 % | +6.44 % | +33.79 % |

The dispatch costs 185.8 to 193.3 instructions per `block_start` offered with gfortran (260-270 with ifx, 315-325
with nvfortran), 312.2 to 658.4 per trigger byte (the text run is cut there and resumed after the hook declines), and 195 per
rendered event with gfortran, 425 with ifx and 570 with nvfortran: a polymorphic call with its arguments, and the
hook's assignment of its empty result. With no extension
the loops run zero times; one extension that claims nothing adds 1.83 to 6.44 % to the parse and 19.54 to 40.12 % to
the rendering (the core's rendering being cheaper since szaghi/BARUCH#6, the same dispatch is a larger share).

## Memory

What a document costs in memory, and how much of the time goes to the allocator and to copies. Four instruments,
each on one repetition of each stage: `dhat` counts the heap blocks and bytes the stage allocates (the stage run once
and twice, the difference kept: its setup cancelled out), by allocation site; `massif` measures the heap at the
peak of a run of the stage, the setup's data included (the tree being rendered is on the heap); the `phases` groups
give the instructions of the allocator (`malloc`, `free` and the compilers' wrappers) and of the copies (`memcpy`,
`memmove`, `memset` and the compilers' versions); `callers` charges each compiled function with the runtime and libc
functions it calls, and counts its calls of the allocation and copy entry points (`malloc` for gfortran,
`pgf90_alloc*` for nvfortran, `for_alloc*` for ifx; `memcpy`, `pgf90_str_copy*`, `for_cpystr`).

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-memory.svg')" alt="Heap blocks allocated per input byte by each stage, load, parse, render and write, for each corpus and gfortran, nvfortran and ifx, with the peak heap of the run per input byte">
  <img class="baruch-night" :src="withBase('/infographics/perf-memory-dark.svg')" alt="Heap blocks allocated per input byte by each stage, load, parse, render and write, for each corpus and gfortran, nvfortran and ifx, with the peak heap of the run per input byte">
</figure>

Per input byte (per byte written for the streaming writer, whose input is its report): heap blocks and bytes
allocated by one repetition of the stage, the mean block, the blocks at short-lived sites (mean lifetime under 500
instructions), the allocator and the copies as shares of the stage's instructions, the peak heap of the run, and
the share of the bytes allocated that the summary's listed sites (the 40 largest by bytes and the 40 largest by
blocks) hold:

| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | allocator + copies | peak heap, B/B | sites named |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| generated | gfortran | load | 2.897e-06 | 3.18 | 1099241 B | 3 % | 0.0 % | 1.9 % | 1.9 % | 3.19 | 100.0 % |
| generated | gfortran | parse | 0.5801 | 42.6 | 73 B | 77 % | 6.0 % | 2.7 % | 8.7 % | 14.73 | 100.0 % |
| generated | gfortran | render | 0.1904 | 8.67 | 46 B | 43 % | 21.5 % | 4.8 % | 26.3 % | 14.13 | 100.0 % |
| generated | gfortran | write | 1.367 | 32.6 | 24 B | 66 % | 39.0 % | 4.1 % | 43.1 % | 14.81 | 97.6 % |
| generated | nvfortran | load | 2.897e-06 | 3.19 | 1100091 B | 3 % | 0.0 % | 3.5 % | 3.5 % | 3.19 | 100.0 % |
| generated | nvfortran | parse | 0.5848 | 60.5 | 104 B | 56 % | 11.2 % | 1.2 % | 12.4 % | 14.74 | 99.6 % |
| generated | nvfortran | render | 0.1783 | 11.4 | 64 B | 2 % | 24.5 % | 0.0 % | 24.5 % | 14.74 | 100.0 % |
| generated | nvfortran | write | 1.44 | 68.3 | 47 B | 22 % | 41.5 % | 0.3 % | 41.9 % | 14.74 | 93.0 % |
| generated | ifx | load | 2.897e-06 | 3.18 | 1099281 B | 3 % | 0.0 % | 2.0 % | 2.0 % | 3.19 | 100.0 % |
| generated | ifx | parse | 0.5458 | 63.6 | 117 B | 68 % | 8.2 % | 1.7 % | 9.8 % | 14.72 | 99.8 % |
| generated | ifx | render | 0.1688 | 13 | 77 B | 3 % | 29.0 % | 2.6 % | 31.6 % | 14.72 | 100.0 % |
| generated | ifx | write | 1.198 | 72.7 | 61 B | 28 % | 44.2 % | 2.1 % | 46.3 % | 14.72 | 93.1 % |
| report | gfortran | stream | 1.355 | 46.1 | 34 B | 45 % | 42.8 % | 8.1 % | 50.9 % | 1.60 | 99.6 % |
| report | nvfortran | stream | 1.153 | 60.2 | 52 B | 10 % | 40.2 % | 9.7 % | 49.9 % | 3.26 | 97.2 % |
| report | ifx | stream | 0.9287 | 58.2 | 63 B | 20 % | 34.5 % | 4.2 % | 38.7 % | 2.16 | 97.4 % |

::: details The specification and the docs corpus

| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | allocator + copies | peak heap, B/B | sites named |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | load | 0.0001414 | 3.41 | 24118 B | 3 % | 0.1 % | 14.2 % | 14.3 % | 3.52 | 100.0 % |
| spec | gfortran | parse | 0.3265 | 27.1 | 83 B | 74 % | 8.0 % | 5.0 % | 13.0 % | 11.81 | 100.0 % |
| spec | gfortran | render | 0.1236 | 9 | 73 B | 40 % | 17.5 % | 9.5 % | 27.0 % | 11.81 | 100.0 % |
| spec | gfortran | write | 0.829 | 23.7 | 29 B | 68 % | 38.9 % | 5.1 % | 44.0 % | 11.81 | 98.8 % |
| spec | nvfortran | load | 0.0001414 | 3.42 | 24150 B | 3 % | 0.1 % | 3.4 % | 3.6 % | 3.55 | 100.0 % |
| spec | nvfortran | parse | 0.3265 | 37 | 113 B | 53 % | 14.2 % | 0.9 % | 15.0 % | 11.86 | 99.9 % |
| spec | nvfortran | render | 0.111 | 9.67 | 87 B | 1 % | 20.3 % | 0.0 % | 20.3 % | 11.86 | 100.0 % |
| spec | nvfortran | write | 0.7841 | 43.3 | 55 B | 16 % | 38.5 % | 0.9 % | 39.4 % | 11.86 | 95.3 % |
| spec | ifx | load | 0.0001414 | 3.42 | 24158 B | 3 % | 0.1 % | 15.3 % | 15.4 % | 3.44 | 100.0 % |
| spec | ifx | parse | 0.2879 | 38.1 | 132 B | 60 % | 9.5 % | 3.8 % | 13.4 % | 11.74 | 100.0 % |
| spec | ifx | render | 0.1011 | 10 | 99 B | 1 % | 25.7 % | 6.4 % | 32.1 % | 11.74 | 100.0 % |
| spec | ifx | write | 0.6546 | 45.6 | 70 B | 28 % | 41.8 % | 3.0 % | 44.8 % | 11.74 | 95.9 % |

| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | allocator + copies | peak heap, B/B | sites named |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| docs | gfortran | load | 4.897e-06 | 4.14 | 845996 B | 3 % | 0.0 % | 14.5 % | 14.5 % | 3.15 | 100.0 % |
| docs | gfortran | parse | 0.4101 | 38.4 | 94 B | 75 % | 6.3 % | 3.2 % | 9.5 % | 13.21 | 100.0 % |
| docs | gfortran | render | 0.1849 | 17.3 | 94 B | 45 % | 22.4 % | 5.4 % | 27.9 % | 12.51 | 100.0 % |
| docs | gfortran | write | 0.9082 | 26.6 | 29 B | 64 % | 35.2 % | 3.8 % | 39.0 % | 12.93 | 99.3 % |
| docs | nvfortran | load | 4.897e-06 | 4.15 | 846539 B | 3 % | 0.0 % | 0.0 % | 0.0 % | 3.15 | 100.0 % |
| docs | nvfortran | parse | 0.4105 | 51.1 | 124 B | 54 % | 11.3 % | 1.1 % | 12.4 % | 13.28 | 100.0 % |
| docs | nvfortran | render | 0.1619 | 13.2 | 82 B | 1 % | 25.8 % | 0.0 % | 25.8 % | 13.28 | 100.0 % |
| docs | nvfortran | write | 0.9207 | 51.7 | 56 B | 18 % | 39.6 % | 0.5 % | 40.1 % | 13.28 | 95.4 % |
| docs | ifx | load | 4.897e-06 | 4.14 | 846036 B | 3 % | 0.0 % | 0.2 % | 0.2 % | 3.14 | 100.0 % |
| docs | ifx | parse | 0.3885 | 53.1 | 137 B | 57 % | 9.1 % | 2.2 % | 11.2 % | 13.21 | 100.0 % |
| docs | ifx | render | 0.1507 | 14.2 | 94 B | 1 % | 30.6 % | 3.3 % | 33.9 % | 13.21 | 100.0 % |
| docs | ifx | write | 0.8076 | 55.7 | 69 B | 32 % | 41.2 % | 2.1 % | 43.3 % | 13.21 | 95.2 % |

:::

The load allocates almost nothing (29 blocks for the generated document: the sanitised copy of the input and the
line index, 3.2 bytes per input byte). On the generated document the parse allocates 0.55-0.58 blocks per input byte
on every compiler (0.29-0.41 on the other corpora), 43 bytes per input byte with gfortran and 61-64 with nvfortran and
ifx, whose blocks are larger; the rendering 0.17-0.19 blocks, the tree writer 1.2-1.4 (0.65-0.92 on the other
corpora), and the streaming writer 0.9-1.4 per byte written. The allocator and the copies
together are 19-29 % of the parse, 18-34 % of the rendering, 27-33 % of the tree writer and 33-45 % of the streaming
writer. Most blocks are tiny and short-lived: the mean block of the tree writer is 24 bytes with gfortran, and three quarters
of the gfortran parse's blocks (74-77 %) live under 500 instructions.

One site makes 77 % of the parse's blocks: `status_ok` (`baruch_status.F90:40`), which sets the caller's optional
`errmsg` to `''` on success. An allocatable deferred-length `errmsg` assigned `''` is allocated anew, one block of 1
byte with gfortran, 32 with nvfortran, 41 with ifx, and the parser asks for `errmsg` in its internal calls: 4.46
million blocks for the 10 MB document, 0.446 per input byte on all three compilers (14 and 18 bytes per input byte
with nvfortran and ifx). With the runtime it calls, `status_ok` owns 6.7 % of the gfortran parse, 19.3 % of the
nvfortran parse and 16.7 % of the ifx parse. The rendering and the writers allocate at other sites: the accessors that
return a string (`literal`, `get_string`, `source_slice`, `destination`, `title`) allocate their result, most of them
twice (the `value = ''` that starts each, then the value: `literal` makes two blocks per call on every compiler,
gfortran charging both to its first line); the tree writer's
`offer` starts its result `''` once per node (0.10 blocks per input byte). The 10 sites of the parse and of the tree
writer allocating the most blocks, generated document:

The parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

The tree writer:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

::: details nvfortran and ifx

nvfortran, parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

nvfortran, write:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

ifx, parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

ifx, write:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok (baruch_status.F90:40)` | 4461424 | 0.446 | 4461424 | 0.446 | 1 |
| 2 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1135)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 3 | `__baruch_document_MOD_literal (baruch_document.F90:970)` | 125034 | 0.0125 | 8527789 | 0.852 | 68.2 |
| 4 | `__baruch_document_MOD_get_string (baruch_document.F90:1514)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 5 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1101)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 6 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1018)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 7 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 8 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 9 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1131)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 10 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:323)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |

:::

Who pays for the allocator and the copies: the compiled functions calling the allocation and copy entry points most
often, with the instructions of the runtime and libc functions they call (charged) and their whole cost (own: their
instructions and the charged ones), generated document, gfortran:

The parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

The tree writer:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

::: details nvfortran and ifx

nvfortran, parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

nvfortran, write:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

ifx, parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

ifx, write:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_status_MOD_status_ok` | 0.446 | 0 | 3.90 % | 6.72 % |
| 2 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 0.69 % | 1.25 % |
| 3 | `__baruch_document_MOD_literal` | 0.0125 | 0.00625 | 0.62 % | 0.75 % |
| 4 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 0.50 % | 0.73 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 0.52 % | 0.59 % |
| 6 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 0.62 % | 1.17 % |
| 7 | `__baruch_document_MOD_grow_ints` | 1.26e-05 | 0 | 0.73 % | 0.84 % |
| 8 | `__baruch_document_MOD_grow_ints_2d` | 4.2e-06 | 0 | 0.81 % | 4.09 % |
| 9 | `__baruch_document_MOD_put_string` | 3e-06 | 0.0636 | 0.49 % | 1.48 % |
| 10 | `__baruch_document_MOD_compact` | 1.6e-06 | 2e-07 | 0.04 % | 10.40 % |

:::

The heap at the peak of a parse is 13-15 bytes per input byte on every compiler (140.6 MiB for the 10 MB document): the
tree's arrays and its string pool (the document's storage, in `baruch_document.F90`, with the compaction's new copy of
the arrays while it runs), and three copies of the input, each one byte per byte: the driver's buffer, the document's
sanitised source, and the inline parser's own copy (`baruch_inlines.F90:203`). The block parser makes a fourth copy
(`baruch_blocks.F90:113`), freed before the peak; the document's `source` accessor copies the whole source when it is
called (2 bytes per input byte in the parse). The storage per node is 174-264 bytes: the arrays grow by doubling, so
the figure holds their spare capacity too, and the spec's small tree the most of it:

| Corpus | Compiler | peak heap of the parse | per input byte | nodes | document storage at the peak | per node | input copies at the peak |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 2.3 MiB | 11.81 | 6465 | 1.6 MiB | 264 B | 3.00 B/B |
| spec | nvfortran | 2.3 MiB | 11.86 | 6465 | 1.6 MiB | 264 B | 3.14 B/B |
| spec | ifx | 2.3 MiB | 11.74 | 6465 | 1.6 MiB | 264 B | 3.02 B/B |
| generated | gfortran | 140.6 MiB | 14.73 | 662040 | 109.8 MiB | 174 B | 3.00 B/B |
| generated | nvfortran | 140.7 MiB | 14.74 | 662040 | 109.9 MiB | 174 B | 3.00 B/B |
| generated | ifx | 140.6 MiB | 14.72 | 662040 | 109.8 MiB | 174 B | 3.00 B/B |
| docs | gfortran | 79.7 MiB | 13.21 | 313202 | 60.7 MiB | 203 B | 3.00 B/B |
| docs | nvfortran | 80.2 MiB | 13.28 | 313202 | 61.1 MiB | 205 B | 3.00 B/B |
| docs | ifx | 79.7 MiB | 13.21 | 313202 | 60.7 MiB | 203 B | 3.00 B/B |

The peaks of the other stages differ little: the rendering's output buffer starts at twice the source and the
result is a copy of it, the writer's output and its buffers are of the size of the input (12-15 bytes per input
byte in all, the peaks of every stage in the table above).

## Scaling

Throughput against input size, and the cache behaviour behind it. `bench.sh --sizes 0.1,1,10,100` times the three
stages on the generated document cut at each size (`generate.py --bytes`, the same seed: the 10 MB one is the
generated corpus of the other sections), best of 5 in each run, bound to one CPU, with the peak resident memory of
the driver (`max RSS`, GNU time); the page takes the best of three runs, and the next best to check the repeat.
`profile.sh --tool cachegrind` simulates the caches on every stage of the three corpora and of the 1 MB cut
(`--corpus generated-1MB`): valgrind runs on 1-10 MB inputs, the 100 MB one is timed only.

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-scaling.svg')" alt="Throughput of the parse, the rendering and the writing against the size of the generated document, 0.1, 1, 10 and 100 MB, for gfortran, nvfortran and ifx, in MB/s">
  <img class="baruch-night" :src="withBase('/infographics/perf-scaling-dark.svg')" alt="Throughput of the parse, the rendering and the writing against the size of the generated document, 0.1, 1, 10 and 100 MB, for gfortran, nvfortran and ifx, in MB/s">
</figure>

MB/s at each size, the ratio of the times of consecutive sizes (10 for a linear stage: the sizes grow ten times),
and the difference of the two best runs, at 10 MB and up and below (D4: a timing claim needs them within 5 %):

| Compiler | Stage | 0.1 MB | 1 MB | 10 MB | 100 MB | 0.1 to 1 | 1 to 10 | 10 to 100 | repeat, 10 MB and up | repeat, smaller |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| gfortran | parse | 39.4 | 36.3 | 31.4 | 25.0 | 10.47 | 11.48 | 12.55 | 2.8 % | 1.0 % |
| gfortran | render | 140.0 | 132.7 | 125.8 | 110.7 | 10.18 | 10.48 | 11.35 | 9.9 % | 4.1 % |
| gfortran | write | 27.3 | 26.5 | 22.7 | 21.3 | 9.94 | 11.59 | 10.65 | 5.7 % | 12.8 % |
| nvfortran | parse | 25.5 | 23.6 | 20.7 | 17.1 | 10.43 | 11.32 | 12.09 | 4.3 % | 10.2 % |
| nvfortran | render | 95.8 | 92.1 | 77.2 | 72.9 | 10.04 | 11.85 | 10.58 | 5.5 % | 0.2 % |
| nvfortran | write | 13.4 | 12.5 | 10.9 | 10.6 | 10.35 | 11.39 | 10.27 | 4.7 % | 8.8 % |
| ifx | parse | 31.3 | 30.5 | 25.7 | 20.6 | 9.90 | 11.79 | 12.46 | 3.9 % | 2.0 % |
| ifx | render | 87.3 | 82.8 | 76.2 | 65.2 | 10.18 | 10.79 | 11.68 | 4.6 % | 0.9 % |
| ifx | write | 19.8 | 19.4 | 15.9 | 15.8 | 9.85 | 12.12 | 10.05 | 3.1 % | 14.4 % |

The ratios are 9.8-12.6. The rendering and the writing stay within 8-12 at every step (ifx's writer 12.1 from 1 to
10 MB, where its runs below 10 MB differ by 14 %: noise). The parse does not, from 10 to 100 MB on all three
compilers (12.1-12.6): its throughput falls by 17-20 % there (31.4 to 25.0 MB/s with gfortran, 20.7 to 17.1 with
nvfortran, 25.7 to 20.6 with ifx), and by 33-37 % from 0.1 to 100 MB. The term that is not linear is the memory
hierarchy, not the work: the parse's instructions per byte do not grow with the size, its last-level cache misses do
(the cache simulation below), as its heap of 14-15 bytes per input byte outgrows the 36 MiB last level between 1 and
10 MB. The rendering and the writing lose 20-25 % from 0.1 to 100 MB, the most of it past 1 MB. At 100 MB the driver peaks at 1986-2010 MB
resident, 20 bytes per input byte (the input, the tree, the 110 MB of HTML and the Markdown), 5 % of the 43 GB that
WSL2 gives: about 2 GB of Markdown would fit.

The peak resident memory of the driver, which holds the input, the tree, the HTML and the Markdown of a repetition:

| Compiler | max RSS at 0.1 MB | max RSS at 1 MB | max RSS at 10 MB | max RSS at 100 MB | per input MB at the largest |
|---|--:|--:|--:|--:|--:|
| gfortran | 6 MB | 25 MB | 179 MB | 2006 MB | 20.06 |
| nvfortran | 10 MB | 29 MB | 199 MB | 2010 MB | 20.10 |
| ifx | 8 MB | 26 MB | 169 MB | 1986 MB | 19.86 |

Cache simulation per stage, generated document at 1 and 10 MB (cachegrind's model of the host: D1 48 KiB, the
36 MiB L3 as the last level): instructions per byte, the D1 misses per data reference, the last-level (LL) misses
per reference (instruction and data), the mispredicted branches per branch, and the misses per input byte:

| Corpus | Compiler | Stage | Ir/B | D1 miss % | LL miss % | mispredict % | D1 misses/B | LL misses/B |
|---|---|---|--:|--:|--:|--:|--:|--:|
| generated-1MB | gfortran | load | 53.0 | 1.21 | 0.1137 | 0.25 | 0.22 | 0.0812 |
| generated-1MB | gfortran | parse | 490.7 | 0.57 | 0.0283 | 3.22 | 1.44 | 0.2100 |
| generated-1MB | gfortran | render | 130.8 | 0.21 | 0.0196 | 5.79 | 0.12 | 0.0365 |
| generated-1MB | gfortran | write | 724.6 | 0.08 | 0.0017 | 3.60 | 0.25 | 0.0174 |
| generated-1MB | nvfortran | load | 66.0 | 1.60 | 0.1019 | 0.26 | 0.22 | 0.0814 |
| generated-1MB | nvfortran | parse | 761.7 | 0.41 | 0.0193 | 2.74 | 1.42 | 0.2142 |
| generated-1MB | nvfortran | render | 256.2 | 0.09 | 0.0049 | 3.17 | 0.11 | 0.0185 |
| generated-1MB | nvfortran | write | 1598.0 | 0.04 | 0.0011 | 2.25 | 0.31 | 0.0261 |
| generated-1MB | ifx | load | 51.8 | 1.25 | 0.1167 | 0.22 | 0.22 | 0.0811 |
| generated-1MB | ifx | parse | 625.5 | 0.47 | 0.0217 | 2.36 | 1.47 | 0.2040 |
| generated-1MB | ifx | render | 285.1 | 0.10 | 0.0047 | 2.63 | 0.12 | 0.0187 |
| generated-1MB | ifx | write | 1149.1 | 0.35 | 0.0016 | 2.23 | 1.80 | 0.0272 |
| generated | gfortran | load | 29.4 | 4.84 | 0.1926 | 1.13 | 0.22 | 0.0654 |
| generated | gfortran | parse | 278.3 | 0.47 | 0.1035 | 4.93 | 0.68 | 0.4373 |
| generated | gfortran | render | 60.3 | 0.36 | 0.0839 | 7.30 | 0.10 | 0.0745 |
| generated | gfortran | write | 382.0 | 0.15 | 0.0256 | 5.17 | 0.23 | 0.1376 |
| generated | nvfortran | load | 46.5 | 1.51 | 0.1070 | 0.40 | 0.22 | 0.0654 |
| generated | nvfortran | parse | 401.5 | 0.36 | 0.0741 | 3.93 | 0.68 | 0.4377 |
| generated | nvfortran | render | 137.8 | 0.18 | 0.0379 | 4.24 | 0.10 | 0.0747 |
| generated | nvfortran | write | 982.1 | 0.07 | 0.0101 | 2.92 | 0.27 | 0.1408 |
| generated | ifx | load | 27.5 | 6.32 | 0.2111 | 0.57 | 0.22 | 0.0654 |
| generated | ifx | parse | 324.3 | 0.47 | 0.0902 | 4.33 | 0.74 | 0.4366 |
| generated | ifx | render | 92.2 | 0.23 | 0.0538 | 5.08 | 0.11 | 0.0746 |
| generated | ifx | write | 648.9 | 0.13 | 0.0155 | 3.07 | 0.34 | 0.1408 |

::: details The specification, the docs corpus and the streaming writer

| Corpus | Compiler | Stage | Ir/B | D1 miss % | LL miss % | mispredict % | D1 misses/B | LL misses/B |
|---|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | load | 35.2 | 1.57 | 0.1711 | 1.38 | 0.23 | 0.0850 |
| spec | gfortran | parse | 174.1 | 0.44 | 0.0365 | 3.89 | 0.44 | 0.0997 |
| spec | gfortran | render | 40.9 | 0.42 | 0.0235 | 6.90 | 0.08 | 0.0142 |
| spec | gfortran | write | 235.5 | 0.17 | 0.0068 | 4.64 | 0.16 | 0.0223 |
| spec | nvfortran | load | 47.6 | 1.54 | 0.1376 | 0.88 | 0.23 | 0.0861 |
| spec | nvfortran | parse | 252.6 | 0.37 | 0.0261 | 3.47 | 0.44 | 0.0975 |
| spec | nvfortran | render | 97.0 | 0.20 | 0.0195 | 5.74 | 0.08 | 0.0270 |
| spec | nvfortran | write | 583.7 | 0.07 | 0.0040 | 3.08 | 0.17 | 0.0328 |
| spec | ifx | load | 32.7 | 1.70 | 0.1834 | 0.78 | 0.23 | 0.0844 |
| spec | ifx | parse | 199.0 | 0.41 | 0.0349 | 3.30 | 0.45 | 0.1081 |
| spec | ifx | render | 61.0 | 0.28 | 0.0214 | 6.24 | 0.09 | 0.0195 |
| spec | ifx | write | 377.9 | 0.12 | 0.0055 | 2.95 | 0.18 | 0.0288 |
| docs | gfortran | load | 113.3 | 0.95 | 0.0474 | 0.24 | 0.22 | 0.0647 |
| docs | gfortran | parse | 192.0 | 0.58 | 0.0882 | 4.30 | 0.57 | 0.2564 |
| docs | gfortran | render | 49.0 | 0.44 | 0.0755 | 7.45 | 0.10 | 0.0538 |
| docs | gfortran | write | 282.7 | 0.20 | 0.0216 | 4.71 | 0.22 | 0.0846 |
| docs | nvfortran | load | 329.1 | 0.16 | 0.0171 | 0.12 | 0.22 | 0.0804 |
| docs | nvfortran | parse | 280.0 | 0.45 | 0.0617 | 3.46 | 0.57 | 0.2519 |
| docs | nvfortran | render | 111.3 | 0.21 | 0.0335 | 4.96 | 0.10 | 0.0532 |
| docs | nvfortran | write | 676.5 | 0.10 | 0.0089 | 2.94 | 0.27 | 0.0851 |
| docs | ifx | load | 195.7 | 0.38 | 0.0255 | 0.16 | 0.22 | 0.0647 |
| docs | ifx | parse | 221.9 | 0.58 | 0.0776 | 3.52 | 0.62 | 0.2557 |
| docs | ifx | render | 74.2 | 0.28 | 0.0500 | 6.10 | 0.10 | 0.0551 |
| docs | ifx | write | 477.5 | 0.17 | 0.0125 | 2.92 | 0.31 | 0.0828 |
| report | gfortran | stream | 544.9 | 0.03 | 0.0000 | 4.20 | 0.06 | 0.0002 |
| report | nvfortran | stream | 1245.0 | 0.06 | 0.0007 | 2.53 | 0.35 | 0.0124 |
| report | ifx | stream | 951.7 | 0.06 | 0.0000 | 3.52 | 0.24 | 0.0003 |

:::

The caches hold almost everything: under 3 % of the data references miss the first level (the load, which streams
over the input, 1.2-2.8 %; the writers 0.04-0.35 %), and under 0.12 % of all references miss the last level.
What changes with the size is the last level in the parse: 0.20-0.21 misses per input byte at 1 MB and 0.82-0.83 at
10 MB on every compiler, four times more, as the parse's heap (14-15 bytes per input byte, [Memory](#memory): 14 MiB
at 1 MB, 140 MiB at 10 MB) outgrows the 36 MiB last level; the rendering's (0.02-0.04 to 0.075) and the writer's
(0.017-0.027 to 0.14) grow too, from smaller counts. The instructions per byte stay put (the parse 480-491 with
gfortran at both sizes): the parse slows with the size because of where its data are, not because it does more.
Branches are predicted well: 2-4 % mispredicted in the parse and the writers, 2.6-6.5 % in the rendering (its
`select case` on each node's kind), under 0.7 % in the load.

## Compilers

Why the same source runs 1.6 times slower with nvfortran and about 1.3 times with ifx than with gfortran. The
`callers` profiles of the three builds are matched procedure by procedure (`profile.sh --match`,
`summarise.py --tool match`): gfortran's `__MODULE_MOD_PROC` (and its clones `PROC.constprop.0`...), ifx's
`MODULE_MP_PROC_` and nvfortran's `MODULE_PROC_` are reduced to one name, and each procedure owns its instructions and
those of the runtime and libc functions it calls, so that a string copy done by libnvf counts for the procedure that
asked for it. A procedure one compiler inlines appears in its caller's cost on that compiler (gfortran's internal
procedures, named `PROC.N`, are not matched to the others' and stay apart).

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-compilers.svg')" alt="Instructions per input byte of each stage, load, parse, render, write and the streaming writer, on the generated document for gfortran, nvfortran and ifx, split into the procedures that make the largest nvfortran-gfortran differences (their own instructions and the runtime they call)">
  <img class="baruch-night" :src="withBase('/infographics/perf-compilers-dark.svg')" alt="Instructions per input byte of each stage, load, parse, render, write and the streaming writer, on the generated document for gfortran, nvfortran and ifx, split into the procedures that make the largest nvfortran-gfortran differences (their own instructions and the runtime they call)">
</figure>

Instructions per input byte of each build, the gap of nvfortran and of ifx over gfortran, and how many procedures,
the largest differences first, explain 80 % of it (their differences can add up to more than the gap: some
procedures cost less on the slower build):

| Corpus | Stage | gfortran Ir/B | nvfortran Ir/B | ifx Ir/B | nvfortran - gfortran | procedures for 80 % | they explain | ifx - gfortran | procedures for 80 % | they explain |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | load | 54.8 | 70.8 | 54.5 | +16.0 | 2 | 119.1 % | -0.3 | 0 | 100.0 % |
| spec | parse | 302.3 | 457.3 | 378.9 | +154.9 | 7 | 80.4 % | +76.6 | 6 | 84.2 % |
| spec | render | 79.2 | 152.0 | 119.0 | +72.8 | 5 | 85.2 % | +39.8 | 6 | 84.0 % |
| spec | write | 415.3 | 911.9 | 643.1 | +496.6 | 13 | 80.1 % | +227.8 | 17 | 81.7 % |
| generated | load | 48.6 | 66.0 | 47.3 | +17.4 | 2 | 92.9 % | -1.2 | 0 | 100.0 % |
| generated | parse | 480.1 | 761.6 | 617.1 | +281.5 | 7 | 82.0 % | +137.1 | 5 | 85.0 % |
| generated | render | 130.9 | 255.5 | 285.2 | +124.6 | 6 | 81.2 % | +154.2 | 4 | 82.9 % |
| generated | write | 724.1 | 1602.5 | 1149.3 | +878.3 | 13 | 80.1 % | +425.2 | 19 | 81.0 % |
| docs | load | 132.5 | 347.8 | 215.1 | +215.2 | 2 | 91.9 % | +82.5 | 2 | 96.8 % |
| docs | parse | 349.0 | 546.9 | 439.9 | +197.9 | 7 | 83.5 % | +90.9 | 4 | 81.1 % |
| docs | render | 120.6 | 211.9 | 200.9 | +91.3 | 4 | 88.1 % | +80.3 | 3 | 83.6 % |
| docs | write | 541.8 | 1162.4 | 870.5 | +620.6 | 12 | 80.5 % | +328.7 | 16 | 80.9 % |
| report | stream | 544.9 | 1245.0 | 951.8 | +700.0 | 6 | 80.5 % | +406.8 | 6 | 83.9 % |

The procedures that explain each gap on the generated document (the report for the streaming writer), with their
difference in instructions per input byte:

- **generated load nvfortran over gfortran**: `stringifor_utf8::utf8_first_error` +9.6, `baruch_input::index_lines` +6.6 (92.9 % of +17.4 Ir/B)
- **generated load ifx over gfortran**: no gap, ifx runs fewer instructions (-1.2 Ir/B)
- **generated parse nvfortran over gfortran**: `baruch_status::status_ok` +114.9, `baruch_document::node_ok` +31.8, `baruch_document::reserve_nodes` +21.3, `baruch_document_compact_copy_string` +18.5, `baruch_document::put_string` +15.7, `baruch_document::append_child` +14.9, `baruch_blocks::lines_text` +13.6 (82.0 % of +281.5 Ir/B)
- **generated parse ifx over gfortran**: `baruch_status::status_ok` +70.9, `baruch_document::node_ok` +14.3, `baruch_document::append_child` +11.6, `baruch_inlines::parse_inline` +9.9, `baruch_document::set_span` +9.9 (85.0 % of +137.1 Ir/B)
- **generated render nvfortran over gfortran**: `baruch_document::literal` +24.8, `baruch_html::escape_html` +21.2, `baruch_document::get_string` +20.3, `baruch_html::put` +19.9, `baruch_html::render_core` +9.1, `baruch_status::status_ok` +5.8 (81.2 % of +124.6 Ir/B)
- **generated render ifx over gfortran**: `baruch_html::escape_href` +93.8, `baruch_document::literal` +12.3, `baruch_html::escape_html` +11.4, `baruch_html::render_core` +10.4 (82.9 % of +154.2 Ir/B)
- **generated write nvfortran over gfortran**: `baruch_writer::put` +137.3, `baruch_document::source_slice` +126.2, `baruch_document::literal` +78.3, `baruch_document::get_string` +66.1, `baruch_writer::escape_text` +60.7, `baruch_writer::inline_content` +51.2, `baruch_status::status_ok` +37.4, `baruch_document::node_ok` +33.0, `baruch_writer::enter_inline` +27.9, `baruch_writer::column` +25.4, `baruch_writer::offer` +24.9, `baruch_writer::emit_line` +18.3, `baruch_writer::title_text` +16.9 (80.1 % of +878.3 Ir/B)
- **generated write ifx over gfortran**: `baruch_writer::put_raw` +40.3, `baruch_document::literal` +40.1, `baruch_writer::escape_text` +38.9, `baruch_status::status_ok` +33.3, `baruch_document::source_slice` +30.3, `baruch_writer::emphasis_reads_back` +22.7, `baruch_document::get_string` +20.7, `baruch_writer::enter_inline` +17.9, `baruch_writer::match_brackets` +15.6, `baruch_writer::offer` +12.5, `baruch_writer::put` +12.1, `baruch_blocks_scan::is_ascii_punctuation` +8.8, `baruch_writer::next_in_range` +8.4, `baruch_writer::last_char` +8.3, `baruch_writer::inline_content` +8.2, `baruch_writer::column` +7.3, `baruch_writer::inline_pass` +6.6, `baruch_document::title` +6.2, `baruch_writer::prepass` +6.0 (81.0 % of +425.2 Ir/B)
- **report stream nvfortran over gfortran**: `baruch_writer::escape_markdown` +126.3, `baruch_writer::put` +124.0, `baruch_writer::escape_text` +114.2, `baruch_stream::output` +80.9, `baruch_stream::row_line` +76.3, `baruch_stream::emit` +42.0 (80.5 % of +700.0 Ir/B)
- **report stream ifx over gfortran**: `baruch_writer::escape_markdown` +165.4, `baruch_writer::escape_text` +59.4, `baruch_writer::put_raw` +39.3, `baruch_stream::output` +28.5, `baruch_blocks_scan::scan_list_marker` +26.3, `baruch_writer::match_brackets` +22.4 (83.9 % of +406.8 Ir/B)

The gap is made by few procedures in the parse and the rendering, and spread in the writers. In the parse one
procedure is 41 % of nvfortran's gap and 52 % of ifx's: `status_ok`, whose `errmsg = ''` ([Memory](#memory)) costs
27 instructions a call with gfortran, 124 with nvfortran and 86 with ifx, at 1.2 calls per input byte on every
compiler. In the rendering, ifx's gap is `escape_href` (61 % of it: its character comparisons are calls,
[Rendering](#rendering)), nvfortran's the copies of strings (`literal`, `get_string`, `escape_html`, the buffer's
`put`). In the writers, the output buffer (`put`, `put_raw`), the copies (`source_slice`, `literal`, `get_string`) and
the escaping together, 12-19 procedures for 80 % of the tree writer's gap, 6 for the streaming writer's. What nvfortran pays more for is the runtime: a string assignment
goes through `pgf90_str_copy_klen` and an allocation through `pgf90_alloc04a_i8`, `__fort_gmalloc_without_abort` and
`malloc`, where gfortran calls `memcpy` and `malloc` directly ([The parse](#the-parse): the runtime is 43-52 % of the
nvfortran parse, 19-23 % of the gfortran one).

The 20 procedures owning the most instructions, generated document, with their instructions per call and calls per
input byte on each compiler:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_status::status_ok` | 27.05 | 1.19 | 123.6 | 1.19 | 85.56 | 1.21 |
| 2 | `baruch_document::node_ok` | 36.74 | 0.968 | 69.76 | 0.966 | 50.82 | 0.981 |
| 3 | `baruch_inlines::parse_inline` | 606.4 | 0.0673 | 641.1 | 0.0673 | 753.9 | 0.0673 |
| 4 | `baruch_document::compact` | 2.498e+08 | 2e-07 | 1.453e+08 | 2e-07 | 1.128e+08 | 2e-07 |
| 5 | `baruch_document::reserve_nodes` | 22 | 0.0863 | 268.9 | 0.0863 | 17 | 0.0863 |
| 6 | `baruch_inlines::add_node` | 377.9 | 0.0605 | 77 | 0.0605 | 239 | 0.0605 |
| 7 | `baruch_document::put_string` | 111.9 | 0.0636 | 358.9 | 0.0636 | 123 | 0.0636 |
| 8 | `baruch_document::append_child` | 73 | 0.0851 | 248.2 | 0.0851 | 208.8 | 0.0851 |
| 9 | `baruch_document::grow_ints_2d` | 4.682e+06 | 4.2e-06 | - | 0 | 3.896e+06 | 4.2e-06 |
| 10 | `baruch_blocks::lines_text` | 1272 | 0.00472 | 4160 | 0.00472 | 1163 | 0.00472 |
| 11 | `baruch_document_compact_copy_string` | - | 0 | 76.59 | 0.242 | - | 0 |
| 12 | `baruch_document::set_span` | 63.8 | 0.0902 | 199.1 | 0.0902 | 173.1 | 0.0902 |
| 13 | `baruch_document::node_kind` | 41 | 0.329 | 48 | 0.329 | 37 | 0.337 |
| 14 | `baruch_document::link_ok` | 176.1 | 0.0863 | 116.4 | 0.0863 | 74.2 | 0.0863 |
| 15 | `baruch_document::store_string` | 50 | 0.0636 | 232 | 0.0636 | 196 | 0.0636 |
| 16 | `baruch_document::new_node` | 82 | 0.0863 | 165.8 | 0.0863 | 128.8 | 0.0863 |
| 17 | `baruch_document::clear_node` | 101 | 0.106 | 132.5 | 0.106 | 107 | 0.106 |
| 18 | `baruch_inlines::map_lines` | 3152 | 0.00419 | 3279 | 0.00419 | 2293 | 0.00419 |
| 19 | `baruch_document::set_literal` | 165 | 0.0517 | 255.2 | 0.0517 | 209.3 | 0.0517 |
| 20 | `baruch_blocks::incorporate_line` | 457.7 | 0.023 | 386.9 | 0.023 | 544.2 | 0.023 |

::: details The rendering and the tree writer

The rendering:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_status::status_ok` | 27.05 | 1.19 | 123.6 | 1.19 | 85.56 | 1.21 |
| 2 | `baruch_document::node_ok` | 36.74 | 0.968 | 69.76 | 0.966 | 50.82 | 0.981 |
| 3 | `baruch_inlines::parse_inline` | 606.4 | 0.0673 | 641.1 | 0.0673 | 753.9 | 0.0673 |
| 4 | `baruch_document::compact` | 2.498e+08 | 2e-07 | 1.453e+08 | 2e-07 | 1.128e+08 | 2e-07 |
| 5 | `baruch_document::reserve_nodes` | 22 | 0.0863 | 268.9 | 0.0863 | 17 | 0.0863 |
| 6 | `baruch_inlines::add_node` | 377.9 | 0.0605 | 77 | 0.0605 | 239 | 0.0605 |
| 7 | `baruch_document::put_string` | 111.9 | 0.0636 | 358.9 | 0.0636 | 123 | 0.0636 |
| 8 | `baruch_document::append_child` | 73 | 0.0851 | 248.2 | 0.0851 | 208.8 | 0.0851 |
| 9 | `baruch_document::grow_ints_2d` | 4.682e+06 | 4.2e-06 | - | 0 | 3.896e+06 | 4.2e-06 |
| 10 | `baruch_blocks::lines_text` | 1272 | 0.00472 | 4160 | 0.00472 | 1163 | 0.00472 |
| 11 | `baruch_document_compact_copy_string` | - | 0 | 76.59 | 0.242 | - | 0 |
| 12 | `baruch_document::set_span` | 63.8 | 0.0902 | 199.1 | 0.0902 | 173.1 | 0.0902 |
| 13 | `baruch_document::node_kind` | 41 | 0.329 | 48 | 0.329 | 37 | 0.337 |
| 14 | `baruch_document::link_ok` | 176.1 | 0.0863 | 116.4 | 0.0863 | 74.2 | 0.0863 |
| 15 | `baruch_document::store_string` | 50 | 0.0636 | 232 | 0.0636 | 196 | 0.0636 |
| 16 | `baruch_document::new_node` | 82 | 0.0863 | 165.8 | 0.0863 | 128.8 | 0.0863 |
| 17 | `baruch_document::clear_node` | 101 | 0.106 | 132.5 | 0.106 | 107 | 0.106 |
| 18 | `baruch_inlines::map_lines` | 3152 | 0.00419 | 3279 | 0.00419 | 2293 | 0.00419 |
| 19 | `baruch_document::set_literal` | 165 | 0.0517 | 255.2 | 0.0517 | 209.3 | 0.0517 |
| 20 | `baruch_blocks::incorporate_line` | 457.7 | 0.023 | 386.9 | 0.023 | 544.2 | 0.023 |

The tree writer:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_status::status_ok` | 27.05 | 1.19 | 123.6 | 1.19 | 85.56 | 1.21 |
| 2 | `baruch_document::node_ok` | 36.74 | 0.968 | 69.76 | 0.966 | 50.82 | 0.981 |
| 3 | `baruch_inlines::parse_inline` | 606.4 | 0.0673 | 641.1 | 0.0673 | 753.9 | 0.0673 |
| 4 | `baruch_document::compact` | 2.498e+08 | 2e-07 | 1.453e+08 | 2e-07 | 1.128e+08 | 2e-07 |
| 5 | `baruch_document::reserve_nodes` | 22 | 0.0863 | 268.9 | 0.0863 | 17 | 0.0863 |
| 6 | `baruch_inlines::add_node` | 377.9 | 0.0605 | 77 | 0.0605 | 239 | 0.0605 |
| 7 | `baruch_document::put_string` | 111.9 | 0.0636 | 358.9 | 0.0636 | 123 | 0.0636 |
| 8 | `baruch_document::append_child` | 73 | 0.0851 | 248.2 | 0.0851 | 208.8 | 0.0851 |
| 9 | `baruch_document::grow_ints_2d` | 4.682e+06 | 4.2e-06 | - | 0 | 3.896e+06 | 4.2e-06 |
| 10 | `baruch_blocks::lines_text` | 1272 | 0.00472 | 4160 | 0.00472 | 1163 | 0.00472 |
| 11 | `baruch_document_compact_copy_string` | - | 0 | 76.59 | 0.242 | - | 0 |
| 12 | `baruch_document::set_span` | 63.8 | 0.0902 | 199.1 | 0.0902 | 173.1 | 0.0902 |
| 13 | `baruch_document::node_kind` | 41 | 0.329 | 48 | 0.329 | 37 | 0.337 |
| 14 | `baruch_document::link_ok` | 176.1 | 0.0863 | 116.4 | 0.0863 | 74.2 | 0.0863 |
| 15 | `baruch_document::store_string` | 50 | 0.0636 | 232 | 0.0636 | 196 | 0.0636 |
| 16 | `baruch_document::new_node` | 82 | 0.0863 | 165.8 | 0.0863 | 128.8 | 0.0863 |
| 17 | `baruch_document::clear_node` | 101 | 0.106 | 132.5 | 0.106 | 107 | 0.106 |
| 18 | `baruch_inlines::map_lines` | 3152 | 0.00419 | 3279 | 0.00419 | 2293 | 0.00419 |
| 19 | `baruch_document::set_literal` | 165 | 0.0517 | 255.2 | 0.0517 | 209.3 | 0.0517 |
| 20 | `baruch_blocks::incorporate_line` | 457.7 | 0.023 | 386.9 | 0.023 | 544.2 | 0.023 |

:::

The calls per byte are the same on the three compilers for nearly every procedure: they inline the same procedures,
and none inlines the accessors across modules. `node_ok`, the handle check every accessor makes, runs 0.97 times per
input byte in the parse of the generated document, 0.36 in its rendering and 2.1-2.2 in its writing, on all three:

| Corpus | Stage | gfortran node_ok calls/B | nvfortran node_ok calls/B | ifx node_ok calls/B |
|---|---|--:|--:|--:|
| spec | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| spec | parse | 0.179 | 0.179 | 0.179 |
| spec | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| spec | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | parse | 0.368 | 0.368 | 0.368 |
| generated | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | parse | 0.253 | 0.253 | 0.253 |
| docs | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| report | stream | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |

What differs is the cost of a call: `node_ok` costs 36-37 instructions with gfortran, 36-51 with ifx, 51-70 with
nvfortran;
`get_string`, which returns a copy of a pooled string, 109-111 with gfortran, 252-254 with ifx, 565-583 with
nvfortran; the writer's `put`, which appends to the output, 59, 76 and 253. Where the compilers do inline differently,
it is within a module: nvfortran inlines `add_node` (77 instructions a call against 378 with gfortran) and the
writer's `emphasis_reads_back` and `match_brackets` (absent from its profile), gfortran the compaction's
`copy_string`.

### Cross-module optimisation, a what-if

Each module of BARUCH is a file, and a compiler inlines across files only with its link-time optimisation. Three
scratch builds measure what it would give, not adopted (D5): gfortran `-flto=auto`, ifx `-ipo`, nvfortran
`-Mipa=fast,inline`, each beside its mode (`bench.sh --mode MODE:FLAGS`, built into `build/bench/MODE+FLAGS/`), timed
twice with the docs corpus (`scripts/bench/experiments/2026-11-29-flags.tsv`, `-flags-2.tsv`), and counted with
callgrind on one repetition of each stage of the 1 MB generated document (`2026-11-29-flags-callgrind.tsv`). Speedups
of each run, MB/s with the flags over MB/s without, the same run:

| Run | Compiler | Flags | Corpus | parse | render | write |
|---|---|---|---|--:|--:|--:|
| 2026-11-29-flags | gfortran | `-flto=auto` | spec | 1.16 | 1.13 | 1.13 |
| 2026-11-29-flags | gfortran | `-flto=auto` | generated | 1.15 | 1.27 | 1.35 |
| 2026-11-29-flags | gfortran | `-flto=auto` | docs | 1.10 | 1.31 | 1.26 |
| 2026-11-29-flags | gfortran | `-flto=auto` | docs+ext | 1.13 | 1.22 | 1.26 |
| 2026-11-29-flags | gfortran | `-flto=auto` | stream | - | - | 1.06 |
| 2026-11-29-flags | gfortran | `-flto=auto` | stream-null | - | - | 0.99 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | spec | 1.00 | 1.09 | 0.92 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | generated | 1.00 | 0.93 | 1.03 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | docs | 0.90 | 0.99 | 0.98 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | docs+ext | 1.11 | 0.95 | 0.99 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | stream | - | - | 1.07 |
| 2026-11-29-flags | nvfortran | `-Mipa=fast,inline` | stream-null | - | - | 1.02 |
| 2026-11-29-flags | ifx | `-ipo` | spec | 1.08 | 1.05 | 0.82 |
| 2026-11-29-flags | ifx | `-ipo` | generated | 1.07 | 1.01 | 1.06 |
| 2026-11-29-flags | ifx | `-ipo` | docs | 1.03 | 1.20 | 1.15 |
| 2026-11-29-flags | ifx | `-ipo` | docs+ext | 1.01 | 1.02 | 1.10 |
| 2026-11-29-flags | ifx | `-ipo` | stream | - | - | 1.01 |
| 2026-11-29-flags | ifx | `-ipo` | stream-null | - | - | 1.02 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | spec | 1.11 | 1.13 | 0.93 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | generated | 1.16 | 1.11 | 1.13 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | docs | 1.04 | 1.09 | 1.08 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | docs+ext | 1.07 | 1.29 | 1.11 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | stream | - | - | 1.00 |
| 2026-11-29-flags-2 | gfortran | `-flto=auto` | stream-null | - | - | 0.95 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | spec | 1.07 | 0.59 | 0.98 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | generated | 1.07 | 1.05 | 0.97 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | docs | 1.00 | 0.99 | 1.13 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | docs+ext | 1.10 | 1.26 | 1.04 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | stream | - | - | 0.95 |
| 2026-11-29-flags-2 | nvfortran | `-Mipa=fast,inline` | stream-null | - | - | 1.02 |
| 2026-11-29-flags-2 | ifx | `-ipo` | spec | 1.04 | 1.01 | 1.05 |
| 2026-11-29-flags-2 | ifx | `-ipo` | generated | 1.00 | 1.11 | 1.10 |
| 2026-11-29-flags-2 | ifx | `-ipo` | docs | 1.06 | 1.08 | 1.09 |
| 2026-11-29-flags-2 | ifx | `-ipo` | docs+ext | 1.11 | 1.10 | 1.07 |
| 2026-11-29-flags-2 | ifx | `-ipo` | stream | - | - | 1.07 |
| 2026-11-29-flags-2 | ifx | `-ipo` | stream-null | - | - | 0.99 |

The instructions are the measure to read, as the times move by more than the gain: nvfortran 26.9 warns that `-Mipa`
is deprecated and ignored, so its what-if runs the same instructions as the mode, and its timed "speedups" (0.59 to
1.26, 0.90 to 1.13 on the generated and docs corpora) are the noise of the machine during these runs:

| Compiler | Flags | Stage | Ir/B | with the flags | ratio | node_ok calls/B | with the flags | status_ok calls/B | with the flags |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|
| gfortran | `-flto=auto` | parse | 484.2 | 423.4 | 0.875 | 0.963 | 0.963 | 1.173 | 0.000 |
| gfortran | `-flto=auto` | render | 129.7 | 112.5 | 0.867 | 0.363 | 0.363 | 0.363 | 0.000 |
| gfortran | `-flto=auto` | write | 716.7 | 619.6 | 0.865 | 2.121 | 2.121 | 2.214 | 0.000 |
| nvfortran | `-Mipa=fast,inline` | parse | 748.6 | 748.6 | 1.000 | 0.960 | 0.960 | 1.171 | 1.171 |
| nvfortran | `-Mipa=fast,inline` | render | 252.3 | 252.3 | 1.000 | 0.363 | 0.363 | 0.363 | 0.363 |
| nvfortran | `-Mipa=fast,inline` | write | 1575.0 | 1575.0 | 1.000 | 2.142 | 2.142 | 2.301 | 2.301 |
| ifx | `-ipo` | parse | 612.8 | 581.1 | 0.948 | 0.975 | 0.975 | 1.186 | 1.186 |
| ifx | `-ipo` | render | 281.0 | 264.8 | 0.943 | 0.363 | 0.363 | 0.363 | 0.363 |
| ifx | `-ipo` | write | 1122.8 | 1056.2 | 0.941 | 2.240 | 2.240 | 2.333 | 2.333 |

gfortran's link-time optimisation removes 12.5-13.5 % of the instructions of every stage, and inlines `status_ok`
across modules (0 calls left), but not `node_ok` (the same 0.96, 0.36 and 2.1 calls per input byte): its gain is the
status reset, not the handle check. ifx's `-ipo` removes 5.2-5.9 % and inlines neither. Neither changes the
ranking of the compilers: nvfortran runs 1.8 to 2.5 times the instructions of gfortran with `-flto`.

Measured again once the status reset and the handle checks had left the library's own calls (szaghi/BARUCH#6, phase
2; experiment `10-link-time-optimisation-g2`, the same patch as 07, counted as two whole runs of the driver on the
10 MB generated document), `-flto=auto` still removes 11.9 % of gfortran's parse (304.4 to 268.2 instructions per
input byte), 8.2 % of the rendering (81.8 to 75.1) and 8.0 % of the writer (393.5 to 362.0); ifx's `-ipo` 6.3 %,
12.5 % and 4.8 %. The gain was not the status reset alone. `static-gnu` has compiled with `-flto=auto
-ffat-lto-objects` since (step 3.1): a program linked against its archive by gfortran gets the cross-module
optimisation, 12.5 %, 8.0 % and 7.9 % fewer instructions in the three stages
([Installation](/guide/installation#link-time-optimisation)). The benchmark's test modes do not use it.

## Against cmark

Where cmark's lead comes from. cmark 0.31.2 is built with `-O2 -g` (outside the repository, as the
[benchmark](/reference/performance#what-is-measured) uses it: a measuring aid, never a dependency) and profiled stage by stage with
the same tools (`profile.sh --cmark CMARK`): its command line parses with `cmark_parser_feed`, once per block of the
file it reads, and `cmark_parser_finish`, in place of `cmark_parse_document`, so the parse is the instructions
inside those two (the file already read, as BARUCH's load and parse take the bytes in memory); the rendering is
`cmark_render_html` of the same run; the writing is `cmark_render_commonmark` of `cmark --to commonmark`. Its
allocations come from DHAT's stacks: the blocks allocated with one of the stage's functions on the stack (the
functions they tail-call included: a jump leaves no frame). BARUCH's parse is its load and its parse together.

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-cmark.svg')" alt="Instructions per input byte of the parse (load included), the rendering and the writing of each corpus, BARUCH built with gfortran, nvfortran and ifx, and cmark 0.31.2 built with -O2">
  <img class="baruch-night" :src="withBase('/infographics/perf-cmark-dark.svg')" alt="Instructions per input byte of the parse (load included), the rendering and the writing of each corpus, BARUCH built with gfortran, nvfortran and ifx, and cmark 0.31.2 built with -O2">
</figure>

Instructions per input byte, BARUCH over cmark (ratio), and heap blocks allocated per input byte:

| Corpus | Stage | cmark Ir/B | gfortran Ir/B | ratio | nvfortran Ir/B | ratio | ifx Ir/B | ratio | cmark blocks/B | gfortran blocks/B | nvfortran blocks/B | ifx blocks/B |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | parse | 90.9 | 209.3 | 2.30 | 300.3 | 3.30 | 231.7 | 2.55 | 0.0899 | 0.327 | 0.327 | 0.288 |
| spec | render | 22.7 | 40.9 | 1.80 | 97.0 | 4.27 | 61.0 | 2.68 | 0.000112 | 0.124 | 0.111 | 0.101 |
| spec | write | 152.4 | 235.5 | 1.55 | 583.7 | 3.83 | 377.9 | 2.48 | 0.000268 | 0.829 | 0.784 | 0.655 |
| generated | parse | 132.3 | 307.7 | 2.32 | 448.0 | 3.38 | 351.7 | 2.66 | 0.182 | 0.58 | 0.585 | 0.546 |
| generated | render | 20.5 | 60.3 | 2.94 | 137.8 | 6.71 | 92.2 | 4.49 | 3.3e-06 | 0.19 | 0.178 | 0.169 |
| generated | write | 195.1 | 382.0 | 1.96 | 982.1 | 5.03 | 648.9 | 3.33 | 0.000584 | 1.37 | 1.44 | 1.2 |
| docs | parse | 99.5 | 305.3 | 3.07 | 609.1 | 6.12 | 417.6 | 4.19 | 0.128 | 0.41 | 0.411 | 0.389 |
| docs | render | 19.8 | 49.0 | 2.48 | 111.3 | 5.63 | 74.2 | 3.75 | 4.74e-06 | 0.185 | 0.162 | 0.151 |
| docs | write | 198.6 | 282.7 | 1.42 | 676.5 | 3.41 | 477.5 | 2.41 | 0.000532 | 0.908 | 0.921 | 0.808 |

Every stage costs BARUCH more instructions than cmark, and by different factors. Built with gfortran, the parse
takes 3.9-4.8 times cmark's instructions, the rendering 3.5-6.4 times and the writing 2.7-3.7 times; with nvfortran
5.8-9.0, 6.7-12.5 and 5.8-8.2; with ifx 4.8-6.6, 5.2-13.9 and 4.2-5.9. The writer is the stage where BARUCH is closest
(cmark's commonmark renderer is itself its slowest stage, 150-200 instructions per byte against 91-132 for its parse
and 20-23 for its HTML), the rendering the one where it is farthest: cmark writes HTML at 20-23 instructions per
byte into one growing buffer and allocates nothing else (23-33 blocks for a whole document), where BARUCH's
rendering allocates 0.15-0.19 blocks per input byte, copying each literal before escaping it ([Rendering](#rendering),
[Memory](#memory)). The parse allocates 0.09-0.18 blocks per input byte in cmark, 0.29-0.58 in BARUCH; the writers
0.0003-0.0006 against 0.65-1.44. The time ratios of the [benchmark](/reference/performance#reading-the-numbers) (cmark
2.6-3.2 times faster than the gfortran build on parse + render) are smaller than the instruction ratios of the same
stages (3.8 on the specification, 4.3 on the generated document, 5.0 on the docs corpus): BARUCH runs more
instructions per second than cmark, its many short calls (the checks, the allocator's fast path) being cheap ones.

## What-if

What removing each of the largest bottlenecks of the sections above would gain, measured: the bound of each change
of the [backlog](#backlog). An experiment is a patch of the library, `scripts/bench/experiments/NN-NAME.patch`,
applied to a copy of the repository (`cp -r`: the library of the working tree is never changed) by
`scripts/bench/experiment.sh`, which then measures the copy as the sections above measure the library:

- **conformance**: `spec.sh commonmark` and `spec.sh commonmark --roundtrip` on the copy (every experiment keeps
  652/652 and 652/652);
- **instructions**: callgrind on each stage of the generated document and on the streaming writer's report
  (`profile.sh`, one repetition, exact), with gfortran and nvfortran, and ifx for the experiments that aim at it;
  the reference is an unpatched copy measured the same way (its gfortran parse counts the 4805489754 instructions of
  [The parse](#the-parse));
- **time**: `bench.sh` with the docs corpus of the other sections, best of 5 on one CPU, in two rounds, each
  experiment timed right after the reference so that the two runs share the load of the machine; the speedup of a
  stage is read only when the two rounds give it within 5 % on the 6-10 MB corpora (D4), and is otherwise shown
  with the difference of its two rounds.

`experiment.sh summary` writes each experiment's table (`NN-NAME.tsv`) beside its patch and keeps the `bench.sh
--compare` outputs of its rounds (`NN-NAME.bench.txt`). The experiments:

| # | The bottleneck | The patch | What a real change would cost |
|---|---|---|---|
| 01 | `status_ok`'s `errmsg = ''`: 77 % of the parse's heap blocks ([Memory](#memory)) | the line removed: `errmsg` left unallocated on success | the documented contract ("an empty `errmsg` on success"), or the parser's internal calls made without `errmsg` |
| 02 | the handle checks: validation and accessors, 12-20 % of the parse and 24-30 % of the gfortran rendering ([The parse](#the-parse), [Rendering](#rendering)) | `node_ok`, `line_ok` and `link_ok` without their checks (the status still cleared), and the document module's own calls of its checks and of `get_string` made without dynamic dispatch (`node_ok(self, ...)`, not `self%node_ok(...)`), which lets the compiler inline them within the module | trusted procedures for the library's own traversal, the public accessors keeping their checks |
| 03 | the string accessors' two allocations (`value = ''`, then the value) | the result assigned once, on each branch | none |
| 04 | libgfortran's `scan` in `index_lines` and in the text runs of `parse_inline` | byte loops; the inline parser's special bytes kept as a table | none |
| 05 | the tree writer's output: one `put_raw` per byte of text | a run of ASCII letters and digits written with one `put_raw` | none |
| 06 | ifx's `escape_href`, whose comparisons of characters are calls of its runtime ([Rendering](#rendering)) | `is_alnum` compares the byte's `iachar` | none |
| 07 | calls across modules: gfortran `-flto=auto`, ifx `-ipo` ([Compilers](#compilers)) | the flags in the `tests` and `profile` modes; nvfortran 26.9 ignores `-Mipa` (none to try) | the library modes and the installer; an archive of LTO objects links only with the compiler that wrote it |
| 08 | the compaction after the blocks | removed: the inline parse's compaction removes the blocks' tombstones too | none |
| 09 | 01-05 and 08 together | the six patches | the sum of theirs |
| 10 | calls across modules again, after the trusted reads (szaghi/BARUCH#6, step 3.1) | 07's patch, on the library of #6's phase 2 | as 07 |
| 11 | `escape_html`'s allocated result, copied again into the output (#6, step 3.2) | the renderer escapes into its buffer, a run of kept bytes at a time | none |
| 12 | the tree's arrays grown by doubling during the parse (#6, step 3.3) | the arrays grown to one node per 10 source bytes and the pool to 2 bytes per byte before the parse | memory: a reservation larger than a document needs |
| 13 | `istr`'s internal `write` (#6, step 3.4) | the digits built from the last in a buffer | none |

Experiments 10 to 13 were run on the library of #6's phase 2 (their reference copy, one for the four, is that
library), so their reference columns differ from 01-09's. The link-time optimisation inlines the stage procedures into the driver, so callgrind finds no symbol to collect
inside: experiments 07 and 10 count each stage as the difference of two whole runs (`--repeat 2` minus `--repeat 1`,
`experiment.sh count --whole`), in its copy and in a reference copy counted the same way.

<figure class="baruch-figure wide">
  <img class="baruch-day" :src="withBase('/infographics/perf-whatif.svg')" alt="Instructions per input byte each what-if experiment saves on the load and parse, the rendering, the tree writer and the streaming writer, generated document, gfortran and nvfortran (ifx for the experiments that target it)">
  <img class="baruch-night" :src="withBase('/infographics/perf-whatif-dark.svg')" alt="Instructions per input byte each what-if experiment saves on the load and parse, the rendering, the tree writer and the streaming writer, generated document, gfortran and nvfortran (ifx for the experiments that target it)">
</figure>

Instructions per input byte, the reference then the patched copy, and their ratio (above 1: fewer instructions);
the generated document, and for `stream` the streaming writer's report:

| Experiment | Compiler | load+parse Ir/B | render Ir/B | write Ir/B | stream Ir/B | load+parse speedup | render speedup | write speedup | stream speedup |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|
| 01-status-errmsg | gfortran | 528.6 → 461.5 | 130.9 → 130.1 | 724.1 → 719.6 | 545.0 → 535.5 | 1.146 | 1.006 | 1.006 | 1.018 |
| 01-status-errmsg | nvfortran | 827.5 → 635.3 | 255.5 → 254.1 | 1602.5 → 1593.3 | 1245.0 → 1221.7 | 1.303 | 1.006 | 1.006 | 1.019 |
| 02-unchecked-handles | gfortran | 528.6 → 448.4 | 130.9 → 111.3 | 724.1 → 610.8 | 545.0 → 544.5 | 1.179 | 1.176 | 1.186 | 1.001 |
| 02-unchecked-handles | nvfortran | 827.5 → 724.6 | 255.5 → 239.3 | 1602.5 → 1507.3 | 1245.0 → 1244.5 | 1.142 | 1.068 | 1.063 | 1.000 |
| 03-accessor-one-alloc | gfortran | 528.6 → 525.6 | 130.9 → 122.8 | 724.1 → 685.9 | 545.0 → 544.9 | 1.006 | 1.066 | 1.056 | 1.000 |
| 03-accessor-one-alloc | nvfortran | 827.5 → 823.5 | 255.5 → 238.2 | 1602.5 → 1478.0 | 1245.0 → 1244.4 | 1.005 | 1.073 | 1.084 | 1.001 |
| 04-scan-loops | gfortran | 528.6 → 474.5 | 130.9 → 130.9 | 724.1 → 724.1 | 545.0 → 545.0 | 1.114 | 1.000 | 1.000 | 1.000 |
| 04-scan-loops | nvfortran | 827.5 → 780.1 | 255.5 → 255.5 | 1602.5 → 1602.5 | 1245.0 → 1244.9 | 1.061 | 1.000 | 1.000 | 1.000 |
| 05-writer-runs | gfortran | 528.6 → 528.6 | 130.9 → 130.9 | 724.1 → 656.9 | 545.0 → 479.8 | 1.000 | 1.000 | 1.102 | 1.136 |
| 05-writer-runs | nvfortran | 827.5 → 827.5 | 255.5 → 255.5 | 1602.5 → 1440.8 | 1245.0 → 1085.8 | 1.000 | 1.000 | 1.112 | 1.147 |
| 06-escape-href-bytes | gfortran | 528.6 → 528.6 | 130.9 → 131.0 | 724.1 → 724.1 | 545.0 → 544.9 | 1.000 | 0.999 | 1.000 | 1.000 |
| 06-escape-href-bytes | nvfortran | 827.5 → 827.5 | 255.5 → 252.7 | 1602.5 → 1602.5 | 1245.0 → 1245.0 | 1.000 | 1.011 | 1.000 | 1.000 |
| 06-escape-href-bytes | ifx | 664.5 → 664.5 | 285.2 → 214.9 | 1149.2 → 1149.3 | 951.8 → 951.7 | 1.000 | 1.327 | 1.000 | 1.000 |
| 07-link-time-optimisation | gfortran | 528.8 → 467.7 | 131.3 → 113.6 | 724.7 → 629.5 | 545.2 → 530.1 | 1.131 | 1.156 | 1.151 | 1.028 |
| 07-link-time-optimisation | ifx | 664.5 → 627.5 | 285.2 → 267.6 | 1149.3 → 1071.1 | 951.7 → 934.4 | 1.059 | 1.065 | 1.073 | 1.018 |
| 08-compact-once | gfortran | 528.6 → 519.2 | 130.9 → 130.9 | 724.1 → 724.1 | 545.0 → 544.9 | 1.018 | 1.000 | 1.000 | 1.000 |
| 08-compact-once | nvfortran | 827.5 → 819.3 | 255.5 → 255.5 | 1602.5 → 1602.5 | 1245.0 → 1245.0 | 1.010 | 1.000 | 1.000 | 1.000 |
| 09-combined | gfortran | 528.6 → 327.4 | 130.9 → 102.4 | 724.1 → 500.9 | 545.0 → 469.3 | 1.615 | 1.278 | 1.446 | 1.161 |
| 09-combined | nvfortran | 827.5 → 509.4 | 255.5 → 220.5 | 1602.5 → 1212.1 | 1245.0 → 1061.3 | 1.625 | 1.159 | 1.322 | 1.173 |
| 10-link-time-optimisation-g2 | gfortran | 333.8 → 297.6 | 81.8 → 75.1 | 393.5 → 362.0 | 460.7 → 446.3 | 1.122 | 1.090 | 1.087 | 1.032 |
| 10-link-time-optimisation-g2 | ifx | 376.9 → 355.0 | 125.6 → 109.9 | 651.7 → 620.3 | 807.6 → 796.7 | 1.062 | 1.142 | 1.051 | 1.014 |
| 11-escape-html-buffer | gfortran | 333.6 → 333.6 | 81.8 → 64.3 | 393.3 → 393.3 | 460.8 → 460.8 | 1.000 | 1.272 | 1.000 | 1.000 |
| 11-escape-html-buffer | nvfortran | 471.0 → 471.0 | 181.7 → 138.7 | 985.7 → 985.7 | 1040.1 → 1040.1 | 1.000 | 1.310 | 1.000 | 1.000 |
| 12-reserve-from-source | gfortran | 333.6 → 317.8 | 81.8 → 81.8 | 393.3 → 393.5 | 460.8 → 460.8 | 1.049 | 1.000 | 0.999 | 1.000 |
| 12-reserve-from-source | nvfortran | 471.0 → 459.6 | 181.7 → 181.8 | 985.7 → 985.8 | 1040.1 → 1040.1 | 1.025 | 1.000 | 1.000 | 1.000 |
| 13-istr-digits | gfortran | 333.6 → 333.2 | 81.8 → 77.8 | 393.3 → 382.1 | 460.8 → 461.3 | 1.001 | 1.052 | 1.029 | 0.999 |
| 13-istr-digits | nvfortran | 471.0 → 471.0 | 181.7 → 180.9 | 985.7 → 982.2 | 1040.1 → 1040.0 | 1.000 | 1.004 | 1.004 | 1.000 |

Time: MB/s of the patched copy over the reference's, each the mean of the two rounds whose speedups agree best; a
number with a difference in parentheses is one whose two rounds differ by more than 5 % (noise, not a result):

| Experiment | Compiler | generated load+parse | generated render | generated write | docs load+parse | docs render | docs write | report stream |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| 01-status-errmsg | gfortran | 1.03 | 0.89 (7.0 %) | 0.99 (6.9 %) | 1.09 | 1.01 | 1.01 | 1.06 (11.6 %) |
| 01-status-errmsg | nvfortran | 1.39 (8.3 %) | 0.91 (8.2 %) | 1.08 | 1.28 (6.2 %) | 1.04 (9.0 %) | 1.04 (16.3 %) | 1.03 |
| 02-unchecked-handles | gfortran | 1.14 (10.3 %) | 1.04 (12.4 %) | 1.14 (10.1 %) | 1.02 | 1.10 (35.4 %) | 1.12 (18.1 %) | 1.01 |
| 02-unchecked-handles | nvfortran | 1.16 (5.1 %) | 1.09 (17.4 %) | 1.10 | 1.11 (13.1 %) | 1.05 (11.0 %) | 1.07 | 0.95 (6.3 %) |
| 03-accessor-one-alloc | gfortran | 1.00 (14.6 %) | 1.15 (15.6 %) | 0.98 | 0.99 (17.1 %) | 1.02 (7.9 %) | 1.07 | 0.95 (12.8 %) |
| 03-accessor-one-alloc | nvfortran | 1.03 | 1.16 (7.6 %) | 1.11 | 0.95 (5.5 %) | 1.04 | 1.07 (8.0 %) | 1.01 |
| 04-scan-loops | gfortran | 1.03 | 1.06 (12.6 %) | 1.01 | 1.10 (7.5 %) | 1.01 (7.7 %) | 1.04 | 1.01 (6.5 %) |
| 04-scan-loops | nvfortran | 1.10 | 0.97 (9.3 %) | 1.00 (6.6 %) | 1.00 | 0.97 | 1.03 | 1.02 |
| 05-writer-runs | gfortran | 1.01 | 1.02 (10.6 %) | 1.05 | 1.09 (15.4 %) | 0.95 (10.0 %) | 1.05 (5.9 %) | 1.08 (10.0 %) |
| 05-writer-runs | nvfortran | 0.97 | 1.01 | 1.10 | 1.07 (6.6 %) | 1.04 (8.1 %) | 1.08 | 1.09 (5.2 %) |
| 06-escape-href-bytes | gfortran | 0.99 (20.1 %) | 1.12 (16.7 %) | 0.96 (7.5 %) | 1.04 | 0.92 | 1.02 | 1.03 |
| 06-escape-href-bytes | nvfortran | 1.01 | 1.04 | 1.02 | 0.95 | 1.18 | 0.95 | 1.02 |
| 06-escape-href-bytes | ifx | 0.98 | 1.40 (5.6 %) | 1.00 | 0.97 | 1.23 (9.2 %) | 0.98 | 1.01 (5.1 %) |
| 07-link-time-optimisation | gfortran | 1.18 (12.9 %) | 1.26 (12.9 %) | 1.16 | 1.24 (16.0 %) | 1.14 | 1.19 (6.6 %) | 1.14 |
| 07-link-time-optimisation | nvfortran | 1.00 | 1.00 | 1.03 | 1.01 (5.5 %) | 1.00 (41.3 %) | 0.99 (6.1 %) | 0.96 (6.8 %) |
| 07-link-time-optimisation | ifx | 1.04 | 1.01 (20.7 %) | 1.04 (13.4 %) | 0.99 (12.0 %) | 1.02 (20.5 %) | 1.00 (10.7 %) | 1.00 |
| 08-compact-once | gfortran | 1.03 | 1.06 (16.4 %) | 0.99 | 0.91 (23.9 %) | 0.96 (19.0 %) | 1.01 (9.0 %) | 1.01 (13.3 %) |
| 08-compact-once | nvfortran | 1.05 | 0.90 (9.6 %) | 1.00 | 1.01 | 1.05 (8.0 %) | 0.98 (16.3 %) | 0.98 |
| 09-combined | gfortran | 1.46 (7.0 %) | 1.32 | 1.33 | 1.39 (10.7 %) | 1.33 | 1.41 (15.3 %) | 1.21 |
| 09-combined | nvfortran | 1.53 (11.8 %) | 1.23 (18.3 %) | 1.32 (5.1 %) | 1.31 | 1.29 | 1.29 | 1.11 (7.2 %) |
| 10-link-time-optimisation-g2 | gfortran | 1.04 | 1.02 (22.9 %) | 1.11 | 1.09 (8.2 %) | 1.03 (17.0 %) | 1.00 | 0.96 (6.4 %) |
| 10-link-time-optimisation-g2 | nvfortran | 1.06 (13.4 %) | 0.86 (30.6 %) | 0.92 (5.2 %) | 0.81 | 1.03 (22.0 %) | 0.95 | 0.95 |
| 10-link-time-optimisation-g2 | ifx | 0.95 | 1.14 (37.7 %) | 1.00 (13.8 %) | 0.94 (16.7 %) | 1.24 (7.2 %) | 1.04 | 0.96 (10.2 %) |
| 11-escape-html-buffer | gfortran | 0.96 (7.6 %) | 1.33 (15.3 %) | 1.12 (15.7 %) | 1.03 (14.4 %) | 1.69 | 1.04 (17.3 %) | 0.90 |
| 11-escape-html-buffer | nvfortran | 1.00 | 1.22 | 0.94 | 0.88 (13.3 %) | 1.09 (20.2 %) | 0.91 (8.2 %) | 0.97 |
| 11-escape-html-buffer | ifx | 0.92 | 1.11 | 1.00 (6.5 %) | 0.91 | 1.30 (39.4 %) | 0.99 (24.2 %) | 0.99 |
| 12-reserve-from-source | gfortran | 1.05 | 0.96 (14.8 %) | 1.07 | 1.02 (6.6 %) | 1.08 (22.6 %) | 1.02 | 0.89 (9.7 %) |
| 12-reserve-from-source | nvfortran | 1.07 | 0.97 (25.2 %) | 1.01 (8.5 %) | 0.97 (15.7 %) | 0.98 (17.6 %) | 0.96 | 1.02 (10.1 %) |
| 12-reserve-from-source | ifx | 1.05 | 1.05 (5.9 %) | 0.96 (8.7 %) | 0.93 (14.1 %) | 0.97 (13.9 %) | 1.00 | 1.00 (8.8 %) |
| 13-istr-digits | gfortran | 0.92 (23.0 %) | 0.88 (19.5 %) | 0.97 (11.2 %) | 0.97 (12.3 %) | 1.34 (16.4 %) | 1.01 | 0.89 (5.7 %) |
| 13-istr-digits | nvfortran | 1.02 (5.7 %) | 1.10 | 1.04 (10.4 %) | 1.03 (20.3 %) | 1.28 (21.0 %) | 0.97 (8.7 %) | 0.99 (5.1 %) |
| 13-istr-digits | ifx | 1.07 (9.1 %) | 1.10 (38.4 %) | 0.98 (11.5 %) | 0.91 | 1.13 (44.2 %) | 1.06 (14.3 %) | 0.98 (9.5 %) |

On a machine shared with other jobs the clock moves by more than most of these gains, and two rounds within 5 % of
each other do not make a time right: among the cells that repeat are speedups the instructions contradict, with
nvfortran 1.18 on the rendering of the docs corpus and 0.95 on its writing for experiment 06, which leaves
nvfortran's writer at 1602.5 instructions per input byte, and with gfortran 0.98 on the writing of the generated
document for experiment 03, which takes that writer from 724.1 to 685.9 instructions per byte. The instructions are the measure of
this section; the times below are quoted where they repeat and agree with them.

Conformance of each patched copy, and the rounds of its timing:

| Experiment | Conformance | Rounds |
|---|---|---|
| 01-status-errmsg | 652/652 passed, 652/652 round trip | r101,r201 |
| 02-unchecked-handles | 652/652 passed, 652/652 round trip | r102,r202 |
| 03-accessor-one-alloc | 652/652 passed, 652/652 round trip | r103,r203 |
| 04-scan-loops | 652/652 passed, 652/652 round trip | r104,r204 |
| 05-writer-runs | 652/652 passed, 652/652 round trip | r105,r205 |
| 06-escape-href-bytes | 652/652 passed, 652/652 round trip | r106,r206 |
| 07-link-time-optimisation | 652/652 passed, 652/652 round trip | r107,r207 |
| 08-compact-once | 652/652 passed, 652/652 round trip | r108,r208 |
| 09-combined | 652/652 passed, 652/652 round trip | r109,r209 |
| 10-link-time-optimisation-g2 | 652/652 passed, 652/652 round trip | r1,r2 |
| 11-escape-html-buffer | 652/652 passed, 652/652 round trip | r1,r2 |
| 12-reserve-from-source | 652/652 passed, 652/652 round trip | r1,r2 |
| 13-istr-digits | 652/652 passed, 652/652 round trip | r1,r2 |

Reading the experiments, by their instructions (exact) and by their times where the two rounds agree:

- **02, the checks**, is the largest bound with gfortran: every stage that reads the tree runs 1.18-1.19 times fewer
  instructions (load and parse 1.179, rendering 1.176, tree writer 1.186), with nvfortran 1.06-1.14; the streaming
  writer, which reads no tree, is unchanged. In time, nvfortran's tree writer ran 1.10 times faster on the generated document and 1.07 on the docs corpus; gfortran's 1.14 on the load and parse and on the writer did not repeat (10.3 and 10.1 %).
- **01, the status reset**, is the largest on nvfortran's parse, 1.303 (gfortran 1.146): nvfortran's allocation
  makes a call of `status_ok` cost 124 instructions against 27 with gfortran ([Compilers](#compilers)). The writers
  call `status_ok` too, without `errmsg`: 1.006 to 1.019. In time, gfortran's load and parse ran 1.03 times faster on the generated document and 1.09 on the docs corpus; nvfortran's, 1.39 and 1.28, did not repeat within 5 % (8.3 and 6.2 %), and its writer's 1.08 repeated for 1.006 times fewer instructions: the noise of the machine.
- **05, the writer's runs**: the tree writer 1.102 (gfortran) and 1.112 (nvfortran), and the streaming writer, which
  shares its escaping, 1.136 and 1.147. In time, the tree writer ran 1.05 times faster with gfortran and 1.10 with nvfortran on the generated document, 1.08 with nvfortran on the docs corpus.
- **03, one allocation per accessor**: the rendering 1.066 and 1.073, the tree writer 1.056 and 1.084; the parse,
  which reads few strings back, 1.006 and 1.005. In time, nvfortran's tree writer ran 1.11 times faster; gfortran's ran 0.98 times as fast on the generated document for 1.056 times fewer instructions, noise again.
- **04, the scans**: the load and the parse 1.114 with gfortran, 1.061 with nvfortran. In time, the load and the parse of the generated document ran 1.03 times faster with gfortran and 1.10 with nvfortran.
- **06, `escape_href`**: ifx's rendering 1.327; gfortran (0.999) and nvfortran (1.011), which compare the bytes inline
  already, do not change. In time, ifx's rendering ran 1.40 times faster on the generated document, but its rounds are 5.6 % apart.
- **07, link-time optimisation**: gfortran 1.131-1.156 on the stages that read the tree and 1.028 on the streaming
  writer, ifx 1.059-1.073. Its counts are whole-run differences, which include the driver's loop around the stage:
  the reference counts 528.8 instructions per byte for gfortran's load and parse, against 528.6 inside the stage's
  procedure. In time, gfortran's tree writer ran 1.16 times faster and its streaming writer 1.14, ifx's load and parse 1.04; nvfortran, built without flags in this copy too, 0.997-1.027.
- **08, one compaction**: 1.018 and 1.010. The compaction after the blocks is the small one (2.0 % of the parse in
  [the call tree](#the-call-tree)); the one after the inlines (9.3 %) stays.
- **09, together**: load and parse 1.615 and 1.625, rendering 1.278 and 1.159, tree writer 1.446 and 1.322,
  streaming writer 1.161 and 1.173. In time, gfortran's rendering ran 1.32 times faster and its tree writer 1.33 on the generated document, nvfortran's load and parse 1.31, rendering 1.29 and writer 1.29 on the docs corpus.

## Backlog

What to optimise, in which order, at what risk: the input of the follow-up plan. Each candidate has its bound: for
the eight measured ones, the share of the instructions of the parse (load included), the rendering and the tree
writer of the generated document that its what-if experiment saved, on each compiler measured; for the others, the
largest share of a stage that its procedures own (on any corpus and compiler: the `callers` summaries of
[Memory](#memory)), the gain of removing them entirely, an upper bound that no change reaches. The measured
candidates come first, ranked by the mean of their savings over the compilers measured; then the unmeasured ones by
their bound; then the causes spread over many procedures, each doing the work of the algorithm, marked "not worth
it" as one change. The API column says what a change touches: none (the library's own code), internal (procedures
the library does not export), public (a documented behaviour), or the build. Every procedure that owns 3 % or more of
a stage, in any of the 39 `callers` summaries (three corpora and the streaming writer, every stage, three compilers),
falls in one entry: `docs_perf_figures.py --check` fails otherwise (0 left out).

| Rank | Candidate | Measured by | Bound: instructions saved, parse + render + write (generated) | Time, generated (the speedups the two rounds repeat) | API | Risk | Verdict |
|--:|---|---|---|---|---|---|---|
| 1 | Trusted reads inside the library | what-if 02 | gfortran 15.4 %, nvfortran 8.0 % | gfortran: none repeated; nvfortran: write 1.10 | internal | a library defect would no longer be caught by the handle check (the public accessors keep it) | candidate |
| 2 | Link-time optimisation in the release modes | what-if 07 | gfortran 12.6 %, ifx 6.3 % | gfortran: write 1.16; ifx: parse 1.04 | none (build) | fobos and the installer change; LTO objects are compiler-version specific (a library archive built with -flto needs the same gfortran to link) | candidate |
| 3 | No `errmsg = ''` on success | what-if 01 | gfortran 5.2 %, nvfortran 7.6 % | gfortran: parse 1.03; nvfortran: write 1.08 | public, or internal | none to conformance (652/652); status_ok leaving `errmsg` unallocated changes the documented contract ("an empty errmsg on success"), the alternative (the parser's 102 internal calls pass no `errmsg`) does not | candidate |
| 4 | The writer writes a plain run in one call | what-if 05 | gfortran 4.9 %, nvfortran 6.0 % | gfortran: parse 1.01, write 1.05; nvfortran: parse 0.97, render 1.01, write 1.10 | none | the round trip is the guard (652/652 recorded): an escape missed in a run would show there | candidate |
| 5 | One allocation per string accessor | what-if 03 | gfortran 3.6 %, nvfortran 5.4 % | gfortran: write 0.98; nvfortran: parse 1.03, write 1.11 | none | none: the same results, one assignment fewer | candidate |
| 6 | Byte loops for the line and text scans | what-if 04 | gfortran 3.9 %, nvfortran 1.8 % | gfortran: parse 1.03, write 1.01; nvfortran: parse 1.10 | none | none to conformance (652/652); the gain differs by compiler (each runtime's `scan` costs differently) | candidate |
| 7 | `escape_href` compares integers | what-if 06 | gfortran 0.0 %, nvfortran 0.1 %, ifx 3.3 % | gfortran: none repeated; nvfortran: parse 1.01, render 1.04, write 1.02; ifx: parse 0.98, write 1.00 | none | none | candidate |
| 8 | One compaction per parse | what-if 08 | gfortran 0.7 %, nvfortran 0.3 % | gfortran: parse 1.03, write 0.99; nvfortran: parse 1.05, write 1.00 | internal | none to conformance (652/652): the block parser's tombstones wait for the inline parse's compaction | candidate |
| 9 | The streaming writer's escaping and lines | its share (no experiment) | at most 40.0 % of the stream (gfortran, report): its procedures' own share | - | none | shares the tree writer's escaping (`escape_markdown`) | candidate |
| 10 | `escape_html` into the output buffer | its share (no experiment) | at most 25.8 % of the render (nvfortran, spec): its procedures' own share | - | none | none: the escaped bytes written in place instead of an allocated result | candidate |
| 11 | Integers written without an internal `write` | its share (no experiment) | at most 16.2 % of the render (gfortran, docs): its procedures' own share | - | none | none | candidate |
| 12 | The tree's arrays reserved from the input size | its share (no experiment) | at most 5.5 % of the parse (gfortran, docs): its procedures' own share | - | none | memory: a reservation too large for a small document (the doubling stays as the fallback) | candidate |
| 13 | The load: sanitising and the UTF-8 check | its share (no experiment) | at most 88.1 % of the load (nvfortran, docs): its procedures' own share | - | none (StringiFor for the check) | a valid input is checked once; the repair of an invalid one is StringiFor's (one code point at a time) | not worth it |
| 14 | The tree writer's traversal and style | its share (no experiment) | at most 37.7 % of the write (nvfortran, spec): its procedures' own share | - | none | the round-trip guarantees (read-back, style) are what it computes: no single cause | not worth it |
| 15 | The rendering walk itself | its share (no experiment) | at most 31.7 % of the render (ifx, spec): its procedures' own share | - | none | one event per node, a `select case` on its kind: no single cause | not worth it |
| 16 | Building the tree node by node | its share (no experiment) | at most 18.6 % of the parse (ifx, generated): its procedures' own share | - | internal | spread over many procedures, each a few instructions; the cost of each call is what the trusted reads and LTO remove | not worth it |
| 17 | The block algorithm itself | its share (no experiment) | at most 17.7 % of the parse (ifx, spec): its procedures' own share | - | none | the CommonMark block structure, line by line: no single cause | not worth it |
| 18 | The inline algorithm itself | its share (no experiment) | at most 10.6 % of the parse (nvfortran, docs): its procedures' own share | - | none | the CommonMark algorithm (delimiter runs, brackets, emphasis): no single cause | not worth it |
| 19 | The benchmark driver | its share (no experiment) | at most 0.6 % of the stream (gfortran, report): its procedures' own share | - | none | not the library | not worth it |

The trusted reads (02) are the largest bound and touch only procedures the library does not export. Link-time
optimisation (07) needs no change of code, but an archive of LTO objects links only with the compiler that wrote it,
and much of what it gains with gfortran is the inlining of `status_ok` across modules
([Cross-module optimisation](#cross-module-optimisation-a-what-if)), which 01 and 02 remove in the source. The status
reset (01) is the largest bound of nvfortran's parse. The writer's runs (05), one allocation per accessor (03) and
the byte loops (04) change no behaviour and no API; `escape_href` (06) helps ifx alone, one compaction (08) little.
Of the candidates no experiment measured, the streaming writer's escaping, `escape_html` and `istr` own large shares
of their stages and come with an experiment first. The follow-up plan takes them in three phases: the changes
without an API (03, 04, 05, 06, 08), the internal API (02, then 01), and the build and the unmeasured candidates (07,
`escape_html`, the reservation of the arrays, `istr`), each kept when it reaches half of its bound. No patch touches
the workarounds of the compilers' known defects (szaghi/BARUCH#2 and #3: the assignments made in place of
`move_alloc` for nvfortran, the order of the writer's reads under nvfortran's OpenMP); the conformance of the patched
copies was run with gfortran, and a change of the follow-up plan passes it on the three compilers before it is kept.

The follow-up plan (szaghi/BARUCH#6) has taken candidates 1 to 8 and 10 to 12 in its phases 1 to 3, each step
reaching at least half of its bound, the link-time optimisation for `static-gnu` alone (the shared library gained
under 5 %); what the library runs since is [After the optimisation](#after-the-optimisation). The streaming writer's
escaping (9) and the causes marked "not worth it" are left; the plan's phase 4 takes the copies of the literals, the
tombstones and the parser's own checked writes.
