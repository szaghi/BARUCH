# Performance analysis

<script setup>
import { withBase } from 'vitepress'
</script>

Where BARUCH spends its time and its memory: each stage (load, parse, render, tree writer, streaming writer,
extensions) broken down to the functions it runs, with gfortran 16.2, nvfortran 26.9 and ifx 2026.2, on the corpora
of the [benchmark](/reference/performance#the-corpora); what removing each of the largest bottlenecks gains,
measured on patched copies of the library ([What-if](#what-if)); and the optimisations ranked by that gain
([Backlog](#backlog)), all of them since taken by the optimisation plan they led to.
[Performance](/reference/performance) gives the throughput of each stage; this page gives the reasons behind it. Every number here comes from a summary committed under `scripts/bench/profiles/`, a baseline under
`scripts/bench/baselines/` or an experiment under `scripts/bench/experiments/`, and the script that wrote it, so that
the analysis can be run again and checked (`scripts/docs_perf_trace.py` finds each number of the page in them).

**The data of v0.2.0** (2026-11-30, commit `f306b3b`: v0.2.0's library, two commits of scripts and tests after the
tag). The callgrind sweep of every stage and the benchmark's baseline `2026-11-30` were measured on it; the other
tools' summaries (phases, call trees, callers, cache simulations, DHAT, massif, the extensions) are those of the
library after the optimisation plan, which v0.2.0 changed in the tree writer and the streaming writer alone, by at
most 0.38 % of their instructions ([The sweep](#the-sweep)).

## Summary

The findings about the library after the optimisation plan (szaghi/BARUCH#6, phases 1 to 4), the largest first; each
section below gives the measurements behind its line, and [After the optimisation](#after-the-optimisation) what
changed since the base of the analysis.

1. **The tree writer is still the slowest stage.** It runs 308.1 instructions per input byte on the generated
   document with gfortran (664.1 with nvfortran, 478.2 with ifx), against 216.1 for the load and the parse together
   and 42.1 for the rendering. Its pass over the inline nodes is 66.4 % of it, the escaping of texts 28.9 %, and the
   allocator 29-36 % on every compiler, for 0.71 heap blocks per input byte: the inline state's work arrays and the
   lines it builds, made anew for each block ([Writing](#writing), [Memory](#memory)).
2. **cmark runs 1.2 to 2.4 times fewer instructions than the gfortran build**, stage by stage: 1.6-2.4 times in the
   parse, 1.5-2.1 in the rendering, 1.2-1.6 in the writing, on the three corpora; at v0.1.0, on the generated and
   docs corpora, 2.5-3.3, 4.0-4.4 and 1.4-2.0 ([Against cmark](#against-cmark)). The parse now allocates fewer heap blocks per input byte than cmark's on the
   generated and docs corpora.
3. **The library no longer reads or builds its tree through the public checks.** The parser writes through trusted
   procedures and the renderer and the writer read through them, so `node_ok` runs in no stage (it ran 0.97, 0.36 and
   2.1-2.2 times per input byte in the parse, the rendering and the writer at the base), and the renderer writes each
   string from the document's pool to the HTML in one pass: its allocations went from 0.19 to 0.0024 blocks per
   input byte ([Rendering](#rendering)).
4. **What is left of the parse is the parse.** Inline parsing is 44-48 % of the load and parse of the generated
   document, block parsing 31-36 %, the compaction 3-6 % (it was 10 % of the parse at the base, in two passes); no
   function owns more than 6 % of it with gfortran, the largest being libgfortran's `index` in the inline parser's
   line map ([The parse](#the-parse)).
5. **The compilers differ in the cost of a call, not in the calls.** Every procedure is called as often with the three
   compilers; nvfortran runs 1.7-2.2 times gfortran's instructions, wherever the code copies a string (its
   `pgf90_str_copy_klen` is 18.6 % of its parse and 27.8 % of its rendering), ifx 1.3-1.6 times, in its own code
   more than its runtime ([Compilers](#compilers)).
6. **The work is linear in the size; the memory hierarchy is not.** At the base, the parse lost 17-20 % of its
   throughput from 10 to 100 MB; now as then its instructions per byte stay put between 1 and 10 MB while its
   last-level cache misses triple, as its heap of 15 bytes per input byte outgrows the 36 MiB last level
   ([Scaling](#scaling)).
7. **The extensions cost more, relatively.** One extension that claims nothing adds 2.6-8.5 % to the parse and
   24-69 % to the rendering: its hooks are offered every line and every event, and an extension reads the tree
   through the public accessors, whose checks the core no longer pays ([Extensions](#extensions)).
8. **Every candidate the analysis measured was taken.** Sixteen experiments bounded the changes; each step of the
   plan reached at least half of its bound ([What-if](#what-if), [Backlog](#backlog)). Left: the streaming writer's
   escaping and lines, the load's repair of invalid UTF-8 (StringiFor's, a code point at a time), and the
   algorithms themselves.

## After the optimisation

The optimisation plan (szaghi/BARUCH#6) took the backlog below in four phases: the changes without an API (one
allocation per string accessor, byte loops for the line and text scans, the writer's plain runs, `escape_href` on
integers, one compaction per parse), the internal API (trusted reads inside the library, no allocation for a status
that succeeded), the build and the rest of the backlog (link-time optimisation for `static-gnu`, `escape_html` into
the output buffer, the tree's arrays reserved from the input size, integers written without an internal `write`),
then the structural costs: the renderer and the writer read the strings in place, the parse makes few nodes it then
unlinks, and the parsers write the tree through internal trusted writes. Each step was kept when its instructions
reached at least half of the gain its what-if experiment bounded (experiments 01 to 16, [What-if](#what-if)). The
callgrind sweep run again after the last of them (`profile.sh --all --save`, the same corpora: the docs corpus of
sha256 5d648f0c), in instructions per input byte, at the base and now (v0.2.0, the sweep of 2026-11-30: the
writer's fixes since the plan, szaghi/BARUCH#9 to #12, add 0.02-0.38 % to the tree writer and 0.01-0.03 % to the
streaming writer, and move the other stages by under ten thousand instructions):

| Compiler | Stage | generated | | docs | | spec | |
|---|---|--:|--:|--:|--:|--:|--:|
| gfortran | load | 48.55 | 29.38 | 132.5 | 113.3 | 54.84 | 35.24 |
| gfortran | parse | 480.1 | 186.8 | 349.0 | 127.8 | 302.3 | 130.4 |
| gfortran | render | 130.9 | 42.1 | 120.6 | 34.67 | 79.24 | 33.08 |
| gfortran | write | 724.1 | 308.1 | 541.8 | 241.6 | 415.3 | 211 |
| nvfortran | load | 65.97 | 46.5 | 347.8 | 329.1 | 70.84 | 47.64 |
| nvfortran | parse | 761.6 | 309.9 | 546.9 | 216.6 | 457.3 | 208.6 |
| nvfortran | render | 255.5 | 71.77 | 211.9 | 59.25 | 152.0 | 69.75 |
| nvfortran | write | 1602 | 664.1 | 1162 | 498 | 911.9 | 469.2 |
| ifx | load | 47.34 | 27.47 | 215.1 | 195.7 | 54.54 | 32.69 |
| ifx | parse | 617.1 | 246.4 | 439.9 | 168.2 | 378.9 | 160.8 |
| ifx | render | 285.2 | 54.69 | 200.9 | 43.32 | 119.0 | 45.22 |
| ifx | write | 1149 | 478.2 | 870.5 | 374.5 | 643.1 | 310.6 |

Each pair is the base, then now. The streaming writer's report: gfortran 544.9 to 461.4, nvfortran 1245 to 1040,
ifx 951.8 to 807.6. The load and the parse of the generated document, 528.6 instructions per input byte together with
gfortran at the base, are 29.38 and 186.8 now, far under the combined what-if's 327.4 (experiment 09, which held
neither the reservation of the arrays nor the fourth phase). The parse runs 39 % of the base's instructions with
gfortran, 41 % with nvfortran and 40 % with ifx on the generated document, the rendering 32 %, 28 % and 19 %, the tree
writer 41-43 % on all three; the load 61 %, 70 % and 58 %, its line index scanned byte by byte since step 1.2.
In heap blocks per input byte (DHAT, gfortran, generated document), the parse went from 0.5801 to 0.1246, the
rendering from 0.1904 to 0.002405 and the tree writer from 1.367 to 0.7142.

What the fourth phase changed, the steps after v0.1.0's library: the renderer and the tree writer append a literal,
a destination or a title from the document's pool to their output (through a 256-entry escape table for the HTML)
and ask its length, its backticks or its first and last character without copying it
([Document](/reference/document#errors)): the rendering went from 60.31 to 42.10 instructions per input byte with
gfortran, 137.8 to 71.77 with nvfortran and 92.2 to 54.69 with ifx, the tree writer from 382.0 to 307.7, 982.1 to
662.9 and 648.8 to 477.0 (experiment 14, the step's own patch). The parse then reuses the nodes it is done with (a
block's text node, a delimiter run all used, the `[` of a link) for its next ones instead of unlinking them, and the
compaction moves the nodes in one loop: the parse went from 278.3 to 236.6 with gfortran (experiment 15, no
compaction at all, bounds it at 233.4), the compaction from 44.86 to 8.59 instructions per input byte
([The parse](#the-parse)). Last, the parsers write the tree through internal trusted writes, so that a parse calls the
public checks only for the few block-phase tombstones it unlinks: 186.8 instructions per input byte with gfortran,
309.9 with nvfortran and 246.4 with ifx (experiment 16, the checks answering at once, bounded the gain at 207.1,
340.7 and 278.6: the trusted writes also skip the status and the dispatch). The benchmark's baseline after the
plan is `2026-11-29-5`, and v0.2.0's is `2026-11-30` ([Performance](/reference/performance#the-baseline)).

The figures, the tables and the prose of the sections below describe the library after the plan: every summary they
read was measured again on it (callgrind, phases, the extensions, the cache simulations, DHAT, massif, the callers,
the matches across compilers, the call trees), except the timings of [Scaling](#scaling) and the cross-module
what-if of [Compilers](#compilers), which were measured at the base and say so, and the what-if experiments and
the backlog, each measured on the library it changed. The callgrind summaries, and the tables and figures drawn from
them alone, are v0.2.0's (the sweep of 2026-11-30); the tables of phases, call trees, groups and allocations of the
tree writer and the streaming writer still read the summaries of the library before its fixes, whose totals are
0.01-0.38 % under v0.2.0's.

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
committed summary it reproduces: the latest `DATE-COMPILER-CORPUS-STAGE.tsv` of the same compiler, corpus and stage,
chosen before the runs start. It prints both totals and their ratio (new / committed) with the result: `same` (the
instructions exact), `DIFFERS, slower` or `DIFFERS, faster` (exit status 1), or `other corpus` when the input is not
the summary's (its SHA-256: the docs corpus is made from repositories that change, and the committed summaries read
the one of SHA-256 `5d648f0c`, kept in `build/bench/corpus/docs.md`). With `--save` each new summary is also saved
as the latest of its name, and the comparison is still with the one saved before the sweep: a new summary is never
compared with itself, and the next sweep compares with it. Run from the repository's directory with that docs corpus,
at the commit of the committed summaries, it reproduced the 13 gfortran totals exactly; from a copy of the repository
at another path, the totals that depend on the stack's alignment can move by the amounts above.

The summaries committed now are those of the sweep of 2026-11-30, run with `--save` at v0.2.0 (commit `f306b3b`) with
the three compilers. Against the ones before them (the library after the optimisation plan) it read `DIFFERS, slower`
on the tree writer, by 0.02 %, 0.14 % and 0.38 % with gfortran (the specification, the generated document, the docs
corpus), 0.10 %, 0.18 % and 0.22 % with nvfortran, 0.16 %, 0.26 % and 0.32 % with ifx: the writer's fixes of
szaghi/BARUCH#9 to #12, in v0.2.0. The streaming writer moved by 0.01-0.03 %. Every other row read the ratio 1.0000:
nvfortran's totals the same, ifx's the same or under ten thousand instructions apart, gfortran's a few
instructions to a few thousand apart (a rebuilt driver). The docs corpus made that day from `~/fortran` was no longer
the summaries' (SHA-256 `23174fe1`, 4 % longer: the pages had changed), so the sweep ran on the corpus they read,
SHA-256 `5d648f0c`, which every other summary of the page reads too.

## The parse

The benchmark's parse column is two stages: `load` (the bytes sanitised into valid UTF-8 with one kind of line
ending, then indexed by line) and `parse` (the indexed source to the tree). The `phases` tool splits each into the
procedures that do its work: `sanitize`, `index_lines` and `set_source` for the load; for the parse, block parsing
(`parse_blocks`), inline parsing (`parse_inlines`), the link references (`build` and `lookup`), the extensions'
post-process and the compaction of the tree (`compact`, which removes the nodes the parse left as tombstones, once at
the end of the inline phase). The figure stacks them, in instructions per input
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
| spec | gfortran | 165.7 | 35.2 | 77.8 | 47.0 | 0.5 | 0.0 | 5.1 | 99.96 % |
| spec | nvfortran | 256.3 | 47.6 | 111.4 | 86.1 | 0.6 | 0.0 | 10.3 | 99.93 % |
| spec | ifx | 193.5 | 32.7 | 90.2 | 64.7 | 0.7 | 0.0 | 5.1 | 99.93 % |
| generated | gfortran | 216.1 | 29.4 | 77.2 | 94.7 | 6.3 | 0.0 | 8.6 | 100.00 % |
| generated | nvfortran | 356.4 | 46.5 | 111.4 | 160.4 | 18.8 | 0.0 | 19.2 | 100.00 % |
| generated | ifx | 273.9 | 27.5 | 95.7 | 130.2 | 11.6 | 0.0 | 8.9 | 100.00 % |
| docs | gfortran | 241.1 | 113.3 | 40.6 | 79.1 | 1.5 | 0.0 | 6.7 | 100.00 % |
| docs | nvfortran | 545.7 | 329.1 | 60.0 | 138.7 | 2.9 | 0.0 | 15.0 | 100.00 % |
| docs | ifx | 363.9 | 195.7 | 51.3 | 107.8 | 2.1 | 0.0 | 7.0 | 100.00 % |

Inline parsing is the largest phase of the generated document, whose paragraphs are dense with emphasis, links and
code spans: 44-48 % of the load and parse. On the specification block parsing is the larger (43-47 %, inline parsing
28-34 %), and on the docs corpus the load is (47-60 %, the repair below). The compaction is 1.9-5.4 %, the references
at most 5.3 %, the post-process nothing, as no extension is registered.

The load costs 27-48 instructions per byte when the input is valid UTF-8 (spec, generated), and 3.9 times more
(gfortran; 7.1 times with nvfortran and with ifx) on the docs corpus, which is not: one page of the corpus holds
Latin-1 bytes (`Caff\xe8`, 11 invalid bytes at offset 168129 of 6.3 MB). One invalid byte sends the whole document
through StringiFor's repair (`to_valid_utf8`), which walks it a code point at a time: two calls of `utf8_unit_len`
per byte, and one copy of one character per byte (`memcpy` with gfortran, `pgf90_str_copy_klen` with nvfortran,
`for_cpystr` with ifx): the phase `sanitize` costs 97.2 instructions per byte with gfortran, 306.4 with nvfortran and
175.2 with ifx, against 12.9 for the check alone on valid input (gfortran, generated). On valid input the rest of the
load is `index_lines`, a loop over the bytes for the line endings: 16.4 instructions per byte (gfortran, generated).

The same instructions by group, as a share of the load and the parse together (the groups overlap: see
[The summary](#the-summary)):

| Corpus | Compiler | sanitise | index_lines | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 10.0 % | 10.7 % | 0.0 % | 0.6 % | 13.6 % | 16.8 % | 8.4 % | 8.3 % |
| spec | nvfortran | 9.3 % | 9.2 % | 0.0 % | 0.6 % | 39.7 % | 6.0 % | 14.0 % | 1.4 % |
| spec | ifx | 5.5 % | 10.9 % | 0.0 % | 0.6 % | 18.9 % | 10.8 % | 9.8 % | 6.5 % |
| generated | gfortran | 6.0 % | 7.6 % | 0.0 % | 0.4 % | 14.9 % | 11.7 % | 7.7 % | 3.7 % |
| generated | nvfortran | 6.6 % | 6.4 % | 0.0 % | 0.4 % | 39.9 % | 5.4 % | 12.6 % | 1.6 % |
| generated | ifx | 2.5 % | 7.5 % | 0.0 % | 0.4 % | 24.3 % | 6.1 % | 9.7 % | 2.4 % |
| docs | gfortran | 40.3 % | 6.6 % | 0.0 % | 0.5 % | 12.6 % | 14.6 % | 5.0 % | 9.4 % |
| docs | nvfortran | 56.1 % | 4.1 % | 0.0 % | 0.3 % | 52.4 % | 2.2 % | 5.8 % | 0.5 % |
| docs | ifx | 48.1 % | 5.6 % | 0.0 % | 0.4 % | 20.0 % | 3.7 % | 5.5 % | 1.6 % |

The validation of handles and statuses is gone from the parse (0.0 %: the parser reads and writes its tree through the
library's trusted procedures, and calls the public checks only to unlink the few block-phase tombstones), and the
public accessors 0.3-0.6 %. The compiler's runtime is 13-15 % with gfortran (`index` and `len_trim` for the most),
19-24 % with ifx and 40-52 % with nvfortran, whose string copies (`pgf90_str_copy_klen`: 18.6 % of the parse of the
generated document) and allocations go through libnvf; the allocator is 5.0-8.4 % with gfortran, 5.5-9.8 % with ifx
and 5.8-14.0 % with nvfortran. The parse of the generated document allocates 0.12-0.13 heap blocks per input byte with
gfortran and nvfortran and 0.09 with ifx ([Memory](#memory)).

The 20 functions of the parse stage (load excluded) with the most exclusive instructions, on the generated document,
with their share of the stage, their instructions and calls per input byte:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `_gfortran_string_index` | libgfortran.so.5.0.0 | 5.79 % | 10.81 | 0.0217 |
| 2 | `__baruch_blocks_MOD_incorporate_line` | baruch_bench | 5.12 % | 9.56 | 0.023 |
| 3 | `__baruch_inlines_MOD_parse_inline` | baruch_bench | 4.17 % | 7.781 | 0.0673 |
| 4 | `__baruch_blocks_state_MOD_find_nonspace` | baruch_bench | 4.03 % | 7.523 | 0.116 |
| 5 | `_int_free` | libc.so.6 | 3.38 % | 6.322 | 0.116 |
| 6 | `_gfortran_string_len_trim` | libgfortran.so.5.0.0 | 3.17 % | 5.926 | 0.494 |
| 7 | `__baruch_document_MOD_set_string_trusted` | baruch_bench | 2.96 % | 5.53 | 0.0636 |
| 8 | `__baruch_document_MOD_clear_node` | baruch_bench | 2.73 % | 5.101 | 0.0662 |
| 9 | `malloc` | libc.so.6 | 2.57 % | 4.793 | 0.111 |
| 10 | `__memcpy_avx_unaligned_erms` | libc.so.6 | 2.50 % | 4.678 | 0.245 |
| 11 | `__baruch_inlines_MOD_add_node` | baruch_bench | 2.49 % | 4.642 | 0.0319 |
| 12 | `__baruch_document_MOD_append_child_trusted` | baruch_bench | 2.45 % | 4.576 | 0.0851 |
| 13 | `__baruch_inlines_MOD_flush_text.part.0` | baruch_bench | 2.37 % | 4.432 | 0.0286 |
| 14 | `__baruch_blocks_MOD_try_core_starts` | baruch_bench | 2.34 % | 4.377 | 0.0241 |
| 15 | `__baruch_blocks_MOD_continue_core` | baruch_bench | 2.30 % | 4.302 | 0.0688 |
| 16 | `__baruch_blocks_state_MOD_set_flag` | baruch_bench | 2.16 % | 4.037 | 0.121 |
| 17 | `__baruch_document_MOD_move_nodes` | baruch_bench | 2.12 % | 3.969 | 9.99e-08 |
| 18 | `__baruch_blocks_MOD_add_text` | baruch_bench | 1.87 % | 3.489 | 0.0228 |
| 19 | `free` | libc.so.6 | 1.84 % | 3.442 | 0.111 |
| 20 | `__baruch_document_MOD_compact` | baruch_bench | 1.83 % | 3.426 | 9.99e-08 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 18.60 % | 57.65 | 0.267 |
| 2 | `pgf90_alloc04a_i8` | libnvf.so | 4.74 % | 14.69 | 0.119 |
| 3 | `__builtin_va_gparg1` | libnvc.so | 3.80 % | 11.77 | 0.49 |
| 4 | `pgf90_str_index_klen` | libnvf.so | 3.74 % | 11.59 | 0.0217 |
| 5 | `baruch_inlines_source_byte_` | baruch_bench | 3.21 % | 9.962 | 0.143 |
| 6 | `baruch_inlines_parse_inline_` | baruch_bench | 2.89 % | 8.952 | 0.0673 |
| 7 | `baruch_blocks_incorporate_line_` | baruch_bench | 2.64 % | 8.175 | 0.023 |
| 8 | `baruch_document_clear_node_` | baruch_bench | 2.42 % | 7.512 | 0.0863 |
| 9 | `_int_free` | libc.so.6 | 2.25 % | 6.982 | 0.129 |
| 10 | `baruch_blocks_state_find_nonspace_` | baruch_bench | 2.13 % | 6.596 | 0.116 |
| 11 | `pgf90_dealloc03a_i8` | libnvf.so | 2.07 % | 6.429 | 0.117 |
| 12 | `malloc` | libc.so.6 | 1.88 % | 5.818 | 0.129 |
| 13 | `baruch_document_node_kind_trusted_` | baruch_bench | 1.59 % | 4.922 | 0.352 |
| 14 | `baruch_document_put_string_` | baruch_bench | 1.56 % | 4.831 | 0.0636 |
| 15 | `baruch_blocks_state_set_flag_` | baruch_bench | 1.48 % | 4.596 | 0.121 |
| 16 | `baruch_document_detach_` | baruch_bench | 1.41 % | 4.365 | 0.117 |
| 17 | `baruch_blocks_try_core_starts_` | baruch_bench | 1.39 % | 4.319 | 0.0241 |
| 18 | `free` | libc.so.6 | 1.29 % | 4.008 | 0.129 |
| 19 | `baruch_document_append_child_trusted_` | baruch_bench | 1.29 % | 3.999 | 0.0851 |
| 20 | `__c_mset4_avx` | libnvc.so | 1.16 % | 3.583 | 0.173 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `for_cpstr_eq` | baruch_bench | 7.59 % | 18.69 | 0.635 |
| 2 | `baruch_blocks_MP_incorporate_line_` | baruch_bench | 3.99 % | 9.832 | 0.023 |
| 3 | `baruch_inlines_MP_add_node_` | baruch_bench | 3.80 % | 9.357 | 0.0605 |
| 4 | `baruch_document_MP_clear_node_` | baruch_bench | 3.75 % | 9.239 | 0.0863 |
| 5 | `baruch_inlines_MP_parse_inline_` | baruch_bench | 3.70 % | 9.109 | 0.0673 |
| 6 | `baruch_document_MP_new_node_trusted_` | baruch_bench | 2.66 % | 6.553 | 0.0662 |
| 7 | `baruch_blocks_MP_add_text_` | baruch_bench | 2.57 % | 6.329 | 0.0228 |
| 8 | `for_allocate_handle` | baruch_bench | 2.53 % | 6.235 | 0.0904 |
| 9 | `baruch_blocks_MP_continue_core_` | baruch_bench | 2.36 % | 5.819 | 0.0688 |
| 10 | `for_cpystr` | baruch_bench | 2.31 % | 5.693 | 0.261 |
| 11 | `for_index` | baruch_bench | 2.31 % | 5.691 | 0.0217 |
| 12 | `baruch_blocks_state_MP_find_nonspace_` | baruch_bench | 2.31 % | 5.686 | 0.116 |
| 13 | `baruch_document_MP_set_string_trusted_` | baruch_bench | 2.14 % | 5.276 | 0.0636 |
| 14 | `baruch_blocks_MP_try_core_starts_` | baruch_bench | 2.13 % | 5.253 | 0.0241 |
| 15 | `baruch_document_MP_append_child_trusted_` | baruch_bench | 1.99 % | 4.902 | 0.0851 |
| 16 | `_int_free` | libc.so.6 | 1.98 % | 4.88 | 0.0904 |
| 17 | `baruch_document_MP_put_string_` | baruch_bench | 1.86 % | 4.576 | 0.0636 |
| 18 | `__memcpy_avx_unaligned_erms` | libc.so.6 | 1.77 % | 4.362 | 0.236 |
| 19 | `baruch_blocks_state_MP_set_flag_` | baruch_bench | 1.76 % | 4.345 | 0.121 |
| 20 | `malloc` | libc.so.6 | 1.65 % | 4.066 | 0.0904 |

:::

No function dominates any more. With gfortran the largest is libgfortran's `index` (5.8 % of the parse, most of it
in the inline parser's line map of each paragraph, `map_lines`), then the block parser's line loop (`incorporate_line`,
`find_nonspace`) and the inline loop (`parse_inline`); `len_trim` is called half a time per input byte. The trusted
writes that build the tree (`set_string_trusted`, `clear_node`, `append_child_trusted`) are 2.5-3.0 % each, and the
compaction, once per parse, 4.0 % in `move_nodes` and `compact` together: it moves the live nodes down and copies the
live strings, so its cost grows with the tree, not with the few tombstones left. With nvfortran nearly a fifth of the
parse is the runtime's string copy (`pgf90_str_copy_klen`, 0.27 calls per input byte).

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
| 2 | `parse_inlines` | `parse` | 58.7 % | 109.6 |
| 3 | `parse_block` | `parse_inlines` | 51.0 % | 95.3 |
| 4 | `parse_inline` | `parse_block` | 33.4 % | 62.3 |
| 5 | `handle_close_bracket` | `parse_inline` | 9.1 % | 16.9 |
| 5 | `handle_delim` | `parse_inline` | 8.1 % | 15.1 |
| 5 | `handle_newline` | `parse_inline` | 5.5 % | 10.2 |
| 4 | `map_lines` | `parse_block` | 7.5 % | 13.9 |
| 5 | `_gfortran_string_index` | `map_lines` | 5.4 % | 10.1 |
| 4 | `process_emphasis` | `parse_block` | 3.8 % | 7.1 |
| 3 | `compact` | `parse_inlines` | 4.6 % | 8.6 |
| 2 | `parse_blocks` | `parse` | 41.3 % | 77.2 |
| 3 | `incorporate_line` | `parse_blocks` | 40.3 % | 75.3 |
| 4 | `add_text` | `incorporate_line` | 11.9 % | 22.3 |
| 5 | `close_blocks` | `add_text` | 5.8 % | 10.8 |
| 6 | `finish_paragraph` | `close_blocks` | 5.5 % | 10.3 |
| 7 | `extract_definitions` | `finish_paragraph` | 3.6 % | 6.8 |
| 4 | `try_core_starts` | `incorporate_line` | 11.6 % | 21.6 |
| 5 | `open_core` | `try_core_starts` | 6.4 % | 11.9 |
| 6 | `close_blocks` | `open_core` | 4.0 % | 7.5 |
| 7 | `finish_paragraph` | `close_blocks` | 3.5 % | 6.5 |
| 4 | `continue_core` | `incorporate_line` | 4.1 % | 7.6 |
| 4 | `find_nonspace` | `incorporate_line` | 4.1 % | 7.6 |

The inline parsing is 58.7 % of the parse, and `parse_inline`, the loop over the bytes of a paragraph, 33.4 %: the
links closed at each `]` (`handle_close_bracket`, 9.1 %), the delimiter runs (`handle_delim`, 8.1 %) and the line
endings (`handle_newline`, 5.5 %). The line map of each paragraph (`map_lines`, 7.5 %) is mostly libgfortran's
`index` (5.4 %), the emphasis 3.8 %, the compaction 4.6 %. The block parsing (41.3 %) is the line loop,
`incorporate_line`, split between adding the text of paragraphs (`add_text`, 11.9 %) and opening blocks
(`try_core_starts`, 11.6 %), each closing the blocks a line ends (the paragraphs' definitions extracted on the way).

## Rendering

`render_html` walks the tree once (`walk_step`, the same iterator as [the walk](/reference/walk), events entering
and leaving each node) and, for each event, offers it to the extensions' `write_html` hooks and otherwise writes the
core's HTML (`render_core`, a `select case` on the node's kind) into an output buffer (`put`) whose capacity starts at
twice the source and doubles when full; the result is then copied out of the buffer. A text, a code span, a title or
a destination goes from the document's string pool into the buffer in one pass, escaped through a 256-entry table on
the way (`put_string_trusted` and `put_bytes`, internal procedures of the document, [Document](/reference/document#errors)).
The phases: `walk` (`walk_step`), `nodes` (`render_tree`, `render_core` and what they call: `code_block`,
`in_tight_list`, `istr`, and the document's in-place writes, the escaping included), `escaping` (`escape_html` and
`escape_href`, which the core no longer calls: the extensions and the standalone page's title do), `buffer` (`put`,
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
| spec | gfortran | 33.1 | 5.9 | 23.6 | 0.0 | 2.2 | 0.0 | 1.4 | 95.91 % | 0.0408 | 811 | 0 | 0.00 |
| spec | nvfortran | 69.8 | 7.7 | 50.8 | 0.0 | 10.5 | 0.0 | 0.8 | 98.86 % | 0.0408 | 1711 | 0 | 0.00 |
| spec | ifx | 45.2 | 8.8 | 31.7 | 0.0 | 3.3 | 0.0 | 1.4 | 96.87 % | 0.0408 | 1109 | 0 | 0.00 |
| generated | gfortran | 42.1 | 13.0 | 25.1 | 0.0 | 3.8 | 0.0 | 0.1 | 99.69 % | 0.0870 | 484 | 0 | 0.00 |
| generated | nvfortran | 71.8 | 16.9 | 37.6 | 0.0 | 17.2 | 0.0 | 0.2 | 99.73 % | 0.0870 | 825 | 0 | 0.00 |
| generated | ifx | 54.7 | 19.5 | 29.7 | 0.0 | 5.4 | 0.0 | 0.1 | 99.76 % | 0.0870 | 628 | 0 | 0.00 |
| docs | gfortran | 34.7 | 8.7 | 23.2 | 0.0 | 2.6 | 0.0 | 0.1 | 99.60 % | 0.0590 | 588 | 0 | 0.00 |
| docs | nvfortran | 59.2 | 11.3 | 36.1 | 0.0 | 11.7 | 0.0 | 0.2 | 99.66 % | 0.0590 | 1005 | 0 | 0.00 |
| docs | ifx | 43.3 | 13.1 | 26.3 | 0.0 | 3.8 | 0.0 | 0.1 | 99.68 % | 0.0590 | 734 | 0 | 0.00 |

Since the strings go from the pool to the buffer in one pass (szaghi/BARUCH#6, steps 3.2 and 4.1), the rendering is
the walk and the per-node code, 5.9 to 19.5 and 23.2 to 50.8 instructions per input byte of the 33.1 to 71.8 (the
escaping is in `nodes`), then the buffer (2.2 to 17.2: most with nvfortran). An event costs 484 to 811 instructions
with gfortran, 628 to 1109 with ifx and 825 to 1711 with nvfortran. The buffer never grows: its first
capacity, twice the source, holds every HTML of the three corpora (1.11-1.18 bytes of HTML per input byte), so 0
reallocations per MB of output on the three compilers. The hooks cost nothing here, no extension being registered
([Extensions](#extensions) measures them).

The groups, as shares of the rendering:

| Corpus | Compiler | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 0.0 % | 2.2 % | 3.1 % | 14.8 % | 4.7 % | 10.1 % |
| spec | nvfortran | 0.0 % | 1.4 % | 53.2 % | 2.2 % | 5.8 % | 0.0 % |
| spec | ifx | 0.0 % | 1.7 % | 16.8 % | 9.6 % | 7.1 % | 7.5 % |
| generated | gfortran | 0.0 % | 2.7 % | 0.2 % | 4.7 % | 0.7 % | 4.0 % |
| generated | nvfortran | 0.0 % | 2.0 % | 37.7 % | 0.3 % | 0.7 % | 0.0 % |
| generated | ifx | 0.0 % | 2.1 % | 5.3 % | 2.5 % | 0.7 % | 2.3 % |
| docs | gfortran | 0.0 % | 2.3 % | 0.6 % | 7.6 % | 3.0 % | 4.6 % |
| docs | nvfortran | 0.0 % | 1.6 % | 39.5 % | 1.1 % | 2.3 % | 0.0 % |
| docs | ifx | 0.0 % | 1.8 % | 7.3 % | 3.7 % | 2.0 % | 3.2 % |

No event goes through the public checks (validation 0.0 %, the public accessors 1.4-2.7 %, the rest of the reading
being the trusted reads), and no string is copied before it is written: the allocator is 0.7 % of the gfortran
rendering of the generated document and 0.7-7.1 % everywhere (the specification's many small documents the most),
2.4 heap blocks per thousand input bytes ([Memory](#memory)). The largest function is the copy-and-escape loop itself
(`put_bytes`, 24.6 % of the gfortran rendering of the generated document, 10.4 instructions per input byte), then
the walk (`walk_step` and its `go_to`, 23.8 %). `istr`, the integer of an ordered list's `start` or a heading's
level, builds its digits itself since step 3.4.

At the base ifx rendered the generated document with more instructions than nvfortran (285 against 256 per byte):
`escape_href` compared characters, and ifx compiles each comparison of two characters into a call of its runtime
(`for_cpstr_le`, `for_cpstr_ge`). The bytes are compared as integers since step 1.4, and the destinations go through
the escape table since 4.1: ifx renders it with 54.7 instructions per byte, between gfortran's 42.1 and nvfortran's
71.8, whose runtime copies each piece of output (`pgf90_str_copy_klen`, 27.8 % of its rendering).

The 10 functions of the rendering with the most exclusive instructions, generated document:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `__baruch_document_MOD_put_bytes` | baruch_bench | 24.58 % | 10.35 | 0.0387 |
| 2 | `__baruch_walk_MOD_walk_step` | baruch_bench | 16.67 % | 7.021 | 0.0877 |
| 3 | `__baruch_html_MOD_render_tree` | baruch_bench | 11.88 % | 5.002 | 9.99e-08 |
| 4 | `__baruch_html_MOD_render_core` | baruch_bench | 9.50 % | 4.001 | 0.0871 |
| 5 | `go_to.1` | baruch_bench | 7.13 % | 3.001 | 0.0861 |
| 6 | `__baruch_html_MOD_put` | baruch_bench | 6.62 % | 2.786 | 0.0663 |
| 7 | `__memcpy_avx_unaligned_erms` | libc.so.6 | 4.01 % | 1.688 | 0.108 |
| 8 | `__baruch_document_MOD_put_run` | baruch_bench | 3.88 % | 1.634 | 0.0389 |
| 9 | `__baruch_document_MOD_node_kind_trusted` | baruch_bench | 3.85 % | 1.619 | 0.18 |
| 10 | `__baruch_document_MOD_put_string_trusted` | baruch_bench | 3.31 % | 1.392 | 0.0387 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 27.78 % | 19.94 | 0.108 |
| 2 | `baruch_document_put_bytes_` | baruch_bench | 14.46 % | 10.38 | 0.0387 |
| 3 | `baruch_walk_walk_step_` | baruch_bench | 10.05 % | 7.215 | 0.0877 |
| 4 | `__builtin_va_gparg1` | libnvc.so | 7.26 % | 5.207 | 0.217 |
| 5 | `baruch_html_render_core_` | baruch_bench | 5.61 % | 4.027 | 0.0871 |
| 6 | `baruch_walk_walk_step_go_to` | baruch_bench | 5.40 % | 3.875 | 0.0861 |
| 7 | `baruch_html_render_tree_` | baruch_bench | 5.25 % | 3.766 | 9.99e-08 |
| 8 | `baruch_html_put_` | baruch_bench | 4.28 % | 3.074 | 0.0668 |
| 9 | `baruch_document_node_kind_trusted_` | baruch_bench | 3.70 % | 2.655 | 0.19 |
| 10 | `baruch_document_put_run_` | baruch_bench | 3.12 % | 2.238 | 0.0393 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `baruch_document_MP_put_bytes_` | baruch_bench | 16.56 % | 9.054 | 0.0387 |
| 2 | `baruch_walk_MP_walk_step_` | baruch_bench | 16.56 % | 9.054 | 0.0877 |
| 3 | `baruch_html_MP_render_core_` | baruch_bench | 14.45 % | 7.905 | 0.0871 |
| 4 | `baruch_html_MP_render_tree_` | baruch_bench | 9.29 % | 5.078 | 9.99e-08 |
| 5 | `baruch_walk_MP_default_class_` | baruch_bench | 6.82 % | 3.731 | 0.0861 |
| 6 | `baruch_walkwalk_step_MP_go_to_` | baruch_bench | 6.46 % | 3.531 | 0.0861 |
| 7 | `baruch_html_MP_put_` | baruch_bench | 5.99 % | 3.274 | 0.0668 |
| 8 | `for_cpystr` | baruch_bench | 4.21 % | 2.303 | 0.107 |
| 9 | `baruch_document_MP_put_run_` | baruch_bench | 3.81 % | 2.081 | 0.0393 |
| 10 | `baruch_document_MP_node_kind_trusted_` | baruch_bench | 3.29 % | 1.799 | 0.18 |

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
| spec | gfortran | 211.0 | 54.4 | 85.9 | 2.5 | 52.2 | 11.4 | 4.5 | 0.0 | 100.00 % | 187.1 | 0 | 1111 |
| spec | nvfortran | 468.7 | 130.7 | 176.8 | 1.3 | 118.3 | 25.1 | 16.5 | 0.0 | 100.00 % | 377.0 | 0 | 1111 |
| spec | ifx | 310.1 | 87.1 | 131.4 | 5.3 | 56.3 | 19.4 | 10.5 | 0.0 | 100.00 % | 289.4 | 0 | 1111 |
| generated | gfortran | 307.7 | 96.4 | 92.8 | 31.9 | 55.1 | 22.1 | 9.4 | 0.0 | 100.00 % | 188.3 | 0 | 2401 |
| generated | nvfortran | 662.9 | 277.2 | 157.2 | 21.0 | 129.5 | 43.6 | 34.3 | 0.0 | 100.00 % | 269.2 | 0 | 2401 |
| generated | ifx | 476.9 | 146.1 | 151.0 | 63.8 | 62.7 | 31.5 | 21.9 | 0.0 | 100.00 % | 324.3 | 0 | 2401 |
| docs | gfortran | 240.7 | 77.5 | 76.8 | 10.2 | 52.3 | 16.9 | 6.9 | 0.0 | 100.00 % | 126.7 | 3 | 2857 |
| docs | nvfortran | 496.9 | 201.1 | 120.5 | 3.0 | 116.3 | 30.8 | 25.2 | 0.0 | 100.00 % | 179.9 | 3 | 2857 |
| docs | ifx | 373.4 | 123.8 | 128.8 | 22.3 | 56.9 | 25.4 | 16.1 | 0.0 | 100.00 % | 220.1 | 0 | 2857 |

The writer is the slowest stage on every compiler: 211-308 instructions per input byte with gfortran, against
166-241 for the load and the parse together and 33-42 for the rendering. Its phases are all named (100 %), and none
dominates: on the generated document with gfortran the traversal is 31 %, the escaping 30 %, the read-back checks
10 % (1 % on the specification, whose emphasis is sparse), the output 18 %, the style 7 %, the hooks' empty loop 3 %.
Escaping costs 127-188 instructions per byte of text with gfortran, 180-377 with nvfortran, 220-324 with ifx. The
search for other delimiters almost never runs: 0 retries on the specification and the generated document, 3 blocks
on the docs corpus. What these checks buy has one known gap: paragraphs of emphases with runs of `_` at a text's
edges, which a fuzz generator aimed at them still finds failing the round trip (szaghi/BARUCH#13, open, the residual
class of #12: [What is left](/reference/conformance#what-is-left)). The numbers here are those of the writer with
that gap open.

| Corpus | Compiler | validation | accessors | runtime | libc | allocator | copies |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 0.0 % | 0.8 % | 19.6 % | 40.1 % | 35.2 % | 4.8 % |
| spec | nvfortran | 0.0 % | 0.6 % | 58.2 % | 14.4 % | 34.2 % | 1.2 % |
| spec | ifx | 0.0 % | 0.6 % | 44.9 % | 17.4 % | 35.5 % | 3.1 % |
| generated | gfortran | 0.0 % | 0.6 % | 14.8 % | 35.1 % | 31.4 % | 3.5 % |
| generated | nvfortran | 0.0 % | 0.4 % | 51.4 % | 13.6 % | 35.3 % | 0.5 % |
| generated | ifx | 0.0 % | 0.4 % | 40.4 % | 16.7 % | 35.2 % | 2.0 % |
| docs | gfortran | 0.0 % | 0.7 % | 18.6 % | 32.3 % | 28.9 % | 3.2 % |
| docs | nvfortran | 0.0 % | 0.5 % | 51.1 % | 13.4 % | 34.0 % | 0.7 % |
| docs | ifx | 0.0 % | 0.5 % | 41.7 % | 16.0 % | 33.2 % | 2.1 % |

The groups say where the writer's instructions go now that it reads the tree in place (validation 0.0 %, the
public accessors under 1 %): the allocator is 29-36 % of the writer on every compiler, more than in the parse or the
rendering, for 0.71 heap blocks per input byte with gfortran on the generated document, most of them the inline
state's work arrays of each block and each pass (`match_brackets`, `inline_pass`) and the lines of the output
(`emit_line`), each grown from empty (2401 buffer allocations per MB written). libgfortran's `index`, a character
looked up in a set by the escaping (0.27 calls per input byte), is 13 % of the gfortran writer, the largest function
of the stage; nvfortran's and ifx's runtimes are 40-58 % of theirs.

The 10 functions of the tree writer with the most exclusive instructions, generated document:

| # | Function (gfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `_gfortran_string_index` | libgfortran.so.5.0.0 | 12.96 % | 39.93 | 0.273 |
| 2 | `_int_free` | libc.so.6 | 11.43 % | 35.22 | 0.631 |
| 3 | `malloc` | libc.so.6 | 8.75 % | 26.95 | 0.625 |
| 4 | `__baruch_writer_MOD_escape_text` | baruch_bench | 7.08 % | 21.82 | 0.0286 |
| 5 | `free` | libc.so.6 | 6.29 % | 19.37 | 0.625 |
| 6 | `__baruch_writer_MOD_enter_inline` | baruch_bench | 3.05 % | 9.387 | 0.0552 |
| 7 | `__memcpy_avx_unaligned_erms` | libc.so.6 | 3.04 % | 9.381 | 0.606 |
| 8 | `__baruch_writer_MOD_last_closers` | baruch_bench | 2.67 % | 8.226 | 0.0286 |
| 9 | `realloc` | libc.so.6 | 2.41 % | 7.417 | 0.0905 |
| 10 | `__baruch_writer_MOD_match_brackets` | baruch_bench | 2.06 % | 6.346 | 0.0286 |

::: details nvfortran

| # | Function (nvfortran) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `pgf90_str_copy_klen` | libnvf.so | 14.06 % | 93.34 | 0.473 |
| 2 | `pgf90_alloc04a_i8` | libnvf.so | 11.56 % | 76.75 | 0.624 |
| 3 | `pgf90_str_index_klen` | libnvf.so | 7.02 % | 46.65 | 0.271 |
| 4 | `baruch_writer_escape_text_` | baruch_bench | 5.86 % | 38.93 | 0.0286 |
| 5 | `_int_free` | libc.so.6 | 5.51 % | 36.58 | 0.662 |
| 6 | `pgf90_dealloc03a_i8` | libnvf.so | 4.90 % | 32.52 | 0.591 |
| 7 | `malloc` | libc.so.6 | 4.49 % | 29.79 | 0.662 |
| 8 | `__builtin_va_gparg1` | libnvc.so | 3.90 % | 25.9 | 1.11 |
| 9 | `free` | libc.so.6 | 3.09 % | 20.51 | 0.662 |
| 10 | `pgf90_alloc04_chka_i8` | libnvf.so | 2.56 % | 17 | 0.567 |

:::

::: details ifx

| # | Function (ifx) | Object | Exclusive | Ir/B | Calls/B |
|--:|---|---|--:|--:|--:|
| 1 | `for_allocate_handle` | baruch_bench | 8.15 % | 38.97 | 0.565 |
| 2 | `_int_free` | libc.so.6 | 6.56 % | 31.36 | 0.565 |
| 3 | `for_index_back` | baruch_bench | 5.98 % | 28.59 | 0.029 |
| 4 | `baruch_writer_MP_escape_text_` | baruch_bench | 5.75 % | 27.51 | 0.0286 |
| 5 | `malloc` | libc.so.6 | 5.32 % | 25.43 | 0.565 |
| 6 | `for_deallocate_handle` | baruch_bench | 4.49 % | 21.46 | 0.565 |
| 7 | `for_index` | baruch_bench | 3.71 % | 17.73 | 0.244 |
| 8 | `free` | libc.so.6 | 3.66 % | 17.51 | 0.565 |
| 9 | `_mm_malloc` | baruch_bench | 3.31 % | 15.81 | 0.565 |
| 10 | `unset_signal_ops` | baruch_bench | 2.60 % | 12.42 | 1.13 |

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
| 2 | `write_markdown_document` | `write_markdown_character` | 100.0 % | 307.7 |
| 3 | `enter_block` | `write_markdown_document` | 95.3 % | 293.4 |
| 4 | `write_inline_lines` | `enter_block` | 83.3 % | 256.2 |
| 5 | `inline_content` | `write_inline_lines` | 75.5 % | 232.4 |
| 6 | `inline_pass` | `inline_content` | 66.4 % | 204.4 |
| 7 | `enter_inline` | `inline_pass` | 42.9 % | 132.0 |
| 8 | `escape_text` | `enter_inline` | 28.9 % | 88.8 |
| 7 | `leave_inline` | `inline_pass` | 13.6 % | 41.7 |
| 8 | `finish_link` | `leave_inline` | 9.2 % | 28.4 |
| 7 | `prepass` | `inline_pass` | 7.5 % | 23.0 |
| 6 | `emphasis_reads_back` | `inline_content` | 7.2 % | 22.1 |
| 5 | `emit_text` | `write_inline_lines` | 7.4 % | 22.9 |
| 6 | `emit_line` | `emit_text` | 4.0 % | 12.2 |
| 6 | `_gfortran_string_index` | `emit_text` | 3.3 % | 10.0 |

The inline content of the paragraphs and headings is 75.5 % of the writer, and its pass over the inline nodes,
`inline_pass`, 66.4 %: entering each inline node (`enter_inline`, 42.9 %, of which the escaping of texts,
`escape_text`, 28.9 %), leaving each node (`leave_inline`, 13.6 %: the links' destinations and titles,
`finish_link`, 9.2 %) and the pre-pass that chooses the emphasis delimiters of a block before it is written
(`prepass`, 7.5 %). The read-back checks of the emphasis (`emphasis_reads_back`) are 7.2 %, the lines written behind
their prefixes (`emit_text`) 7.4 %.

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
| gfortran | file | 461.0 | 4.85 | 84.47 | 50.45 | 20.93 | 274.04 | 23.00 | 0.00 | 99.30 % |
| gfortran | null | 460.6 | 4.84 | 84.45 | 50.10 | 20.96 | 274.03 | 23.00 | 0.00 | 99.30 % |
| nvfortran | file | 1040.0 | 10.88 | 188.68 | 45.97 | 52.90 | 636.89 | 103.91 | 0.05 | 99.93 % |
| nvfortran | null | 1040.0 | 10.88 | 188.68 | 45.97 | 52.90 | 636.89 | 103.91 | 0.05 | 99.93 % |
| ifx | file | 807.5 | 8.82 | 143.40 | 30.16 | 31.28 | 541.53 | 51.47 | 0.00 | 99.90 % |
| ifx | null | 807.4 | 8.82 | 143.40 | 30.16 | 31.28 | 541.53 | 51.47 | 0.00 | 99.90 % |

Instructions per block (a list counts once and once per item; a flush is one of the 173603 that write: gfortran
calls `output` only then, nvfortran and ifx also 55200 times with nothing to write):

| Compiler | Sink | Ir per heading | Ir per paragraph | Ir per list or item | Ir per code block | Ir per table row | Ir per flush |
|---|---|--:|--:|--:|--:|--:|--:|
| gfortran | file | 9997 | 29045 | 8006 | 43179 | 26006 | 1257 |
| gfortran | null | 9987 | 29037 | 7951 | 43239 | 26005 | 1257 |
| nvfortran | file | 22446 | 64874 | 7295 | 109129 | 60440 | 5680 |
| nvfortran | null | 22446 | 64874 | 7295 | 109129 | 60440 | 5680 |
| ifx | file | 18182 | 49308 | 4786 | 64530 | 51391 | 2814 |
| ifx | null | 18182 | 49308 | 4786 | 64530 | 51391 | 2814 |

The table is most of the instructions (274.03 of 461.0 per byte with gfortran): 100000 rows at 26006 instructions
each with gfortran (60440 with nvfortran, 51391 with ifx), each row's 4 cells escaped and joined; a paragraph costs
29045, a heading 9997. Each
text goes through the tree writer's escaping (`escape_markdown`), whose own code is 14-21 % of the instructions, and
the allocator is 35-43 %:

| Compiler | Sink | validation | accessors | runtime | libc | allocator | copies | escaping | lines | buffer |
|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| gfortran | file | 0.3 % | 0.0 % | 16.3 % | 52.9 % | 42.8 % | 8.1 % | 20.8 % | 3.4 % | 0.2 % |
| gfortran | null | 0.3 % | 0.0 % | 16.3 % | 52.9 % | 42.7 % | 8.1 % | 20.8 % | 3.4 % | 0.2 % |
| nvfortran | file | 0.4 % | 0.0 % | 54.1 % | 25.6 % | 40.2 % | 9.7 % | 13.5 % | 2.3 % | 0.1 % |
| nvfortran | null | 0.4 % | 0.0 % | 54.1 % | 25.6 % | 40.2 % | 9.7 % | 13.5 % | 2.3 % | 0.1 % |
| ifx | file | 0.3 % | 0.0 % | 46.3 % | 17.5 % | 34.5 % | 4.2 % | 15.6 % | 2.2 % | 0.1 % |
| ifx | null | 0.3 % | 0.0 % | 46.3 % | 17.5 % | 34.5 % | 4.2 % | 15.6 % | 2.2 % | 0.1 % |

The streaming writer reads no tree, so the fourth phase left it as it was. The flushes are 5.0 % of the instructions
with gfortran (1257 per flush), 10.0 % with nvfortran, 6.4 % with ifx: `output` writes the buffer a line at a time
through the runtime's formatted `write`. A file and `/dev/null` cost the same instructions (within 0.1 %): what the
disk costs is in the kernel, which callgrind does not see. The clock does: the report is written at 34.4 MB/s into a
file and 39.6 MB/s into `/dev/null` by the gfortran build, 17.3 and 19.0 MB/s by nvfortran's, 21.3 and 23.6 MB/s by
ifx's (`scripts/bench/baselines/2026-11-30.tsv`, v0.2.0, a machine at load 2.6 to 3.9): the disk is 9-13 % of the
time.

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
| table | +100.7 % | +170.5 % | +117.4 % | +197.3 % | +114.5 % | +194.1 % |
| strikethrough | +2.9 % | +52.1 % | +2.8 % | +69.2 % | +3.0 % | +71.8 % |
| tasklist | +8.9 % | +51.7 % | +7.9 % | +68.2 % | +9.2 % | +72.0 % |
| autolink | +74.3 % | +33.4 % | +86.7 % | +56.9 % | +78.5 % | +58.0 % |
| alert | +8.3 % | +51.7 % | +10.1 % | +68.1 % | +7.6 % | +71.1 % |
| footnote | +18.9 % | +54.1 % | +15.7 % | +72.2 % | +17.8 % | +75.1 % |
| container | +34.5 % | +52.6 % | +21.7 % | +69.9 % | +28.0 % | +71.2 % |
| math | +9.1 % | +61.8 % | +7.4 % | +81.3 % | +8.8 % | +83.3 % |
| frontmatter | +2.7 % | +50.7 % | +2.4 % | +68.9 % | +2.9 % | +71.3 % |
| anchor | +14.6 % | +52.7 % | +15.4 % | +70.1 % | +13.9 % | +73.2 % |
| attrs | +39.3 % | +128.5 % | +45.2 % | +133.4 % | +42.0 % | +156.3 % |
| import | +10.4 % | +64.1 % | +18.3 % | +83.3 % | +16.0 % | +82.2 % |
| toc | +3.5 % | +3139.3 % | +6.9 % | +3378.5 % | +9.9 % | +3434.5 % |
| fence_title | +13.1 % | +83.8 % | +17.6 % | +122.0 % | +19.6 % | +132.1 % |
| underline | +15.8 % | +52.1 % | +16.2 % | +69.2 % | +14.9 % | +71.8 % |
| all 15 | +336.8 % | +4265.6 % | +364.6 % | +4709.8 % | +372.3 % | +4902.4 % |
| noop | +6.2 % | +33.3 % | +6.3 % | +56.7 % | +8.5 % | +57.9 % |

Every extension costs the rendering at least half again with gfortran (50.7 % for the cheapest, 68.1 % with
nvfortran, 71.1 % with ifx), whatever it parses: its hook is offered every event and tests the node's kind, and the
dispatch alone, the no-op's or the autolink's (which keeps the interface's default `write_html`), is 33-58 %. These
shares are larger than at the base because the core's rendering of the docs corpus is 3.5 to 4.6 times
cheaper since szaghi/BARUCH#6, while an extension reads the tree through the public accessors, with their checks. The parse is
cheaper to extend: 2-20 % for most, the container 22-35 %, attrs 39-45 %, the autolink 74-87 %, the GFM table
101-117 %. One number is not the extension's own cost:

- **toc, +3139.3 to +3434.5 % of the rendering**, is the concatenation: each `[[toc]]` of the corpus's pages lists every
  heading of the whole 6.3 MB document, as a page's would list its own (`toc_write_html`, with `slugify` and `link`
  per heading, through libgfortran's `index` and the public accessors' `node_ok`). The work is proportional to the
  HTML written, not quadratic.

The container extension cost +103 to +115 % of the rendering until szaghi/BARUCH#7: each `::: code-group` numbered its
tabs by walking the document from the root up to itself (`tabs`, 45 % of the rendering in 8 calls), so the rendering
was quadratic in the number of groups (100 groups in twice the bytes of 50: 3.94 times the overhead). The groups are
now numbered once per parse, in the extension's `post_process`, and its row above is measured after the fix (at the
time of the fix, the rendering of the docs corpus with the containers went from 252.7 to 138.7 instructions per input
byte with gfortran, `tabs` under 1 %, the same HTML bytes).

The 15 overheads added one by one against the 15 together:

| Compiler | sum of the 15 alone, parse | all 15 together, parse | difference | sum alone, render | together, render | difference |
|---|--:|--:|--:|--:|--:|--:|
| gfortran | 456.2 Ir/B | 430.4 Ir/B | -25.8 Ir/B | 1421.0 Ir/B | 1478.7 Ir/B | +57.7 Ir/B |
| nvfortran | 848.5 Ir/B | 789.9 Ir/B | -58.6 Ir/B | 2730.5 Ir/B | 2790.5 Ir/B | +60.1 Ir/B |
| ifx | 650.3 Ir/B | 626.3 Ir/B | -24.0 Ir/B | 2043.7 Ir/B | 2123.5 Ir/B | +79.8 Ir/B |

Together the parse costs 24-59 instructions per byte less than the sum: the extensions whose post-process unlinks
nodes (alert, anchor, attrs, table, underline) each add a compaction of the tree when alone, and the 15 together add
one, four fewer, about the difference with gfortran (a compaction of the docs corpus is 6.7 instructions per input
byte, [The parse](#the-parse)). The rendering costs 58-80 per byte more together: the nodes of one extension are
offered to the hooks of the others registered before it, which a run with that extension alone does not do.

The no-op extension against none, by phase (the parse's extra instructions all fall in block and inline parsing: the
column `blocks + inlines`); per line divides the block phase's extra by the lines of the source, per `block_start`
call by the calls the no-op received, per trigger the inline phase's extra by the `inline_start` calls (none on the
specification and the generated document, which hold no `|`, `$` or `~` in inline content), per rendered event the
rendering's extra by the `write_html` calls:

| Corpus | Compiler | per line | per block_start call | per trigger | per rendered event | blocks + inlines / parse delta | parse over none | render over none |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 95.1 | 185.8 | - | 196.0 | 100.4 % | +3.66 % | +24.16 % |
| spec | nvfortran | 163.0 | 318.5 | - | 570.0 | 100.1 % | +3.82 % | +33.32 % |
| spec | ifx | 133.2 | 260.2 | - | 425.0 | 99.9 % | +4.10 % | +38.32 % |
| generated | gfortran | 202.8 | 193.3 | - | 196.0 | 100.0 % | +2.73 % | +40.52 % |
| generated | nvfortran | 339.7 | 323.8 | - | 570.0 | 100.0 % | +2.63 % | +69.13 % |
| generated | ifx | 281.4 | 268.2 | - | 425.0 | 100.0 % | +2.79 % | +67.65 % |
| docs | gfortran | 185.4 | 188.3 | 312.7 | 196.0 | 100.0 % | +6.17 % | +33.35 % |
| docs | nvfortran | 315.8 | 320.8 | 548.6 | 570.0 | 100.0 % | +6.31 % | +56.74 % |
| docs | ifx | 259.0 | 263.0 | 658.0 | 425.0 | 100.0 % | +8.49 % | +57.86 % |

The dispatch costs 185.8 to 193.3 instructions per `block_start` offered with gfortran (260-268 with ifx, 318-324
with nvfortran), 312.7 to 658.0 per trigger byte (the text run is cut there and resumed after the hook declines), and
196 per rendered event with gfortran, 425 with ifx and 570 with nvfortran: a polymorphic call with its arguments, and
the hook's assignment of its empty result. With no extension the loops run zero times; one extension that claims
nothing adds 2.63 to 8.49 % to the parse and 24.16 to 69.13 % to the rendering (the core being cheaper since
szaghi/BARUCH#6, the same dispatch is a larger share).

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
| generated | gfortran | parse | 0.1246 | 25.4 | 204 B | 60 % | 9.0 % | 4.0 % | 13.0 % | 15.00 | 100.0 % |
| generated | gfortran | render | 0.002405 | 3.16 | 1313 B | 89 % | 0.7 % | 4.0 % | 4.7 % | 15.00 | 100.0 % |
| generated | gfortran | write | 0.7142 | 21.4 | 30 B | 45 % | 31.4 % | 3.5 % | 34.9 % | 14.47 | 97.3 % |
| generated | nvfortran | load | 2.897e-06 | 3.19 | 1100091 B | 3 % | 0.0 % | 3.5 % | 3.5 % | 3.19 | 100.0 % |
| generated | nvfortran | parse | 0.1293 | 29.1 | 225 B | 20 % | 14.5 % | 1.3 % | 15.8 % | 15.02 | 99.6 % |
| generated | nvfortran | render | 0.001703 | 3.2 | 1879 B | 7 % | 0.7 % | 0.0 % | 0.7 % | 15.02 | 100.0 % |
| generated | nvfortran | write | 0.6606 | 39 | 59 B | 12 % | 35.3 % | 0.5 % | 35.8 % | 15.02 | 92.2 % |
| generated | ifx | load | 2.897e-06 | 3.18 | 1099281 B | 3 % | 0.0 % | 2.0 % | 2.0 % | 3.19 | 100.0 % |
| generated | ifx | parse | 0.09036 | 28.2 | 312 B | 1 % | 10.8 % | 2.4 % | 13.2 % | 15.00 | 99.7 % |
| generated | ifx | render | 0.001236 | 3.2 | 2592 B | 9 % | 0.7 % | 2.3 % | 3.0 % | 15.00 | 100.0 % |
| generated | ifx | write | 0.5636 | 41.1 | 73 B | 21 % | 35.2 % | 2.0 % | 37.2 % | 15.00 | 92.6 % |
| report | gfortran | stream | 1.354 | 46.1 | 34 B | 45 % | 42.8 % | 8.1 % | 50.9 % | 1.60 | 99.6 % |
| report | nvfortran | stream | 1.152 | 60.1 | 52 B | 10 % | 40.2 % | 9.7 % | 49.9 % | 3.26 | 97.3 % |
| report | ifx | stream | 0.9273 | 58.1 | 63 B | 20 % | 34.5 % | 4.2 % | 38.7 % | 2.16 | 97.5 % |

::: details The specification and the docs corpus

| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | allocator + copies | peak heap, B/B | sites named |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| spec | gfortran | load | 0.0001414 | 3.41 | 24118 B | 3 % | 0.1 % | 14.2 % | 14.3 % | 3.52 | 100.0 % |
| spec | gfortran | parse | 0.1027 | 22 | 214 B | 71 % | 10.6 % | 6.8 % | 17.4 % | 14.70 | 100.0 % |
| spec | gfortran | render | 0.01205 | 3.2 | 265 B | 71 % | 4.7 % | 10.1 % | 14.8 % | 13.78 | 100.0 % |
| spec | gfortran | write | 0.5431 | 19.7 | 36 B | 54 % | 35.2 % | 4.8 % | 40.0 % | 14.01 | 99.2 % |
| spec | nvfortran | load | 0.0001414 | 3.42 | 24150 B | 3 % | 0.1 % | 3.4 % | 3.6 % | 3.55 | 100.0 % |
| spec | nvfortran | parse | 0.1026 | 25 | 244 B | 34 % | 17.2 % | 0.9 % | 18.1 % | 14.74 | 99.9 % |
| spec | nvfortran | render | 0.01134 | 3.48 | 307 B | 0 % | 5.8 % | 0.0 % | 5.8 % | 14.74 | 100.0 % |
| spec | nvfortran | write | 0.4769 | 31.3 | 66 B | 4 % | 34.2 % | 1.2 % | 35.4 % | 14.74 | 96.0 % |
| spec | ifx | load | 0.0001414 | 3.42 | 24158 B | 3 % | 0.1 % | 15.3 % | 15.4 % | 3.44 | 100.0 % |
| spec | ifx | parse | 0.06396 | 24 | 376 B | 16 % | 11.8 % | 4.8 % | 16.5 % | 14.63 | 100.0 % |
| spec | ifx | render | 0.01088 | 3.63 | 334 B | 0 % | 7.1 % | 7.5 % | 14.6 % | 14.63 | 100.0 % |
| spec | ifx | write | 0.3719 | 31.6 | 85 B | 21 % | 35.5 % | 3.1 % | 38.6 % | 14.63 | 95.9 % |

| Corpus | Compiler | Stage | blocks/B | bytes/B | mean block | short-lived | allocator | copies | allocator + copies | peak heap, B/B | sites named |
|---|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| docs | gfortran | load | 4.897e-06 | 4.14 | 845996 B | 3 % | 0.0 % | 14.5 % | 14.5 % | 3.15 | 100.0 % |
| docs | gfortran | parse | 0.08943 | 25.2 | 282 B | 67 % | 9.5 % | 5.0 % | 14.4 % | 14.75 | 100.0 % |
| docs | gfortran | render | 0.008297 | 3.21 | 387 B | 97 % | 3.0 % | 4.6 % | 7.6 % | 14.75 | 100.0 % |
| docs | gfortran | write | 0.5091 | 22.2 | 44 B | 41 % | 28.9 % | 3.2 % | 32.1 % | 14.16 | 99.4 % |
| docs | nvfortran | load | 4.897e-06 | 4.15 | 846539 B | 3 % | 0.0 % | 0.0 % | 0.0 % | 3.15 | 100.0 % |
| docs | nvfortran | parse | 0.08982 | 27.9 | 310 B | 20 % | 14.6 % | 1.3 % | 15.8 % | 14.78 | 100.0 % |
| docs | nvfortran | render | 0.00508 | 3.31 | 652 B | 0 % | 2.3 % | 0.0 % | 2.3 % | 14.78 | 100.0 % |
| docs | nvfortran | write | 0.477 | 34.7 | 73 B | 7 % | 34.0 % | 0.7 % | 34.7 % | 14.78 | 95.6 % |
| docs | ifx | load | 4.897e-06 | 4.14 | 846036 B | 3 % | 0.0 % | 0.2 % | 0.2 % | 3.14 | 100.0 % |
| docs | ifx | parse | 0.06782 | 27.1 | 399 B | 1 % | 12.0 % | 3.1 % | 15.0 % | 14.75 | 100.0 % |
| docs | ifx | render | 0.002936 | 3.3 | 1125 B | 0 % | 2.0 % | 3.2 % | 5.2 % | 14.75 | 100.0 % |
| docs | ifx | write | 0.4141 | 36.2 | 87 B | 24 % | 33.2 % | 2.1 % | 35.3 % | 14.75 | 95.1 % |

:::

The load allocates almost nothing (29 blocks for the generated document: the sanitised copy of the input and the
line index, 3.2 bytes per input byte). On the generated document the parse allocates 0.12-0.13 blocks per input byte
with gfortran and nvfortran and 0.09 with ifx (0.06-0.10 on the other corpora), 25-29 bytes per input byte; the
rendering 0.0012-0.0024 blocks (0.003-0.012 on the other corpora: nothing per node, a few per document), the tree
writer 0.56-0.71 (0.37-0.54 on the other corpora), and the streaming writer 0.9-1.4 per byte written. The allocator
and the copies together are 13-18 % of the parse, 1-15 % of the rendering, 32-40 % of the tree writer and 39-51 % of
the streaming writer. The writers' blocks are small (30 bytes on average in the gfortran tree writer) and short-lived.

The status reset that made 77 % of the parse's blocks at the base (`status_ok`'s `errmsg = ''`, 0.446 blocks per
input byte) left with step 2.2, the strings the renderer and the writer copied before writing them with 4.1. What
the parse still allocates is its own text: a one-byte block per line of a paragraph (`lines_text`), the paragraph's
text joined for the inline parser (`paragraph_text`, `parse_block`), the escapes and references unescaped
(`unescape`, `unescape_string`), the strings a reference definition copies out of the pool (`get_string`). The tree
writer allocates per node and per block: `offer` starts its result `''` once per node (0.10 blocks per input byte),
the inline state's arrays are made for each pass (`match_brackets`, `inline_pass`), each line written is a new string
(`emit_line`), and a character looked at is a one-byte block (`last_char`). The 10 sites of the parse and of the tree
writer allocating the most blocks, generated document:

The parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1134)` | 221425 | 0.0221 | 221425 | 0.0221 | 1 |
| 2 | `__baruch_document_MOD_get_string (baruch_document.F90:1580)` | 97530 | 0.00974 | 8933720 | 0.892 | 91.6 |
| 3 | `__baruch_blocks_MOD_paragraph_text (baruch_blocks.F90:1100)` | 80100 | 0.008 | 16391988 | 1.64 | 204.6 |
| 4 | `__baruch_inlines_MOD_process_emphasis (baruch_inlines.F90:1037)` | 77391 | 0.00773 | 77391 | 0.00773 | 1 |
| 5 | `__baruch_inlines_scan_MOD_unescape (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 1175148 | 0.117 | 16.3 |
| 6 | `__baruch_inlines_scan_MOD_unescape_string (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 1027453 | 0.103 | 15.5 |
| 7 | `__baruch_document_MOD_literal_trusted (baruch_document.F90:2115)` | 62517 | 0.00625 | 8465272 | 0.846 | 135.4 |
| 8 | `__baruch_blocks_MOD_lines_text (baruch_blocks.F90:1130)` | 47236 | 0.00472 | 10145471 | 1.01 | 214.8 |
| 9 | `__baruch_inlines_MOD_parse_block (baruch_inlines.F90:355)` | 41784 | 0.00417 | 8196307 | 0.819 | 196.2 |
| 10 | `__baruch_inlines_MOD_handle_close_bracket (baruch_inlines.F90:1362)` | 41554 | 0.00415 | 119930 | 0.012 | 2.886 |

The tree writer:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `__baruch_writer_MOD_offer (baruch_writer.F90:3736)` | 1025720 | 0.102 | 1025720 | 0.102 | 1 |
| 2 | `__baruch_writer_MOD_match_brackets (baruch_writer.F90:3342)` | 573484 | 0.0573 | 51846512 | 5.18 | 90.41 |
| 3 | `__baruch_writer_MOD_last_char (baruch_writer.F90:4036)` | 469847 | 0.0469 | 469847 | 0.0469 | 1 |
| 4 | `__baruch_writer_MOD_emit_line (baruch_writer.F90:3673)` | 419812 | 0.0419 | 19683340 | 1.97 | 46.89 |
| 5 | `__baruch_writer_MOD_title_text.part.0 (baruch_writer.F90:3561)` | 319018 | 0.0319 | 1153330 | 0.115 | 3.615 |
| 6 | `__baruch_writer_MOD_emphasis_reads_back (baruch_writer.F90:1619)` | 256878 | 0.0257 | 256878 | 0.0257 | 1 |
| 7 | `__baruch_writer_MOD_inline_pass (baruch_writer.F90:1520)` | 251562 | 0.0251 | 26833280 | 2.68 | 106.7 |
| 8 | `__baruch_writer_MOD_emphasis_reads_back (baruch_writer.F90:1618)` | 241961 | 0.0242 | 241961 | 0.0242 | 1 |
| 9 | `__baruch_writer_MOD_emphasis_reads_back (baruch_writer.F90:1594)` | 180744 | 0.0181 | 3505656 | 0.35 | 19.4 |
| 10 | `__baruch_document_MOD_get_string (baruch_document.F90:1580)` | 171885 | 0.0172 | 2994410 | 0.299 | 17.42 |

::: details nvfortran and ifx

nvfortran, parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `baruch_blocks_lines_text_ (baruch_blocks.F90:1134)` | 221425 | 0.0221 | 7085600 | 0.708 | 32 |
| 2 | `baruch_document_get_string_ (baruch_document.F90:1580)` | 97530 | 0.00974 | 11575856 | 1.16 | 118.7 |
| 3 | `baruch_blocks_paragraph_text_ (baruch_blocks.F90:1106)` | 80100 | 0.008 | 18870016 | 1.89 | 235.6 |
| 4 | `baruch_inlines_process_emphasis_ (baruch_inlines.F90:1026)` | 77391 | 0.00773 | 2476512 | 0.247 | 32 |
| 5 | `baruch_inlines_scan_unescape_ (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 2876016 | 0.287 | 39.88 |
| 6 | `baruch_inlines_scan_unescape_string_ (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 2597232 | 0.26 | 39.17 |
| 7 | `baruch_document_literal_trusted_ (baruch_document.F90:2115)` | 62517 | 0.00625 | 10268704 | 1.03 | 164.3 |
| 8 | `baruch_blocks_lines_text_ (baruch_blocks.F90:1130)` | 47236 | 0.00472 | 11631952 | 1.16 | 246.3 |
| 9 | `baruch_inlines_parse_block_ (baruch_inlines.F90:355)` | 41784 | 0.00417 | 9496240 | 0.949 | 227.3 |
| 10 | `baruch_blocks_paragraph_text_ (baruch_blocks.F90:1100)` | 40050 | 0.004 | 9476928 | 0.947 | 236.6 |

nvfortran, write:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `baruch_writer_offer_ (baruch_writer.F90:3736)` | 1025720 | 0.102 | 32823040 | 3.28 | 32 |
| 2 | `baruch_writer_inline_content_ (baruch_writer.F90:1329)` | 830203 | 0.0829 | 32076096 | 3.2 | 38.64 |
| 3 | `baruch_writer_escape_text_ (baruch_writer.F90:2613)` | 573484 | 0.0573 | 68891040 | 6.88 | 120.1 |
| 4 | `baruch_writer_title_text_ (baruch_writer.F90:3561)` | 319018 | 0.0319 | 10208576 | 1.02 | 32 |
| 5 | `baruch_writer_last_char_ (baruch_writer.F90:4036)` | 293180 | 0.0293 | 9381760 | 0.937 | 32 |
| 6 | `baruch_writer_inline_pass_ (baruch_writer.F90:1520)` | 251562 | 0.0251 | 34883264 | 3.48 | 138.7 |
| 7 | `baruch_writer_emit_line_ (baruch_writer.F90:3673)` | 209906 | 0.021 | 12358096 | 1.24 | 58.87 |
| 8 | `baruch_writer_last_char_ (baruch_writer.F90:4044)` | 176667 | 0.0176 | 5653344 | 0.565 | 32 |
| 9 | `baruch_document_get_string_ (baruch_document.F90:1580)` | 171969 | 0.0172 | 7157040 | 0.715 | 41.62 |
| 10 | `baruch_writer_utf8_at_ (baruch_writer.F90:3902)` | 138387 | 0.0138 | 4428384 | 0.442 | 32 |

ifx, parse:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `baruch_document_MP_get_string_ (baruch_document.F90:1580)` | 97530 | 0.00974 | 12834920 | 1.28 | 131.6 |
| 2 | `baruch_inlines_scan_MP_unescape_ (baruch_inlines_scan.F90:370)` | 72108 | 0.0072 | 4059468 | 0.406 | 56.3 |
| 3 | `baruch_inlines_scan_MP_unescape_string_ (baruch_inlines_scan.F90:210)` | 66300 | 0.00662 | 3679453 | 0.368 | 55.5 |
| 4 | `baruch_document_MP_literal_trusted_ (baruch_document.F90:2115)` | 62517 | 0.00625 | 10965952 | 1.1 | 175.4 |
| 5 | `baruch_blocks_MP_lines_text_ (baruch_blocks.F90:1130)` | 47236 | 0.00472 | 12034911 | 1.2 | 254.8 |
| 6 | `baruch_inlines_MP_parse_block_ (baruch_inlines.F90:355)` | 41784 | 0.00417 | 9867667 | 0.986 | 236.2 |
| 7 | `baruch_blocks_MP_paragraph_text_ (baruch_blocks.F90:1100)` | 40050 | 0.004 | 9818019 | 0.981 | 245.1 |
| 8 | `baruch_blocks_MP_paragraph_text_ (baruch_blocks.F90:1106)` | 40050 | 0.004 | 9777969 | 0.977 | 244.1 |
| 9 | `baruch_inlines_MP_handle_close_bracket_ (baruch_inlines.F90:1361)` | 23793 | 0.00238 | 1484283 | 0.148 | 62.38 |
| 10 | `baruch_inlines_MP_handle_close_bracket_ (baruch_inlines.F90:1362)` | 23793 | 0.00238 | 975513 | 0.0975 | 41 |

ifx, write:

| # | Site | Blocks | Blocks/B | Bytes | Bytes/B | Mean size |
|--:|---|--:|--:|--:|--:|--:|
| 1 | `baruch_writer_MP_offer_ (baruch_writer.F90:3736)` | 1025720 | 0.102 | 42054520 | 4.2 | 41 |
| 2 | `baruch_writer_MP_match_brackets_ (baruch_writer.F90:3342)` | 573484 | 0.0573 | 74785872 | 7.47 | 130.4 |
| 3 | `baruch_writer_MP_last_char_ (baruch_writer.F90:4036)` | 293180 | 0.0293 | 12020380 | 1.2 | 41 |
| 4 | `baruch_writer_MP_inline_pass_ (baruch_writer.F90:1520)` | 251562 | 0.0251 | 36895760 | 3.69 | 146.7 |
| 5 | `baruch_writer_MP_emphasis_reads_back_ (baruch_writer.F90:1594)` | 180744 | 0.0181 | 10735416 | 1.07 | 59.4 |
| 6 | `baruch_writer_MP_last_char_ (baruch_writer.F90:4044)` | 176667 | 0.0176 | 7243347 | 0.724 | 41 |
| 7 | `baruch_document_MP_get_string_ (baruch_document.F90:1580)` | 171885 | 0.0172 | 9869810 | 0.986 | 57.42 |
| 8 | `baruch_writer_MP_title_text_ (baruch_writer.F90:3561)` | 159509 | 0.0159 | 6957025 | 0.695 | 43.62 |
| 9 | `baruch_writer_MP_utf8_at_ (baruch_writer.F90:3902)` | 138387 | 0.0138 | 5673867 | 0.567 | 41 |
| 10 | `baruch_writer_MP_emit_line_ (baruch_writer.F90:3641)` | 135272 | 0.0135 | 5919466 | 0.591 | 43.76 |

:::

Who pays for the allocator and the copies: the compiled functions calling the allocation and copy entry points most
often, with the instructions of the runtime and libc functions they call (charged) and their whole cost (own: their
instructions and the charged ones), generated document, gfortran:

The parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_blocks_MOD_lines_text` | 0.0268 | 0.0221 | 1.77 % | 3.21 % |
| 2 | `__baruch_inlines_MOD_handle_close_bracket` | 0.0124 | 0.00765 | 1.28 % | 1.84 % |
| 3 | `__baruch_blocks_MOD_paragraph_text` | 0.012 | 0.012 | 0.90 % | 1.15 % |
| 4 | `__baruch_inlines_MOD_process_emphasis` | 0.00773 | 0 | 0.53 % | 1.33 % |
| 5 | `__baruch_inlines_scan_MOD_unescape` | 0.0072 | 0.0072 | 1.34 % | 1.53 % |
| 6 | `__baruch_document_MOD_literal_trusted` | 0.00625 | 0.00625 | 0.53 % | 0.73 % |
| 7 | `__baruch_inlines_MOD_parse_block` | 0.00417 | 0.00419 | 1.15 % | 2.42 % |
| 8 | `__baruch_references_MOD_normalize_label` | 0.00233 | 0.00233 | 0.49 % | 0.83 % |
| 9 | `__baruch_blocks_state_MOD_set_flag` | 1.3e-06 | 0 | 0.11 % | 2.27 % |
| 10 | `__baruch_document_MOD_compact` | 8.99e-07 | 0.0435 | 0.64 % | 2.48 % |

The tree writer:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `__baruch_writer_MOD_offer` | 0.102 | 0 | 1.40 % | 3.06 % |
| 2 | `__baruch_writer_MOD_emphasis_reads_back` | 0.0958 | 0.0377 | 4.80 % | 6.45 % |
| 3 | `__baruch_writer_MOD_emit_line` | 0.0672 | 0.0168 | 3.74 % | 4.61 % |
| 4 | `__baruch_writer_MOD_title_text.part.0` | 0.0625 | 0.0407 | 3.43 % | 3.87 % |
| 5 | `__baruch_writer_MOD_match_brackets` | 0.0573 | 0 | 1.79 % | 3.85 % |
| 6 | `__baruch_writer_MOD_last_char` | 0.0469 | 0.0176 | 1.30 % | 1.80 % |
| 7 | `__baruch_writer_MOD_enter_block` | 0.0377 | 0.00675 | 2.31 % | 3.09 % |
| 8 | `__baruch_writer_MOD_inline_pass` | 0.0293 | 0 | 0.55 % | 2.36 % |
| 9 | `__baruch_writer_MOD_what_follows` | 0.0286 | 0 | 0.39 % | 0.91 % |
| 10 | `__baruch_writer_MOD_finish_link` | 0.0236 | 0.0112 | 1.56 % | 1.86 % |

::: details nvfortran and ifx

nvfortran, parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `baruch_blocks_lines_text_` | 0.0268 | 0.0442 | 5.33 % | 6.33 % |
| 2 | `baruch_inlines_handle_close_bracket_` | 0.0124 | 0.00765 | 2.56 % | 3.00 % |
| 3 | `baruch_blocks_paragraph_text_` | 0.012 | 0.012 | 2.77 % | 3.01 % |
| 4 | `baruch_document_get_string_` | 0.00974 | 0.00974 | 1.66 % | 1.96 % |
| 5 | `baruch_inlines_process_emphasis_` | 0.00773 | 0 | 0.46 % | 0.93 % |
| 6 | `baruch_inlines_scan_unescape_` | 0.0072 | 0.0072 | 2.09 % | 2.28 % |
| 7 | `baruch_inlines_scan_unescape_string_` | 0.00662 | 0.00662 | 1.43 % | 1.59 % |
| 8 | `baruch_document_literal_trusted_` | 0.00625 | 0.00625 | 1.41 % | 1.60 % |
| 9 | `baruch_blocks_definitions_parse_definition_` | 0.00546 | 0.00233 | 0.97 % | 1.68 % |
| 10 | `stringifor_string_t_string_assign_character_` | 0.00466 | 0.00466 | 0.79 % | 0.88 % |

nvfortran, write:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `baruch_writer_offer_` | 0.102 | 0 | 3.69 % | 5.18 % |
| 2 | `baruch_writer_inline_content_` | 0.0913 | 0.0333 | 7.10 % | 8.47 % |
| 3 | `baruch_writer_escape_text_` | 0.0697 | 0.0125 | 7.56 % | 13.44 % |
| 4 | `baruch_writer_last_char_` | 0.0469 | 0.0176 | 2.45 % | 2.91 % |
| 5 | `baruch_writer_title_text_` | 0.0442 | 0.0407 | 4.00 % | 4.35 % |
| 6 | `baruch_writer_inline_pass_` | 0.0293 | 0.00419 | 1.70 % | 2.52 % |
| 7 | `baruch_writer_what_follows_` | 0.0286 | 0.01 | 1.31 % | 1.70 % |
| 8 | `baruch_writer_emit_line_` | 0.0231 | 0.0464 | 4.34 % | 4.89 % |
| 9 | `baruch_writer_enter_block_` | 0.0226 | 0.00991 | 2.29 % | 2.69 % |
| 10 | `baruch_document_get_string_` | 0.0201 | 0.0172 | 1.41 % | 1.68 % |

ifx, parse:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `baruch_inlines_MP_handle_close_bracket_` | 0.0124 | 0.0118 | 2.24 % | 2.81 % |
| 2 | `baruch_document_MP_get_string_` | 0.00974 | 0.00974 | 0.79 % | 1.06 % |
| 3 | `baruch_blocks_MP_paragraph_text_` | 0.008 | 0.016 | 1.36 % | 1.66 % |
| 4 | `baruch_inlines_scan_MP_unescape_` | 0.0072 | 0.0072 | 1.54 % | 1.73 % |
| 5 | `baruch_inlines_scan_MP_unescape_string_` | 0.00662 | 0.00662 | 0.94 % | 1.13 % |
| 6 | `baruch_document_MP_literal_trusted_` | 0.00625 | 0.00625 | 0.93 % | 1.28 % |
| 7 | `baruch_blocks_definitions_MP_parse_definition_` | 0.00546 | 0.00466 | 0.84 % | 1.26 % |
| 8 | `baruch_blocks_MP_lines_text_` | 0.00472 | 0.0442 | 1.01 % | 2.23 % |
| 9 | `stringifor_utf8_MP_utf8_casefold_` | 0.00466 | 0.00233 | 0.52 % | 0.76 % |
| 10 | `baruch_inlines_MP_parse_block_` | 0.00417 | 0.00419 | 0.91 % | 1.52 % |

ifx, write:

| # | Function | alloc calls/B | copy calls/B | charged (runtime and libc) | own, % of the stage |
|--:|---|--:|--:|--:|--:|
| 1 | `baruch_writer_MP_offer_` | 0.102 | 0 | 3.35 % | 4.60 % |
| 2 | `baruch_writer_MP_emphasis_reads_back_` | 0.0829 | 0.0377 | 6.91 % | 8.93 % |
| 3 | `baruch_writer_MP_match_brackets_` | 0.0573 | 0 | 4.08 % | 5.76 % |
| 4 | `baruch_writer_MP_last_char_` | 0.0469 | 0.0176 | 2.36 % | 2.91 % |
| 5 | `baruch_writer_MP_inline_pass_` | 0.0293 | 0.00419 | 1.68 % | 2.57 % |
| 6 | `baruch_writer_MP_what_follows_` | 0.0286 | 0 | 0.94 % | 1.34 % |
| 7 | `baruch_writer_MP_title_text_` | 0.0254 | 0.0218 | 2.40 % | 2.80 % |
| 8 | `baruch_writer_MP_emit_line_` | 0.0231 | 0.0233 | 2.60 % | 3.34 % |
| 9 | `baruch_document_MP_get_string_` | 0.0201 | 0.0172 | 0.79 % | 1.05 % |
| 10 | `baruch_writer_MP_utf8_at_` | 0.0138 | 0.0138 | 0.52 % | 0.72 % |

:::

The heap at the peak of a parse is 14.6-15.0 bytes per input byte on every compiler (143.2 MiB for the 10 MB
document): the tree's arrays and its string pool (the document's storage, in `baruch_document.F90`, reserved at the
start of the parse for one node per 10 source bytes and 2 pool bytes per source byte, with the compaction's new pool
while it runs), and three copies of the input, each one byte per byte: the driver's buffer, the document's
sanitised source, and the inline parser's own copy. The block parser makes a fourth copy, freed before the peak. The
storage per node is 178-355 bytes: the reservation holds spare capacity (the generated document makes 0.066 nodes per
byte of the 0.1 reserved), and the spec's small tree the most of it:

| Corpus | Compiler | peak heap of the parse | per input byte | nodes | document storage at the peak | per node | input copies at the peak |
|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | 2.9 MiB | 14.70 | 6465 | 2.2 MiB | 355 B | 3.00 B/B |
| spec | nvfortran | 2.9 MiB | 14.74 | 6465 | 2.2 MiB | 355 B | 3.14 B/B |
| spec | ifx | 2.9 MiB | 14.63 | 6465 | 2.2 MiB | 355 B | 3.02 B/B |
| generated | gfortran | 143.2 MiB | 15.00 | 662040 | 112.4 MiB | 178 B | 3.00 B/B |
| generated | nvfortran | 143.4 MiB | 15.02 | 662040 | 112.6 MiB | 178 B | 3.00 B/B |
| generated | ifx | 143.2 MiB | 15.00 | 662040 | 112.4 MiB | 178 B | 3.00 B/B |
| docs | gfortran | 89.1 MiB | 14.75 | 313202 | 70.1 MiB | 235 B | 3.00 B/B |
| docs | nvfortran | 89.3 MiB | 14.78 | 313202 | 70.2 MiB | 235 B | 3.00 B/B |
| docs | ifx | 89.1 MiB | 14.75 | 313202 | 70.1 MiB | 235 B | 3.00 B/B |

The peaks of the other stages differ little: the rendering's output buffer starts at twice the source and the
result is a copy of it, the writer's output and its buffers are of the size of the input (13.8-15.0 bytes per input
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

The timings were measured at the base, before the optimisation plan (the three `--sizes` runs `2026-11-29`,
`-2` and `-3`; the analysis reads all of the `--sizes` baselines, so a new run would mix the two libraries): they
describe how the base scaled, and the cache simulation below, measured again, how the library scales now. The ratios
are 9.8-12.6. The rendering and the writing stay within 8-12 at every step (ifx's writer 12.1 from 1 to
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
| generated-1MB | gfortran | load | 33.8 | 1.56 | 0.1688 | 0.69 | 0.22 | 0.0812 |
| generated-1MB | gfortran | parse | 189.7 | 0.57 | 0.0431 | 5.13 | 0.56 | 0.1235 |
| generated-1MB | gfortran | render | 42.2 | 0.49 | 0.0294 | 6.49 | 0.10 | 0.0186 |
| generated-1MB | gfortran | write | 308.8 | 0.18 | 0.0050 | 5.51 | 0.21 | 0.0215 |
| generated-1MB | nvfortran | load | 46.5 | 1.52 | 0.1330 | 0.41 | 0.22 | 0.0814 |
| generated-1MB | nvfortran | parse | 307.4 | 0.40 | 0.0306 | 3.79 | 0.57 | 0.1369 |
| generated-1MB | nvfortran | render | 72.0 | 0.31 | 0.0178 | 4.45 | 0.11 | 0.0188 |
| generated-1MB | nvfortran | write | 662.4 | 0.10 | 0.0019 | 3.56 | 0.28 | 0.0176 |
| generated-1MB | ifx | load | 31.9 | 1.68 | 0.1796 | 0.36 | 0.22 | 0.0811 |
| generated-1MB | ifx | parse | 249.0 | 0.45 | 0.0330 | 3.62 | 0.57 | 0.1243 |
| generated-1MB | ifx | render | 54.8 | 0.31 | 0.0213 | 6.52 | 0.11 | 0.0190 |
| generated-1MB | ifx | write | 477.8 | 0.15 | 0.0026 | 3.73 | 0.29 | 0.0174 |
| generated | gfortran | load | 29.4 | 4.84 | 0.1926 | 1.13 | 0.22 | 0.0654 |
| generated | gfortran | parse | 186.8 | 0.72 | 0.1420 | 6.10 | 0.63 | 0.3907 |
| generated | gfortran | render | 42.1 | 0.49 | 0.1226 | 6.50 | 0.10 | 0.0774 |
| generated | gfortran | write | 307.7 | 0.20 | 0.0333 | 5.61 | 0.23 | 0.1425 |
| generated | nvfortran | load | 46.5 | 1.51 | 0.1070 | 0.40 | 0.22 | 0.0654 |
| generated | nvfortran | parse | 309.9 | 0.44 | 0.0866 | 3.80 | 0.63 | 0.3911 |
| generated | nvfortran | render | 71.8 | 0.31 | 0.0730 | 4.46 | 0.11 | 0.0770 |
| generated | nvfortran | write | 662.9 | 0.10 | 0.0156 | 3.55 | 0.27 | 0.1464 |
| generated | ifx | load | 27.5 | 6.32 | 0.2111 | 0.57 | 0.22 | 0.0654 |
| generated | ifx | parse | 246.4 | 0.54 | 0.1068 | 4.20 | 0.64 | 0.3901 |
| generated | ifx | render | 54.7 | 0.31 | 0.0867 | 6.53 | 0.11 | 0.0770 |
| generated | ifx | write | 476.9 | 0.17 | 0.0221 | 3.78 | 0.32 | 0.1465 |

::: details The specification, the docs corpus and the streaming writer

| Corpus | Compiler | Stage | Ir/B | D1 miss % | LL miss % | mispredict % | D1 misses/B | LL misses/B |
|---|---|---|--:|--:|--:|--:|--:|--:|
| spec | gfortran | load | 35.2 | 1.57 | 0.1712 | 1.37 | 0.23 | 0.0850 |
| spec | gfortran | parse | 130.4 | 0.54 | 0.0465 | 4.50 | 0.39 | 0.0943 |
| spec | gfortran | render | 33.1 | 0.50 | 0.0321 | 5.05 | 0.08 | 0.0159 |
| spec | gfortran | write | 211.0 | 0.19 | 0.0076 | 4.73 | 0.15 | 0.0221 |
| spec | nvfortran | load | 47.6 | 1.54 | 0.1376 | 0.88 | 0.23 | 0.0861 |
| spec | nvfortran | parse | 208.6 | 0.41 | 0.0334 | 3.32 | 0.40 | 0.1020 |
| spec | nvfortran | render | 69.8 | 0.27 | 0.0194 | 4.13 | 0.08 | 0.0195 |
| spec | nvfortran | write | 468.7 | 0.09 | 0.0037 | 3.44 | 0.16 | 0.0241 |
| spec | ifx | load | 32.7 | 1.70 | 0.1834 | 0.78 | 0.23 | 0.0844 |
| spec | ifx | parse | 160.8 | 0.44 | 0.0436 | 3.11 | 0.40 | 0.1094 |
| spec | ifx | render | 45.2 | 0.32 | 0.0289 | 3.88 | 0.08 | 0.0207 |
| spec | ifx | write | 310.1 | 0.14 | 0.0057 | 3.22 | 0.17 | 0.0247 |
| docs | gfortran | load | 113.3 | 0.95 | 0.0474 | 0.24 | 0.22 | 0.0648 |
| docs | gfortran | parse | 127.8 | 0.93 | 0.1230 | 5.32 | 0.55 | 0.2297 |
| docs | gfortran | render | 34.7 | 0.58 | 0.0905 | 5.22 | 0.10 | 0.0464 |
| docs | gfortran | write | 240.7 | 0.25 | 0.0219 | 4.99 | 0.23 | 0.0726 |
| docs | nvfortran | load | 329.1 | 0.16 | 0.0171 | 0.12 | 0.22 | 0.0804 |
| docs | nvfortran | parse | 216.6 | 0.58 | 0.0723 | 3.36 | 0.55 | 0.2257 |
| docs | nvfortran | render | 59.2 | 0.36 | 0.0541 | 3.84 | 0.10 | 0.0467 |
| docs | nvfortran | write | 496.9 | 0.13 | 0.0104 | 3.42 | 0.27 | 0.0730 |
| docs | ifx | load | 195.7 | 0.38 | 0.0255 | 0.16 | 0.22 | 0.0647 |
| docs | ifx | parse | 168.2 | 0.71 | 0.0929 | 3.39 | 0.56 | 0.2304 |
| docs | ifx | render | 43.3 | 0.38 | 0.0644 | 5.41 | 0.10 | 0.0447 |
| docs | ifx | write | 373.4 | 0.21 | 0.0140 | 3.25 | 0.29 | 0.0720 |
| report | gfortran | stream | 461.0 | 0.03 | 0.0000 | 4.97 | 0.06 | 0.0002 |
| report | nvfortran | stream | 1040.0 | 0.06 | 0.0008 | 2.94 | 0.32 | 0.0124 |
| report | ifx | stream | 807.5 | 0.06 | 0.0000 | 4.13 | 0.18 | 0.0003 |

:::

The caches hold almost everything: under 1 % of the data references miss the first level in the parse, the
rendering and the writers (0.03-0.93 %; the load, which streams over the input, 0.2-6.3 %), and under 0.22 % of all
references miss the last level. What changes with the size is the last level in the parse: 0.12-0.14 misses per input
byte at 1 MB and 0.39 at 10 MB on every compiler, three times more, as the parse's heap (15 bytes per input byte,
[Memory](#memory): 15 MiB at 1 MB, 143 MiB at 10 MB) outgrows the 36 MiB last level; the rendering's (0.019 to 0.077)
and the writer's (0.017-0.022 to 0.14) grow four to eight times, from smaller counts. The instructions per byte stay
put (the parse 189.7 and 186.8 with gfortran at the two sizes): the parse slows with the size because of where its
data are, not because it does more. Branches are predicted well: 3-6 % mispredicted in the parse and the writers,
3.8-6.5 % in the rendering (its `select case` on each node's kind), under 1.4 % in the load.

## Compilers

Why the same source runs 1.7 to 2.2 times the instructions with nvfortran and 1.3 to 1.6 times with ifx than with
gfortran (the parse, the rendering and the writer of the generated document). The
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
| spec | load | 35.2 | 47.6 | 32.7 | +12.4 | 2 | 124.7 % | -2.6 | 0 | 100.0 % |
| spec | parse | 130.4 | 208.6 | 160.8 | +78.2 | 9 | 84.5 % | +30.3 | 7 | 80.0 % |
| spec | render | 33.1 | 69.8 | 45.2 | +36.7 | 2 | 85.6 % | +12.1 | 4 | 91.5 % |
| spec | write | 211.0 | 468.7 | 310.1 | +257.7 | 14 | 81.8 % | +99.2 | 17 | 81.3 % |
| generated | load | 29.4 | 46.5 | 27.5 | +17.1 | 2 | 92.8 % | -1.9 | 0 | 100.0 % |
| generated | parse | 186.8 | 309.9 | 246.4 | +123.1 | 12 | 80.5 % | +59.6 | 10 | 81.0 % |
| generated | render | 42.1 | 71.8 | 54.7 | +29.7 | 2 | 83.2 % | +12.6 | 3 | 89.1 % |
| generated | write | 307.7 | 662.9 | 476.9 | +355.2 | 17 | 80.1 % | +169.3 | 18 | 80.4 % |
| docs | load | 113.3 | 329.1 | 195.7 | +215.8 | 2 | 91.6 % | +82.3 | 2 | 97.1 % |
| docs | parse | 127.8 | 216.6 | 168.2 | +88.8 | 9 | 82.1 % | +40.4 | 7 | 80.4 % |
| docs | render | 34.7 | 59.2 | 43.3 | +24.6 | 2 | 81.0 % | +8.7 | 3 | 81.8 % |
| docs | write | 240.7 | 496.9 | 373.4 | +256.3 | 15 | 80.7 % | +132.7 | 14 | 80.6 % |
| report | stream | 461.0 | 1040.0 | 807.5 | +579.1 | 7 | 82.5 % | +346.5 | 5 | 85.1 % |

The procedures that explain each gap on the generated document (the report for the streaming writer), with their
difference in instructions per input byte:

- **generated load nvfortran over gfortran**: `stringifor_utf8::utf8_first_error` +9.6, `baruch_input::index_lines` +6.3 (92.8 % of +17.1 Ir/B)
- **generated load ifx over gfortran**: no gap, ifx runs fewer instructions (-1.9 Ir/B)
- **generated parse nvfortran over gfortran**: `baruch_document::put_string` +21.5, `baruch_blocks::lines_text` +13.6, `baruch_document::compact` +10.8, `baruch_inlines::source_byte` +10.0, `baruch_inlines::add_text` +8.1, `baruch_blocks::paragraph_text` +7.2, `baruch_inlines::handle_close_bracket` +5.9, `baruch_document::get_string` +4.9, `baruch_document::clear_node` +4.7, `baruch_document::detach` +4.4, `baruch_inlines_scan::unescape` +4.2, `baruch_blocks_definitions::parse_definition` +4.0 (80.5 % of +123.1 Ir/B)
- **generated parse ifx over gfortran**: `baruch_inlines::parse_inline` +15.1, `baruch_document::put_string` +6.7, `baruch_blocks_scan::scan_list_marker` +4.8, `baruch_inlines::add_node` +4.7, `baruch_inlines::handle_close_bracket` +3.5, `baruch_document::new_node_trusted` +3.4, `baruch_blocks::add_text` +2.8, `baruch_document::clear_node` +2.5, `baruch_blocks_state::advance_columns` +2.4, `baruch_blocks::try_extension_starts` +2.2 (81.0 % of +59.6 Ir/B)
- **generated render nvfortran over gfortran**: `baruch_html::put` +13.3, `baruch_document::put_run` +11.4 (83.2 % of +29.7 Ir/B)
- **generated render ifx over gfortran**: `baruch_html::render_core` +3.9, `baruch_walk::default_class` +3.7, `baruch_walkwalk_step::go_to` +3.5 (89.1 % of +12.6 Ir/B)
- **generated write nvfortran over gfortran**: `baruch_writer::inline_content` +50.6, `baruch_writer::escape_text` +45.3, `baruch_writer::put` +25.6, `baruch_writer::offer` +24.9, `baruch_writer::emit_line` +18.3, `baruch_writer::title_text` +16.9, `baruch_writer::last_char` +13.7, `baruch_writer::emit_text` +13.1, `baruch_writer::enter_inline` +10.3, `baruch_writer::inline_pass` +9.4, `baruch_document::put_run` +9.1, `baruch_document::get_string` +9.0, `baruch_writer::what_follows` +8.5, `baruch_writer::finish_link` +8.4, `baruch_writer::enter_block` +8.3, `baruch_writer::utf8_at` +6.9, `baruch_document::node_kind_trusted` +6.2 (80.1 % of +355.2 Ir/B)
- **generated write ifx over gfortran**: `baruch_writer::escape_text` +30.8, `baruch_writer::emphasis_reads_back` +22.8, `baruch_writer::match_brackets` +15.6, `baruch_writer::offer` +12.5, `baruch_writer::last_char` +8.3, `baruch_writer::inline_content` +8.0, `baruch_writer::inline_pass` +5.0, `baruch_writer::escape_string` +4.7, `baruch_writer::enter_inline` +4.5, `baruch_writer::what_follows` +3.6, `baruch_writer::utf8_at` +3.4, `baruch_document::get_string` +2.9, `baruch_document::node_kind_trusted` +2.8, `baruch_writer::finish_link` +2.7, `baruch_writer::put` +2.7, `baruch_references::normalize_label` +2.1, `baruch_document::next_sibling_trusted` +2.0, `baruch_writer::emit_line` +1.7 (81.0 % of +169.3 Ir/B)
- **report stream nvfortran over gfortran**: `baruch_writer::escape_markdown` +126.3, `baruch_writer::escape_text` +99.5, `baruch_stream::output` +80.9, `baruch_stream::row_line` +76.1, `baruch_stream::emit` +42.0, `baruch_stream::text_escaped` +30.5, `baruch_writer::put` +22.3 (82.5 % of +579.1 Ir/B)
- **report stream ifx over gfortran**: `baruch_writer::escape_markdown` +165.3, `baruch_writer::escape_text` +52.2, `baruch_stream::output` +28.5, `baruch_blocks_scan::scan_list_marker` +26.3, `baruch_writer::match_brackets` +22.4 (85.0 % of +346.5 Ir/B)

With the checks and the copies gone from the library's own reads, the gap is spread: 9-12 procedures for 80 % of
nvfortran's parse gap, 7-10 for ifx's, 14-18 for the tree writer's, 5-7 for the streaming writer's; only the
rendering's is made by 2-4. nvfortran's comes from its runtime, wherever the code moves a string: the document's
`put_string` (338 instructions a call, against 106 with ifx; gfortran inlines it into its callers), the lines of a
paragraph (`lines_text`, 4160 against 1272), the rendering's buffer (`put` and `put_run`, 256 and 344 a call against
57 and 55), the writer's escaping and output (`escape_text`, `inline_content`, `put`, `emit_line`). A string
assignment goes through `pgf90_str_copy_klen` and an allocation through `pgf90_alloc04a_i8`,
`__fort_gmalloc_without_abort` and `malloc`, where gfortran calls `memcpy` and `malloc` directly
([The parse](#the-parse): the runtime is 40-52 % of the nvfortran parse, 13-15 % of the gfortran one). ifx's gap is
its own code more than its runtime: the inline loop (`parse_inline`, 342 instructions a call against 117), the
walk's dispatch on the node's class (`default_class`, which gfortran inlines) and the writer's escaping and
read-back.

The 20 procedures owning the most instructions, generated document, with their instructions per call and calls per
input byte on each compiler:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_inlines::parse_inline` | 117.3 | 0.0673 | 133 | 0.0673 | 342.3 | 0.0673 |
| 2 | `baruch_document::put_string` | - | 0 | 338.2 | 0.0636 | 105.9 | 0.0636 |
| 3 | `baruch_blocks::lines_text` | 1272 | 0.00472 | 4160 | 0.00472 | 1163 | 0.00472 |
| 4 | `baruch_document::compact` | 4.631e+07 | 9.99e-08 | 1.542e+08 | 9.99e-08 | 5.865e+07 | 9.99e-08 |
| 5 | `baruch_inlines::map_lines` | 2966 | 0.00419 | 3141 | 0.00419 | 1905 | 0.00419 |
| 6 | `baruch_document::clear_node` | 101 | 0.0662 | 132.5 | 0.0863 | 107 | 0.0863 |
| 7 | `baruch_inlines::add_text` | 64.19 | 0.0316 | 320.1 | 0.0316 | 90.9 | 0.0316 |
| 8 | `baruch_inlines::source_byte` | - | 0 | 69.44 | 0.143 | 53.13 | 0.00116 |
| 9 | `baruch_blocks::incorporate_line` | 415.5 | 0.023 | 358.3 | 0.023 | 427.3 | 0.023 |
| 10 | `baruch_inlines::add_node` | 145.6 | 0.0319 | 47 | 0.0605 | 154.6 | 0.0605 |
| 11 | `baruch_blocks::paragraph_text` | 537.2 | 0.004 | 2329 | 0.004 | 1024 | 0.004 |
| 12 | `baruch_inlines::handle_close_bracket` | 968.1 | 0.00354 | 2624 | 0.00354 | 1954 | 0.00354 |
| 13 | `baruch_blocks_state::find_nonspace` | 79.59 | 0.116 | 56.99 | 0.116 | 49.13 | 0.116 |
| 14 | `baruch_inlines_scan::unescape` | 395.7 | 0.0072 | 980 | 0.0072 | 593.3 | 0.0072 |
| 15 | `baruch_document::new_node_trusted` | 47 | 0.0662 | 47 | 0.0662 | 99 | 0.0662 |
| 16 | `baruch_document::set_string_trusted` | 102.7 | 0.0636 | 38 | 0.0636 | 83 | 0.0636 |
| 17 | `baruch_blocks::add_text` | 153.2 | 0.0228 | 137.3 | 0.0228 | 278 | 0.0228 |
| 18 | `baruch_document::get_string` | 122.3 | 0.00974 | 623.3 | 0.00974 | 267 | 0.00974 |
| 19 | `baruch_blocks::continue_core` | 62.51 | 0.0688 | 47.67 | 0.0688 | 84.55 | 0.0688 |
| 20 | `baruch_blocks_scan::scan_list_marker` | 38.28 | 0.0233 | 48.09 | 0.0233 | 244.3 | 0.0233 |

::: details The rendering and the tree writer

The rendering:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_html::put` | 56.98 | 0.0663 | 255.6 | 0.0668 | 79.75 | 0.0668 |
| 2 | `baruch_document::put_run` | 55.26 | 0.0389 | 344.3 | 0.0393 | 86.4 | 0.0393 |
| 3 | `baruch_document::put_bytes` | 267.8 | 0.0387 | 268.4 | 0.0387 | 234.2 | 0.0387 |
| 4 | `baruch_walk::walk_step` | 80.1 | 0.0877 | 85.31 | 0.0877 | 103.3 | 0.0877 |
| 5 | `baruch_html::render_core` | 49.19 | 0.0871 | 53.59 | 0.0871 | 94.55 | 0.0871 |
| 6 | `baruch_html::render_tree` | 5.007e+07 | 9.99e-08 | 3.77e+07 | 9.99e-08 | 5.083e+07 | 9.99e-08 |
| 7 | `baruch_walk_walk_step_go_to` | - | 0 | 48 | 0.0861 | - | 0 |
| 8 | `baruch_walk::default_class` | - | 0 | 11.26 | 0.0861 | 43.33 | 0.0861 |
| 9 | `baruch_walkwalk_step::go_to` | - | 0 | - | 0 | 41 | 0.0861 |
| 10 | `go_to` | 34.85 | 0.0861 | - | 0 | - | 0 |
| 11 | `baruch_document::node_kind_trusted` | 9 | 0.18 | 14 | 0.19 | 10 | 0.18 |
| 12 | `baruch_document::is_node` | 13 | 0.0877 | 16 | 0.0877 | 13 | 0.0877 |
| 13 | `baruch_document::put_string_trusted` | 36 | 0.0387 | 36 | 0.0387 | 34 | 0.0387 |
| 14 | `baruch_document::next_sibling_trusted` | 9 | 0.0661 | 14 | 0.0661 | 10 | 0.0661 |
| 15 | `baruch_document::root` | 6 | 0.0877 | 8 | 0.0877 | 6 | 0.0877 |
| 16 | `baruch_document::parent_trusted` | 9 | 0.0358 | 14 | 0.0437 | 10 | 0.0437 |
| 17 | `baruch_document::first_child_trusted` | 9 | 0.0215 | 14 | 0.0215 | 10 | 0.0215 |
| 18 | `baruch_html_in_tight_list` | - | 0 | 35.74 | 0.00791 | - | 0 |
| 19 | `baruch_html::code_block` | 440.9 | 0.000256 | 959.9 | 0.000256 | 1084 | 0.000256 |
| 20 | `baruch_html::istr` | - | 0 | 488 | 0.000468 | 259 | 0.000468 |

The tree writer:

| # | Procedure | gfortran Ir/call | gfortran calls/B | nvfortran Ir/call | nvfortran calls/B | ifx Ir/call | ifx calls/B |
|--:|---|--:|--:|--:|--:|--:|--:|
| 1 | `baruch_writer::escape_text` | 1528 | 0.0286 | 3110 | 0.0286 | 2604 | 0.0286 |
| 2 | `baruch_writer::inline_content` | 1318 | 0.00419 | 1.341e+04 | 0.00419 | 3234 | 0.00419 |
| 3 | `baruch_writer::emphasis_reads_back` | 4734 | 0.00419 | - | 0 | 1.017e+04 | 0.00419 |
| 4 | `baruch_writer::offer` | 92 | 0.102 | 335 | 0.102 | 214 | 0.102 |
| 5 | `baruch_writer::emit_line` | 614 | 0.0231 | 1404 | 0.0231 | 689.7 | 0.0231 |
| 6 | `baruch_writer::put` | 67.47 | 0.0958 | 334.6 | 0.0958 | 95.22 | 0.0958 |
| 7 | `baruch_writer::title_text` | 4049 | 0.00294 | 8134 | 0.00354 | 3767 | 0.00354 |
| 8 | `baruch_writer::enter_inline` | 326 | 0.0552 | 513.1 | 0.0552 | 407.1 | 0.0552 |
| 9 | `baruch_writer::match_brackets` | 413.9 | 0.0286 | - | 0 | 959.3 | 0.0286 |
| 10 | `baruch_writer::emit_text` | 2217 | 0.00541 | 4641 | 0.00541 | 1267 | 0.00541 |
| 11 | `baruch_writer::last_char` | 189.2 | 0.0293 | 658.5 | 0.0293 | 473.8 | 0.0293 |
| 12 | `baruch_writer::enter_block` | 920.2 | 0.0103 | 1725 | 0.0103 | 784.3 | 0.0103 |
| 13 | `baruch_writer::inline_pass` | 1732 | 0.00419 | 3987 | 0.00419 | 2926 | 0.00419 |
| 14 | `baruch_writer::put_raw` | 196.3 | 0.0727 | 202.4 | 0.0727 | 195.1 | 0.0727 |
| 15 | `baruch_writer::finish_link` | 1612 | 0.00354 | 3979 | 0.00354 | 2376 | 0.00354 |
| 16 | `baruch_writer::leave_inline` | 138.8 | 0.0552 | 220.7 | 0.0552 | 153.9 | 0.0552 |
| 17 | `baruch_document::node_kind_trusted` | 9 | 0.645 | 14 | 0.856 | 10 | 0.861 |
| 18 | `baruch_writer::last_closers` | 297.6 | 0.0286 | 406.6 | 0.0286 | 329.2 | 0.0286 |
| 19 | `baruch_writer::what_follows` | 97.86 | 0.0286 | 393.7 | 0.0286 | 223 | 0.0286 |
| 20 | `baruch_document::get_string` | 105.4 | 0.0201 | 555.3 | 0.0201 | 249.2 | 0.0201 |

:::

The calls per byte are the same on the three compilers for nearly every procedure: they inline the same procedures,
and none inlines across modules. `node_ok`, the public handle check, which ran 0.97 times per input byte in the parse
of the generated document at the base, 0.36 in its rendering and 2.1-2.2 in its writing, is not called by any stage
of the library any more (the parse's few calls, for the block phase's tombstones, round to 0):

| Corpus | Stage | gfortran node_ok calls/B | nvfortran node_ok calls/B | ifx node_ok calls/B |
|---|---|--:|--:|--:|
| spec | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| spec | parse | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| spec | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| spec | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | parse | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| generated | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | load | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | parse | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | render | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| docs | write | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |
| report | stream | 0 (inlined or not called) | 0 (inlined or not called) | 0 (inlined or not called) |

What differs is the cost of a call: `get_string`, which returns a copy of a pooled string (a reference definition, a
code span's raw text), costs 105-122 instructions with gfortran, 249-267 with ifx, 555-623 with nvfortran; the
writer's `put`, which appends to the output, 67, 95 and 335; a trusted read such as `node_kind_trusted` 9, 10 and 14.
Where the compilers do inline differently, it is within a module: nvfortran inlines the writer's
`emphasis_reads_back` and `match_brackets` (absent from its profile) and makes `add_node` cheaper (47 instructions a
call against 146 with gfortran); gfortran inlines the document's `put_string` into the trusted writes.

### Cross-module optimisation, a what-if

Each module of BARUCH is a file, and a compiler inlines across files only with its link-time optimisation. At the base, three
scratch builds measured what it would give, not adopted then (D5 of szaghi/BARUCH#5): gfortran `-flto=auto`, ifx `-ipo`, nvfortran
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
| spec | parse | 90.9 | 165.7 | 1.82 | 256.3 | 2.82 | 193.5 | 2.13 | 0.0899 | 0.103 | 0.103 | 0.0641 |
| spec | render | 22.7 | 33.1 | 1.45 | 69.8 | 3.07 | 45.2 | 1.99 | 0.000112 | 0.0121 | 0.0113 | 0.0109 |
| spec | write | 152.4 | 211.0 | 1.38 | 469.2 | 3.08 | 310.6 | 2.04 | 0.000268 | 0.543 | 0.477 | 0.372 |
| generated | parse | 132.3 | 216.2 | 1.63 | 356.4 | 2.69 | 273.9 | 2.07 | 0.182 | 0.125 | 0.129 | 0.0904 |
| generated | render | 20.5 | 42.1 | 2.05 | 71.8 | 3.50 | 54.7 | 2.66 | 3.3e-06 | 0.0024 | 0.0017 | 0.00124 |
| generated | write | 195.1 | 308.1 | 1.58 | 664.1 | 3.40 | 478.2 | 2.45 | 0.000584 | 0.714 | 0.661 | 0.564 |
| docs | parse | 99.5 | 241.1 | 2.42 | 545.7 | 5.48 | 363.9 | 3.66 | 0.128 | 0.0894 | 0.0898 | 0.0678 |
| docs | render | 19.8 | 34.7 | 1.75 | 59.2 | 3.00 | 43.3 | 2.19 | 4.74e-06 | 0.0083 | 0.00508 | 0.00294 |
| docs | write | 198.6 | 241.6 | 1.22 | 498.0 | 2.51 | 374.5 | 1.89 | 0.000532 | 0.509 | 0.477 | 0.414 |

Every stage still costs BARUCH more instructions than cmark, by smaller factors than at the base. Built with
gfortran, the parse takes 1.6-2.4 times cmark's instructions, the rendering 1.5-2.1 times and the writing 1.2-1.6
times (at the base: 3.9-4.8, 3.5-6.4 and 2.7-3.7); with nvfortran 2.7-5.5, 3.0-3.5 and 2.5-3.4; with ifx 2.1-3.7,
2.0-2.7 and 1.9-2.5. The docs corpus keeps the parse farthest, because its load repairs one invalid page a code
point at a time ([The parse](#the-parse)); the writer is the stage where BARUCH is closest (cmark's commonmark
renderer is itself its slowest stage, 152-199 instructions per byte against 91-132 for its parse and 20-23 for its
HTML). The allocations have turned around in the parse: 0.06-0.13 heap blocks per input byte in BARUCH against
0.09-0.18 in cmark, fewer on the generated and docs corpora. The rendering allocates 0.001-0.012 blocks per input
byte (a few per document, none per node), cmark nothing but its buffer; the writers 0.0003-0.0006 in cmark against
0.37-0.71, the tree writer's work arrays and lines ([Memory](#memory)).

The ratios over cmark at v0.1.0 (the library after the first two phases of the optimisation, `8336f4f`, measured
again on the same corpora: the copy of its sources at the night's second step) and now, for the stages phases 3 and 4
changed, generated document and docs corpus, parse with its load:

| Corpus | Stage | cmark Ir/B | gfortran v0.1.0 | now | nvfortran v0.1.0 | now | ifx v0.1.0 | now |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| generated | parse | 132.3 | 2.52 | 1.63 | 3.56 | 2.69 | 2.85 | 2.07 |
| generated | render | 20.5 | 3.98 | 2.05 | 8.85 | 3.50 | 6.12 | 2.66 |
| generated | write | 195.1 | 2.02 | 1.58 | 5.05 | 3.40 | 3.34 | 2.45 |
| docs | parse | 99.5 | 3.28 | 2.42 | 6.30 | 5.48 | 4.40 | 3.66 |
| docs | render | 19.8 | 4.41 | 1.75 | 8.18 | 3.00 | 5.75 | 2.19 |
| docs | write | 198.6 | 1.43 | 1.22 | 3.41 | 2.51 | 2.41 | 1.89 |

The rendering moved the most (the strings written from the pool in one pass, the escaping into the buffer): from 4-9
times cmark's instructions to 1.8-3.5; the parse from 2.5-6.3 to 1.6-5.5 (the trusted writes, the spare nodes, the
reservation); the writer from 1.4-5.1 to 1.2-3.4 (the strings read in place). What is left of the gap is no longer a
named cost of the kind phases 1-4 removed (checks, statuses, copies, tombstones, growth): it is the work itself, the
allocations the parse and the writer still make for their own text, and the compilers' runtimes
([Compilers](#compilers)). The time ratios of the [benchmark](/reference/performance#reading-the-numbers) (cmark
1.3-1.6 times faster than the gfortran build on parse + render) are smaller than the instruction ratios of the same
stages (1.75 on the specification, 1.69 on the generated document, 2.31 on the docs corpus): BARUCH runs more
instructions per second than cmark.

## What-if

What removing each of the largest bottlenecks of the sections above would gain, measured: the bound of each change
of the [backlog](#backlog). An experiment is a patch of the library, `scripts/bench/experiments/NN-NAME.patch`,
applied to a copy of the repository (`cp -r`: the library of the working tree is never changed) by
`scripts/bench/experiment.sh`, which then measures the copy as the sections above measure the library:

- **conformance**: `spec.sh commonmark` and `spec.sh commonmark --roundtrip` on the copy (every experiment keeps
  652/652 and 652/652);
- **instructions**: callgrind on each stage of the generated document and on the streaming writer's report
  (`profile.sh`, one repetition, exact), with gfortran and nvfortran, and ifx for the experiments that aim at it;
  the reference is an unpatched copy measured the same way (for 01-09 the base, whose gfortran parse counted
  4805489754 instructions);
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
library), so their reference columns differ from 01-09's; experiments 14 to 16 each on the library of the step before
the one it bounds (14 on the library of phase 3, 15 on that of step 4.1, 16 on that of step 4.2). The link-time optimisation inlines the stage procedures into the driver, so callgrind finds no symbol to collect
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
| 14-literals-in-place | gfortran | 307.7 → 307.7 | 60.3 → 42.1 | 382.0 → 307.7 | 461.3 → 461.3 | 1.000 | 1.432 | 1.242 | 1.000 |
| 14-literals-in-place | nvfortran | 448.0 → 448.0 | 137.8 → 71.8 | 982.1 → 662.9 | 1040.1 → 1040.1 | 1.000 | 1.921 | 1.481 | 1.000 |
| 14-literals-in-place | ifx | 351.7 → 351.7 | 92.2 → 54.7 | 648.8 → 477.0 | 807.6 → 807.6 | 1.000 | 1.686 | 1.360 | 1.000 |
| 15-no-compaction | gfortran | 307.7 → 262.8 | 42.1 → 42.1 | 307.7 → 308.4 | 461.3 → 461.3 | 1.171 | 1.000 | 0.998 | 1.000 |
| 15-no-compaction | nvfortran | 448.0 → 407.6 | 71.8 → 71.8 | 662.9 → 663.8 | 1040.1 → 1040.0 | 1.099 | 1.000 | 0.999 | 1.000 |
| 15-no-compaction | ifx | 351.7 → 328.2 | 54.7 → 54.7 | 477.0 → 477.9 | 807.6 → 807.6 | 1.072 | 1.000 | 0.998 | 1.000 |
| 16-no-checks | gfortran | 265.9 → 236.5 | 42.1 → 42.1 | 307.7 → 307.7 | 461.3 → 461.1 | 1.125 | 1.000 | 1.000 | 1.001 |
| 16-no-checks | nvfortran | 419.9 → 387.2 | 71.8 → 71.8 | 662.9 → 662.9 | 1040.1 → 1039.8 | 1.084 | 1.000 | 1.000 | 1.000 |
| 16-no-checks | ifx | 333.5 → 306.1 | 54.7 → 54.7 | 477.0 → 476.9 | 807.6 → 807.2 | 1.090 | 1.000 | 1.000 | 1.000 |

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
| 14-literals-in-place | gfortran | 1.00 (19.6 %) | 1.53 | 1.20 (17.2 %) | 1.14 | 1.90 (91.5 %) | 1.12 (7.8 %) | 1.04 (14.3 %) |
| 14-literals-in-place | nvfortran | 0.97 | 2.36 (17.3 %) | 1.39 | 1.05 (14.6 %) | 2.55 (17.0 %) | 1.34 (16.2 %) | 1.07 |
| 14-literals-in-place | ifx | 0.99 | 1.69 | 1.28 (15.3 %) | 1.03 | 1.44 (7.0 %) | 1.15 (8.0 %) | 1.05 |
| 15-no-compaction | gfortran | 1.13 (39.9 %) | 0.90 (29.6 %) | 0.97 | 1.12 (14.9 %) | 0.89 (17.1 %) | 1.01 (63.2 %) | 0.96 (7.4 %) |
| 15-no-compaction | nvfortran | 1.04 (12.1 %) | 1.05 (21.4 %) | 1.00 (8.0 %) | 1.05 (29.3 %) | 0.88 | 0.91 (5.6 %) | 1.04 (5.6 %) |
| 15-no-compaction | ifx | 1.12 (22.0 %) | 1.16 (47.8 %) | 0.97 (12.4 %) | 0.99 (14.7 %) | 0.91 | 0.98 (21.0 %) | 0.99 (7.6 %) |
| 16-no-checks | gfortran | 0.99 | 1.13 (26.3 %) | 1.08 | 1.14 | 1.13 (140.2 %) | 1.01 (7.8 %) | 0.91 (20.7 %) |
| 16-no-checks | nvfortran | 0.99 (5.4 %) | 0.96 (15.0 %) | 1.07 | 1.11 (9.1 %) | 0.80 (36.6 %) | 1.08 (9.3 %) | 1.06 |
| 16-no-checks | ifx | 1.08 | 1.01 (6.2 %) | 1.01 | 1.05 | 1.31 | 0.94 | 0.99 (9.9 %) |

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
| 14-literals-in-place | 652/652 passed, 652/652 round trip | j1,j2 |
| 15-no-compaction | 652/652 passed, 652/652 round trip | k1,k2 |
| 16-no-checks | 652/652 passed, 652/652 round trip | l1,l2 |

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
- **08, one compaction**: 1.018 and 1.010. The compaction after the blocks was the small one (2.0 % of the parse in
  the base's call tree); the one after the inlines (9.3 %) stayed, until 15 bounded it.
- **09, together**: load and parse 1.615 and 1.625, rendering 1.278 and 1.159, tree writer 1.446 and 1.322,
  streaming writer 1.161 and 1.173. In time, gfortran's rendering ran 1.32 times faster and its tree writer 1.33 on the generated document, nvfortran's load and parse 1.31, rendering 1.29 and writer 1.29 on the docs corpus.
- **14, the strings read in place** (the step's own patch: the renderer and the writer append a string from the pool
  to their output, escaped through a table, and ask its length or edges without a copy): the rendering 1.432 with
  gfortran, 1.921 with nvfortran and 1.686 with ifx, the tree writer 1.242, 1.481 and 1.360; the parse unchanged. In
  time, gfortran's rendering of the generated document ran 1.53 times faster, ifx's 1.69, nvfortran's writer 1.39.
- **15, no compaction at all** (the tombstones and the dead strings left in the tree, not a change one could keep: a
  parse must leave none): the parse 1.192 with gfortran, 1.112 with nvfortran and 1.078 with ifx, the bound of what
  fewer tombstones and a cheaper compaction can gain. Its times did not repeat within 5 %, but for gfortran's writer
  (0.97, a stage it does not change: noise).
- **16, the public checks answering at once** (`node_ok`, `kind_ok`, `link_ok` returning true): the parse 1.142 with
  gfortran, 1.096 with nvfortran and 1.098 with ifx. The trusted writes went beyond it (169-217 % of its gain, [After
  the optimisation](#after-the-optimisation)): they also skip the status, the dynamic dispatch and the public
  procedure's own call. In time, ifx's load and parse ran 1.08 times faster.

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
| 1 | Literals read in place by the renderer and the writer | what-if 14 | gfortran 12.3 %, nvfortran 24.6 %, ifx 19.2 % | gfortran: render 1.53; nvfortran: parse 0.97, write 1.39; ifx: parse 0.99, render 1.69 | internal | none to the output (HTML and Markdown byte-identical): internal sinks of the document, not exported | candidate |
| 2 | Trusted reads inside the library | what-if 02 | gfortran 15.4 %, nvfortran 8.0 % | gfortran: none repeated; nvfortran: write 1.10 | internal | a library defect would no longer be caught by the handle check (the public accessors keep it) | candidate |
| 3 | Link-time optimisation in the release modes | what-if 07 | gfortran 12.6 %, ifx 6.3 % | gfortran: write 1.16; ifx: parse 1.04 | none (build) | fobos and the installer change; LTO objects are compiler-version specific (a library archive built with -flto needs the same gfortran to link) | candidate |
| 4 | No `errmsg = ''` on success | what-if 01 | gfortran 5.2 %, nvfortran 7.6 % | gfortran: parse 1.03; nvfortran: write 1.08 | public, or internal | none to conformance (652/652); status_ok leaving `errmsg` unallocated changes the documented contract ("an empty errmsg on success"), the alternative (the parser's 102 internal calls pass no `errmsg`) does not | candidate |
| 5 | The writer writes a plain run in one call | what-if 05 | gfortran 4.9 %, nvfortran 6.0 % | gfortran: parse 1.01, write 1.05; nvfortran: parse 0.97, render 1.01, write 1.10 | none | the round trip is the guard (652/652 recorded): an escape missed in a run would show there | candidate |
| 6 | One allocation per string accessor | what-if 03 | gfortran 3.6 %, nvfortran 5.4 % | gfortran: write 0.98; nvfortran: parse 1.03, write 1.11 | none | none: the same results, one assignment fewer | candidate |
| 7 | Fewer tombstones, a cheaper compaction | what-if 15 | gfortran 6.7 %, nvfortran 3.3 %, ifx 2.6 % | gfortran: write 0.97; nvfortran: none repeated; ifx: none repeated | internal | the trees node for node as before; a handle no longer tells the order the nodes were made in | candidate |
| 8 | Trusted writes inside the parser | what-if 16 | gfortran 4.8 %, nvfortran 2.8 %, ifx 3.2 % | gfortran: parse 0.99, write 1.08; nvfortran: write 1.07; ifx: parse 1.08, write 1.01 | internal | a parser defect would no longer be caught by the public checks (the public methods keep them; the debug modes and the fuzzer run the parser) | candidate |
| 9 | Byte loops for the line and text scans | what-if 04 | gfortran 3.9 %, nvfortran 1.8 % | gfortran: parse 1.03, write 1.01; nvfortran: parse 1.10 | none | none to conformance (652/652); the gain differs by compiler (each runtime's `scan` costs differently) | candidate |
| 10 | `escape_href` compares integers | what-if 06 | gfortran 0.0 %, nvfortran 0.1 %, ifx 3.3 % | gfortran: none repeated; nvfortran: parse 1.01, render 1.04, write 1.02; ifx: parse 0.98, write 1.00 | none | none | candidate |
| 11 | One compaction per parse | what-if 08 | gfortran 0.7 %, nvfortran 0.3 % | gfortran: parse 1.03, write 0.99; nvfortran: parse 1.05, write 1.00 | internal | none to conformance (652/652): the block parser's tombstones wait for the inline parse's compaction | candidate |
| 12 | The streaming writer's escaping and lines | its share (no experiment) | at most 47.3 % of the stream (gfortran, report): its procedures' own share | - | none | shares the tree writer's escaping (`escape_markdown`) | candidate |
| 13 | Integers written without an internal `write` | its share (no experiment) | at most 1.8 % of the render (nvfortran, docs): its procedures' own share | - | none | none | candidate |
| 14 | The tree's arrays reserved from the input size | its share (no experiment) | at most 0.9 % of the parse (gfortran, docs): its procedures' own share | - | none | memory: a reservation too large for a small document (the doubling stays as the fallback) | candidate |
| 15 | `escape_html` into the output buffer | its share (no experiment) | - | - | none | none: the escaped bytes written in place instead of an allocated result | candidate |
| 16 | The load: sanitising and the UTF-8 check | its share (no experiment) | at most 93.2 % of the load (nvfortran, docs): its procedures' own share | - | none (StringiFor for the check) | a valid input is checked once; the repair of an invalid one is StringiFor's (one code point at a time) | not worth it |
| 17 | The rendering walk itself | its share (no experiment) | at most 64.9 % of the render (ifx, generated): its procedures' own share | - | none | one event per node, a `select case` on its kind: no single cause | not worth it |
| 18 | The tree writer's traversal and style | its share (no experiment) | at most 64.2 % of the write (gfortran, spec): its procedures' own share | - | none | the round-trip guarantees (read-back, style) are what it computes: no single cause | not worth it |
| 19 | The block algorithm itself | its share (no experiment) | at most 44.9 % of the parse (gfortran, spec): its procedures' own share | - | none | the CommonMark block structure, line by line: no single cause | not worth it |
| 20 | The inline algorithm itself | its share (no experiment) | at most 27.3 % of the parse (gfortran, docs): its procedures' own share | - | none | the CommonMark algorithm (delimiter runs, brackets, emphasis): no single cause | not worth it |
| 21 | Building the tree node by node | its share (no experiment) | at most 14.6 % of the parse (nvfortran, generated): its procedures' own share | - | internal | spread over many procedures, each a few instructions; the cost of each call is what the trusted reads and LTO remove | not worth it |
| 22 | The benchmark driver | its share (no experiment) | at most 0.7 % of the stream (gfortran, report): its procedures' own share | - | none | not the library | not worth it |

At the base, the trusted reads (02) were the largest bound and touched only procedures the library does not export. Link-time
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

The follow-up plan (szaghi/BARUCH#6) has taken every measured candidate of the table, and the unmeasured ones its
phase 3 named (`escape_html` into the buffer, the reservation of the arrays, `istr`), each step reaching at least
half of its bound, the link-time optimisation for `static-gnu` alone (the shared library gained under 5 %); its
phase 4 added three candidates, each bounded by its experiment first (14, 15, 16: the strings read in place, the
tombstones and the compaction, the parser's trusted writes), and took them. The ranks above are the bounds measured
on the library each experiment changed; what the library runs since is [After the optimisation](#after-the-optimisation).
Left: the streaming writer's escaping and lines, the load's repair of an invalid input (StringiFor's), and the causes
marked "not worth it", the work of the algorithms themselves.
