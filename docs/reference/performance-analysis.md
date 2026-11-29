# Performance analysis

Where BARUCH spends its time and its memory: each stage (load, parse, render, tree writer, streaming writer,
extensions) broken down to the functions it runs, with gfortran 16.2, nvfortran 26.9 and ifx 2026.2, on the corpora
of the [benchmark](/reference/performance#the-corpora). [Performance](/reference/performance) gives the throughput of
each stage; this page gives the reasons behind it. Every number here comes from a summary committed under
`scripts/bench/profiles/` and the script that wrote it, so that the analysis can be run again and checked.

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
| `profile-intel` | ifx | `-O3 -g` | `-O3` |

nvfortran's `-gopt` writes the debug information without lowering the optimisation, as `-g` would.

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
gfortran driver on the generated document). Each stage is one procedure of the library, and callgrind collects only
while it runs (`--toggle-collect`):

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

### The summary

The raw profile stays in `build/profile/out/` (not tracked: about 100 KB per run, one cost per source line, the paths
of the machine in it); `scripts/profile/summarise.py` reduces it to a table of tab-separated values,
`build/profile/summaries/COMPILER-CORPUS-STAGE.tsv`, which `--save` copies to `scripts/bench/profiles/DATE-COMPILER-CORPUS-STAGE.tsv` (never overwriting one: a second the same day is
`-2`). Its header lines (`#`) name the mode and the compiler's version, the corpus (bytes and SHA-256), the stage, the
extensions, valgrind's version and the instructions collected; then one row per function, the 40 with the most
instructions of their own, and a row `other` for the rest:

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
`callgrind_annotate --inclusive=yes` does.
