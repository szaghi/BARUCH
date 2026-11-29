# Installation

BARUCH is a Fortran library: one module to `use` (`baruch`) and one archive to link (`libbaruch.a`, which also holds
its dependencies). There are three ways to get it:

1. the [one-line installer](#one-line-installer), into a prefix such as `~/.local`, with pkg-config files;
2. a [FoBiS build](#with-fobis) of a clone, or BARUCH as a FoBiS dependency of your project;
3. an [fpm build](#with-fpm), or BARUCH as an fpm dependency.

Then [check the install](#check-the-install).

## Requirements

### Compiler

A Fortran 2018 compiler. BARUCH is built and tested with:

| Compiler | Version | Tested |
|---|---|---|
| GNU gfortran | 16.2 | on every push (optimised); locally with every runtime check on |
| NVIDIA nvfortran | 26.9 | on every push (optimised); locally with every runtime check on |
| Intel ifx | 2026.2 | on every push (optimised); locally with every check on but bounds, which ifx 2026.2 reports falsely on a valid substring |

Older versions of the three are not tested. BARUCH has no module state, so it can run in several threads at once;
gfortran up to 16.2 cannot, for a defect of its own: the length of a deferred-length character function result is
kept in a static temporary that the threads share ([GCC PR 97977](https://gcc.gnu.org/bugzilla/show_bug.cgi?id=97977),
[PR 113797](https://gcc.gnu.org/bugzilla/show_bug.cgi?id=113797)). nvfortran and ifx pass the threaded test
([Conventions](./conventions#mpi-and-openmp-agnostic)).

gfortran builds the fastest library, on every stage and corpus of the [benchmark](/reference/performance): nvfortran's
parse, rendering and writing run 1.5 to 2.2 times its instructions, ifx's 1.3 to 2.2 times
([Compilers](/reference/performance-analysis#compilers)).

### Dependencies

| Library | What for | Version |
|---|---|---|
| [StringiFor](https://github.com/szaghi/StringiFor) | text, UTF-8, Unicode classes, encodings | **v1.12.3 or later**: the first with Unicode punctuation (`is_punct(unicode=.true.)`, used by the emphasis rules) and full case folding (`casefold()`, used to match link labels) |
| [PENF](https://github.com/szaghi/PENF) | the kinds | its default branch |
| [FACE](https://github.com/szaghi/FACE), [BeFoR64](https://github.com/szaghi/BeFoR64) | used by StringiFor | their default branch |

You install none of them: FoBiS (`fobis fetch`) and fpm fetch them as sources and compile them with BARUCH, and the
installer's release tarball carries them. BARUCH follows their latest default branch: nothing is pinned (no tag in
`fobos` or `fpm.toml`, no tracked `fobos.lock`). An older StringiFor already fetched into `src/third_party` is
refreshed by `fobis fetch --update`.

### Tools

| Tool | Needed for | Version |
|---|---|---|
| [FoBiS](https://github.com/szaghi/FoBiS) | the FoBiS build, the tests, the scripts | 3.8 or later (the double-dash command line); the installer installs it when it is missing, in a private environment, with Python 3.11 or later |
| [fpm](https://fpm.fortran-lang.org) | the fpm build | tested with 0.13 |
| bash, curl, tar | the one-line installer | bash 3.2 or later |

### Optional

| Tool | Needed for |
|---|---|
| Python 3 | the conformance scripts (`scripts/spec.sh`, `scripts/corpus.sh`), the benchmark (`scripts/bench.sh`), the documentation's figures (`scripts/docs_infographics.py`, `scripts/docs_figures.py`, `scripts/ansi2svg.py`) |
| [Node.js](https://nodejs.org) and [formal](https://github.com/szaghi/formal) | building this documentation (`fobis rule --ex makedoc`: the API pages, then VitePress) |
| pkg-config | compiling against an install of the installer |
| [cmark](https://github.com/commonmark/cmark) | the benchmark's comparison ([Performance](/reference/performance)); built locally, never linked |

No C compiler, no C library: BARUCH has no binding to anything (cmark, above, is only a yardstick, run as a program).

## One-line installer

```bash
curl -fsSL https://github.com/szaghi/BARUCH/releases/latest/download/install.sh | bash
```

This downloads the latest release and installs the static library and its module files into `~/.local`, built with
FoBiS or fpm (a menu asks when you do not say which) and the compiler of `$FC` (gfortran when unset). Options go after
`bash -s --`:

```bash
curl -fsSL https://github.com/szaghi/BARUCH/releases/latest/download/install.sh | bash -s -- --build fpm --nvidia --prefix /opt/baruch
```

The same script is `scripts/install.sh` in a clone; `--source DIR` builds a local tree instead of downloading a
release, the way to install the current `main`:

```bash
bash scripts/install.sh --source . --build fobis --gnu
```

| Option | |
|---|---|
| `--build fobis\|fpm` | the build system (the release ships both); with neither given, a menu on the terminal, else FoBiS |
| `--fc FC` | the Fortran compiler, by name or path (default: `$FC`, else gfortran) |
| `--gnu`, `--intel`, `--nvidia` | gfortran, ifx, nvfortran |
| `--prefix DIR` | where to install (default: `~/.local`) |
| `--tag TAG` | the release to install (default: the latest) |
| `--source DIR` | build a local tree instead of downloading a release |
| `--deps` | install the system packages the project needs (BARUCH needs none) |
| `--dry-run` | download, detect and check, print what would be done, build nothing |
| `--uninstall` | remove what the installer put in `--prefix`: one compiler's install with `--fc`/`--gnu`/..., all of them otherwise |
| `--keep` | keep the build directory (kept anyway when a stage fails) |
| `--verbose` | show the build output (otherwise it goes to a log, shown when a stage fails) |
| `--version`, `-h`, `--help` | the installer's interface version, the usage |

With FoBiS, the mode is the static library of the compiler's family: `static-gnu`, `static-nvf`, `static-intel`.
Each compiler gets its own install, side by side, named by the compiler and its version:

| Path under the prefix | Holds |
|---|---|
| `lib/baruch/<compiler>-<version>/` | `libbaruch.a` (for example `lib/baruch/gnu-16.2.0/`) |
| `include/baruch/<compiler>-<version>/` | the module files |
| `lib/pkgconfig/baruch-<compiler>-<version>.pc`, `lib/pkgconfig/baruch.pc` | pkg-config files: the one named by the compiler, and the last install's |
| `share/baruch/<compiler>-<version>/manifest` | the files installed, for `--uninstall` |

Then compile against the install through pkg-config:

```bash
export PKG_CONFIG_PATH=$HOME/.local/lib/pkgconfig:$PKG_CONFIG_PATH
gfortran $(pkg-config --cflags baruch) hello.f90 $(pkg-config --libs baruch) -o hello
```

The installer is FoBiS's, rendered from the project's `fobos` by `fobis scaffold`
([one-line installer](https://szaghi.github.io/FoBiS/cookbook/installer)): exit status 0 when done, 1 when a stage
failed (its name and the end of its log are shown), 2 on a usage error.

## With FoBiS

### Build from the sources

```bash
git clone https://github.com/szaghi/BARUCH && cd BARUCH
fobis fetch                       # PENF, StringiFor, FACE, BeFoR64 into src/third_party
fobis build --mode static-gnu     # lib/gnu/static/libbaruch.a, its modules in lib/gnu/static/mod
```

then compile your program against the module files and the archive, which holds BARUCH and its dependencies:

```bash
gfortran -I BARUCH/lib/gnu/static/mod my_program.f90 BARUCH/lib/gnu/static/libbaruch.a -o my_program
```

`fobis build --lmodes` lists the modes; the first, `static-gnu`, is the default of a bare `fobis build`.

| Mode | Builds | Compiler |
|---|---|---|
| `static-gnu`, `shared-gnu` | `libbaruch.a` in `lib/gnu/static/` (with [link-time optimisation](#link-time-optimisation)), `libbaruch.so` in `lib/gnu/shared/`, modules in `mod/` beside them | gfortran |
| `static-nvf`, `shared-nvf` | the same in `lib/nvf/static/`, `lib/nvf/shared/` | nvfortran |
| `static-intel`, `shared-intel` | the same in `lib/intel/static/`, `lib/intel/shared/` | ifx |
| `tests-gnu`, `tests-nvf`, `tests-intel` | the test programs in `exe/`, optimised (what CI runs) | each |
| `tests-gnu-debug`, `tests-nvf-debug`, `tests-intel-debug` | the tests with every runtime check on (ifx: every check but bounds) | each |
| `tests-gnu-coverage` | the tests with coverage instrumentation (`fobis rule --ex makecoverage`) | gfortran |
| `tests-gnu-omp`, `tests-nvf-omp` | the tests with OpenMP: eight threads parse, render and write in `baruch_test_threads` (gfortran fails it, see [Compiler](#compiler)) | gfortran, nvfortran |

The test modes share `exe/`: remove it before switching mode or compiler.

### Link-time optimisation

`static-gnu`, and so the installer's gfortran build, compiles with `-flto=auto -ffat-lto-objects`: each object of
`libbaruch.a` holds GCC's intermediate code beside its machine code. Linked by gfortran, a program then gets BARUCH
optimised across its modules with no flag of its own (GCC's linker plugin finds the intermediate code; `-flto` at the
link does the same explicitly). Measured with callgrind on one parse, rendering and writing of the benchmark's 10 MB
generated document, a program linked against the archive runs 12.5 % fewer instructions in the parse
(300.0 to 262.6 per input byte), 8.0 % in the rendering (80.8 to 74.3) and 7.9 % in the writer (389.8 to 359.1)
([the what-if](/reference/performance-analysis#cross-module-optimisation-a-what-if)). What it needs:

| | |
|---|---|
| the link | gfortran, the version that built the archive (as for the module files); the link takes longer, the library being optimised there: 2.4 s instead of 0.1 s for the benchmark's driver |
| the archive | 9.7 MB instead of 3.7 MB |
| opting out | `-fno-lto` at the link: the machine code of the objects is linked as it is, the instructions of a build without link-time optimisation |

The other library modes have none. `shared-gnu`: the shared library linked with `-flto` measured 3.7 % fewer
instructions in the parse, 0.4 % and 1.3 % in the rendering and the writer, under the 5 % of a stage that the plan asked of it (szaghi/BARUCH#6, step 3.1).
ifx's `-ipo` writes objects of intermediate code only, which a plain archive and FoBiS's link cannot read, and
nvfortran 26.9 ignores `-Mipa`. The test modes, which the benchmark builds, have none either: their numbers are those
of a build without it.

```bash
fobis build --mode tests-gnu && bash scripts/run_tests.sh
```

The rules (`fobis rule --list`): `makecoverage` and `makecoverage-analysis` (the tests with coverage, the badge),
`docs-examples` (build and run the documentation's examples), `makedoc` (this documentation), `clean` (every build
product).

### As a FoBiS dependency

Declare BARUCH and its dependencies in your project's `fobos` (`fobis fetch` is not transitive), and leave their
tests, documentation and scripts out of your build:

```ini
[dependencies]
deps_dir   = src/third_party
PENF       = https://github.com/szaghi/PENF
BeFoR64    = https://github.com/szaghi/BeFoR64
FACE       = https://github.com/szaghi/FACE
StringiFor = https://github.com/szaghi/StringiFor
BARUCH     = https://github.com/szaghi/BARUCH

[default]
compiler     = gnu
cflags       = -c -O2
src          = src/
exclude_dirs = src/third_party/BARUCH/src/tests src/third_party/BARUCH/docs src/third_party/BARUCH/scripts
               src/third_party/StringiFor/src/tests src/third_party/StringiFor/docs src/third_party/StringiFor/scripts
               src/third_party/PENF/src/tests src/third_party/PENF/docs src/third_party/PENF/scripts
               src/third_party/FACE/src/tests src/third_party/FACE/docs src/third_party/FACE/scripts
               src/third_party/BeFoR64/src/tests src/third_party/BeFoR64/docs src/third_party/BeFoR64/scripts
target       = src/my_program.f90
output       = my_program
```

```bash
fobis fetch     # the sources, into src/third_party
fobis build     # BARUCH's modules are compiled with your program
```

## With fpm

### Build from the sources

```bash
git clone https://github.com/szaghi/BARUCH && cd BARUCH
fpm build --profile release       # the library; fpm fetches the dependencies
fpm test                          # the test programs
fpm install --prefix ~/.local     # the library and its modules
```

### As an fpm dependency

In your project's `fpm.toml`:

```toml
[dependencies]
BARUCH = { git = "https://github.com/szaghi/BARUCH", branch = "main" }
```

`use baruch` in your sources; `fpm build` compiles BARUCH and its dependencies with your project.

## Check the install

The quick-start program reads a Markdown text and writes it as HTML:

<<< @/examples/snippets/hello.f90

Compiled against any of the installs above (here the FoBiS build of a clone), it prints:

```bash
gfortran -Ilib/gnu/static/mod hello.f90 lib/gnu/static/libbaruch.a -o hello && ./hello
```

<<< @/examples/output/hello.ansi{ansi}

From a clone, the tests and the conformance suite check the build itself, with the compiler of your choice:

```bash
fobis build --mode tests-gnu && bash scripts/run_tests.sh   # every test program: "N/N passed" on the last line
bash scripts/spec.sh commonmark                             # the last line: "commonmark: 652/652 passed (652 exact)"
fpm test                                                    # the test programs of fpm.toml, built by fpm
```

`bash scripts/spec.sh commonmark --mode tests-nvf` (or `tests-intel`) runs the conformance suite with another
compiler; [Conformance](/reference/conformance) has every suite and what it compares.
