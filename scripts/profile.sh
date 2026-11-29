#!/usr/bin/env bash
# Profile one stage of BARUCH on one corpus with one compiler, and summarise it (plan szaghi/BARUCH#5; reference page
# docs/reference/performance-analysis.md).
#
# Usage: bash scripts/profile.sh --mode MODE --corpus CORPUS --stage STAGE [OPTIONS]
#
# Options
#   --mode MODE      profile-gnu, profile-nvf or profile-intel: the fobos mode that builds the benchmark driver
#                    (src/tests/bench/baruch_bench.F90) with its compiler's release flags and debug information into
#                    build/profile/MODE/.
#   --corpus CORPUS  spec, generated, docs (needs --docs), as scripts/bench.sh makes them, or the path of a file
#                    (not with the stage stream, whose input is the driver's report).
#   --stage STAGE    load, parse, render, write, stream or all: what is collected (see below).
#   --tool TOOL      callgrind (default).
#   --extension NAME register a built-in extension in the driver (repeatable), by the names of baruch_bench.
#   --docs ROOT      make the docs corpus from ROOT/*/docs, as scripts/bench.sh --docs does.
#   --exclude NAME   leave the repository ROOT/NAME out of the docs corpus (repeatable).
#   --top K          functions listed before "other" in the summary (default 40).
#   --save           also store the summary as scripts/bench/profiles/DATE-COMPILER-CORPUS-STAGE.tsv (DATE-2, DATE-3...
#                    when the name is taken: a summary is never overwritten).
#   --no-build       use the driver already built in build/profile/MODE/.
#   -h, --help       this text.
#
# The driver runs the stage once (--stage STAGE --repeat 1, after the stage's untimed setup) under valgrind. Each
# stage is one procedure, and the collection runs only inside it (callgrind --toggle-collect, with
# --collect-atstart=no): load, `markdown_document%load` of the bytes in memory (sanitising, line index); parse,
# `markdown_options%parse` (bytes indexed to tree: the benchmark's parse column is load + parse); render,
# `render_html` into a `character`; write, `write_markdown` into a `character`; stream, the driver's
# `write_report` (src/tests/bench/baruch_bench_report.F90: the streaming writer writing its 10 MB report into a
# file, build/profile/out/MODE-report.md, the content made beforehand). all runs the whole driver (--repeat 1) and
# collects all of it, the start of the process and the read of the file included. The procedure's symbol depends
# on the compiler, hence a map per mode, checked against the driver with nm before the run.
#
# Outputs: the raw profile build/profile/out/MODE-CORPUS-STAGE.TOOL.out and its valgrind log (.log), the summary
# build/profile/summaries/COMPILER-CORPUS-STAGE.tsv (scripts/profile/summarise.py: the top functions by exclusive
# instructions, inclusive instructions, calls, all three per input byte). The last line printed is the collected
# total: `total TOOL MODE CORPUS STAGE N EVENT`. Exit status: 0, 1 when the run or the summary fails, 2 on a usage or
# build error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'profile.sh: %s\n' "$1" >&2; exit 2; }

mode=''
corpus=''
stage=''
tool=callgrind
extensions=()
docs=''
excludes=()
top=40
save=0
build=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode ) [[ $# -ge 2 ]] || die '--mode needs a fobos mode'; mode=$2; shift 2 ;;
    --corpus ) [[ $# -ge 2 ]] || die '--corpus needs a name or a file'; corpus=$2; shift 2 ;;
    --stage ) [[ $# -ge 2 ]] || die '--stage needs a stage'; stage=$2; shift 2 ;;
    --tool ) [[ $# -ge 2 ]] || die '--tool needs a tool'; tool=$2; shift 2 ;;
    --extension ) [[ $# -ge 2 ]] || die '--extension needs a name'; extensions+=("$2"); shift 2 ;;
    --docs ) [[ $# -ge 2 ]] || die '--docs needs a directory'; docs=$2; shift 2 ;;
    --exclude ) [[ $# -ge 2 ]] || die '--exclude needs a name'; excludes+=("$2"); shift 2 ;;
    --top ) [[ $# -ge 2 && "$2" =~ ^[1-9][0-9]*$ ]] || die '--top needs a positive number'; top=$2; shift 2 ;;
    --save ) save=1; shift ;;
    --no-build ) build=0; shift ;;
    -h | --help ) usage; exit 0 ;;
    * ) die "unknown argument $1 (--help)" ;;
  esac
done
[[ -n "$mode" && -n "$stage" ]] || die '--mode and --stage are required (--help)'
if [[ "$stage" == stream ]]; then
  [[ -z "$corpus" ]] || die 'the stage stream takes no --corpus (its input is the driver'"'"'s report)'
else
  [[ -n "$corpus" ]] || die "the stage $stage needs --corpus (--help)"
fi
case "$mode" in
  profile-gnu ) compiler=gfortran ;;
  profile-nvf ) compiler=nvfortran ;;
  profile-intel ) compiler=ifx ;;
  * ) die "unknown mode $mode (profile-gnu, profile-nvf, profile-intel)" ;;
esac
case "$tool" in
  callgrind ) ;;
  * ) die "unknown tool $tool (callgrind)" ;;
esac

# the procedure of each stage, by compiler: gfortran __MODULE_MOD_PROC, nvfortran MODULE_PROC_, ifx MODULE_MP_PROC_
symbol() { # symbol MODULE PROCEDURE
  case "$compiler" in
    gfortran ) printf '__%s_MOD_%s' "$1" "$2" ;;
    nvfortran ) printf '%s_%s_' "$1" "$2" ;;
    ifx ) printf '%s_MP_%s_' "$1" "$2" ;;
  esac
}
case "$stage" in
  load ) toggle=$(symbol baruch_document load_character) ;;
  parse ) toggle=$(symbol baruch_options parse) ;;
  render ) toggle=$(symbol baruch_options render_html_character) ;;
  write ) toggle=$(symbol baruch_options write_markdown_character) ;;
  stream ) toggle=$(symbol baruch_bench_report write_report) ;;
  all ) toggle='' ;;
  * ) die "unknown stage $stage (load, parse, render, write, stream, all)" ;;
esac

# the corpus
if [[ "$stage" == stream ]]; then
  file=build/profile/out/$mode-report.md
  name=report
elif [[ -f "$corpus" ]]; then
  file=$corpus
  name=$(basename "$corpus"); name=${name%.*}
else
  case "$corpus" in
    spec | generated ) ;;
    docs ) [[ -n "$docs" || -f build/bench/corpus/docs.md ]] || die 'the docs corpus needs --docs ROOT' ;;
    * ) die "unknown corpus $corpus (spec, generated, docs, or a file)" ;;
  esac
  # shellcheck source=bench/corpora.sh
  source scripts/bench/corpora.sh
  if [[ "$corpus" != docs || -n "$docs" ]]; then
    make_corpora build/bench/corpus "$docs" "${excludes[@]}" > /dev/null || die 'the corpora cannot be made'
  fi
  file=build/bench/corpus/$corpus.md
  name=$corpus
fi
if [[ "$stage" != stream ]]; then
  bytes=$(wc -c < "$file")
  [[ $bytes -gt 0 ]] || die "$file is empty"
fi

# the driver
driver=build/profile/$mode/baruch_bench
if [[ $build -eq 1 ]]; then
  log=$(fobis build --mode "$mode" 2>&1) || { printf '%s\n' "$log" >&2; die "the driver does not build with --mode $mode"; }
fi
[[ -x "$driver" ]] || die "no driver $driver"
if [[ -n "$toggle" ]]; then
  nm "$driver" | grep " [Tt] $toggle\$" > /dev/null || die "the stage $stage has no symbol $toggle in $driver"
fi

# the run
out=build/profile/out
sums=build/profile/summaries
mkdir -p "$out" "$sums" || die 'cannot create build/profile'
stem=$mode-$name-$stage
raw=$out/$stem.$tool.out
args=(--repeat 1)
for e in "${extensions[@]}"; do args+=(--extension "$e"); done
case "$stage" in
  all ) args+=("$file") ;;
  stream ) args+=(--stage stream --stream "$file") ;;
  * ) args+=(--stage "$stage" "$file") ;;
esac
case "$tool" in
  callgrind )
    vg=(--tool=callgrind "--callgrind-out-file=$raw")
    if [[ -n "$toggle" ]]; then vg+=(--collect-atstart=no "--toggle-collect=$toggle"); fi ;;
esac
valgrind "${vg[@]}" "$driver" "${args[@]}" > "$out/$stem.stdout" 2> "$out/$stem.log" || {
  tail -5 "$out/$stem.log" >&2; printf 'profile.sh: the run failed (%s)\n' "$out/$stem.log" >&2; exit 1; }
if [[ "$stage" == stream ]]; then
  bytes=$(wc -c < "$file")
  [[ $bytes -gt 0 ]] || { printf 'profile.sh: the report %s is empty\n' "$file" >&2; exit 1; }
fi

# the summary
version=$(case "$compiler" in gfortran ) gfortran --version | head -1 ;; nvfortran ) nvfortran --version | sed -n 2p ;;
                              ifx ) ifx --version | head -1 ;; esac)
summary=$sums/$compiler-$name-$stage.tsv
python3 -I scripts/profile/summarise.py --tool "$tool" --bytes "$bytes" --top "$top" \
  --meta "mode=$mode ($version)" \
  --meta "corpus=$name, $bytes bytes, sha256 $(sha256sum "$file" | cut -c1-16)" \
  --meta "stage=$stage${toggle:+ (collected inside $toggle)}" \
  --meta "extensions=${extensions[*]:-none}" \
  --meta "runtime=$(ldd "$driver" | awk '/libgfortran|libnvf|libifcore|libimf/ {print $3}' | paste -sd' ' -)" \
  --meta "valgrind=$(valgrind --version)" \
  "$raw" "$summary" || exit 1
if [[ $save -eq 1 ]]; then
  mkdir -p scripts/bench/profiles || die 'cannot create scripts/bench/profiles'
  base=scripts/bench/profiles/$(date +%F)-$compiler-$name-$stage
  n=1; keep=$base
  while [[ -e "$keep.tsv" ]]; do n=$((n + 1)); keep=$base-$n; done
  cp "$summary" "$keep.tsv" || die "cannot write $keep.tsv"
  printf 'saved %s.tsv\n' "$keep"
fi
total=$(sed -n 's/^# total: \([0-9]*\) \([A-Za-z0-9]*\) collected.*/\1 \2/p' "$summary")
printf 'total %s %s %s %s %s\n' "$tool" "$mode" "$name" "$stage" "$total"
