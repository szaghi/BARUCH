#!/usr/bin/env bash
# What-if experiments: the gain a bottleneck bounds, measured on a patched scratch copy of the repository (plan
# szaghi/BARUCH#5, step 3.1; reference page docs/reference/performance-analysis.md#what-if). The library of the working
# tree is never touched (decision D5): each experiment is a patch, scripts/bench/experiments/NN-NAME.patch, applied to a
# copy of the repository made with `cp -r` (build/, .git/, .night/ and docs/node_modules left out).
#
# Usage: bash scripts/bench/experiment.sh COMMAND --dir DIR [OPTIONS]
#
# Commands
#   copy NAME [--patch FILE]  copy the repository into DIR/exp-NAME and apply FILE (patch -p1); NAME without a patch is
#                             a reference copy. An existing copy is left as it is (delete it to make it again).
#   spec NAME                 conformance of the copy: `scripts/spec.sh commonmark --mode tests-gnu` (the HTML of the 652
#                             examples) and `--roundtrip` (each example written back and parsed again), into
#                             DIR/exp-NAME/experiment/spec.txt.
#   count NAME                instructions: `scripts/profile.sh --tool callgrind` on each stage (load, parse, render,
#                             write of the generated document, and the streaming writer's report) with each --mode
#                             (default profile-gnu profile-nvf), the stages of one mode run at the same time; the totals
#                             into DIR/exp-NAME/experiment/count.tsv. Exact: the load of the machine does not move them.
#                             With --whole, each stage counted as the difference of two whole runs of the driver
#                             (`--repeat 2` minus `--repeat 1`, callgrind on the whole process), for a build whose stage
#                             procedures the compiler inlines into the driver (link-time optimisation: no symbol to
#                             collect inside); the totals into count.tsv the same way.
#   time ROUND NAME...        time: `scripts/bench.sh` in each copy in turn (the first, the reference, then each patched
#                             copy with `--compare` over the reference's results of this round), with each --mode
#                             (default tests-gnu tests-nvf), best of --repeat (5) on --cpu (4), the docs corpus frozen in
#                             DIR/docsroot; results and outputs into DIR/rounds/ROUND-NAME.tsv and .txt.
#   summary NAME REF [TREF]   the experiment's table (timed against TREF, default REF), scripts/bench/experiments/NAME.tsv (scripts/bench/experiment.py),
#                             and its bench.sh --compare outputs, NAME.bench.txt, from the copies of NAME and REF.
#
# Options
#   --dir DIR        the scratch directory of the copies (required).
#   --patch FILE     copy: the patch.
#   --mode MODE      count, time: a fobos mode (repeatable).
#   --cpu N          time: the logical CPU of every timed process (bench.sh --cpu).
#   --repeat N       time: the best of N (bench.sh --repeat).
#   --docs FILE      copy: the docs corpus to freeze in DIR/docsroot (default build/bench/corpus/docs.md).
#   --whole          count: the difference of two whole runs, not the stage's procedure (see count).
#   -h, --help       this text.
#
# Exit status: 0, 1 when a step fails, 2 on a usage error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'experiment.sh: %s\n' "$1" >&2; exit 2; }
fail() { printf 'experiment.sh: %s\n' "$1" >&2; exit 1; }

[[ $# -ge 1 ]] || { usage; exit 2; }
case "$1" in -h | --help ) usage; exit 0 ;; esac
command=$1; shift
dir=''; patchfile=''; modes=(); cpu=4; repeat=5; docs=build/bench/corpus/docs.md; names=(); whole=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir ) [[ $# -ge 2 ]] || die '--dir needs a directory'; dir=$2; shift 2 ;;
    --patch ) [[ $# -ge 2 && -f "$2" ]] || die '--patch needs a file'; patchfile=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift 2 ;;
    --mode ) [[ $# -ge 2 ]] || die '--mode needs a fobos mode'; modes+=("$2"); shift 2 ;;
    --cpu ) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die '--cpu needs a CPU number'; cpu=$2; shift 2 ;;
    --repeat ) [[ $# -ge 2 && "$2" =~ ^[1-9][0-9]*$ ]] || die '--repeat needs a positive number'; repeat=$2; shift 2 ;;
    --docs ) [[ $# -ge 2 && -f "$2" ]] || die '--docs needs a file'; docs=$2; shift 2 ;;
    --whole ) whole=1; shift ;;
    -h | --help ) usage; exit 0 ;;
    -* ) die "unknown option $1 (--help)" ;;
    * ) names+=("$1"); shift ;;
  esac
done
[[ -n "$dir" ]] || die '--dir is required'
mkdir -p "$dir" || die "cannot create $dir"
dir=$(cd "$dir" && pwd)
[[ "$dir" != "$root"* ]] || die '--dir must be outside the repository'

case "$command" in
  copy )
    [[ ${#names[@]} -eq 1 ]] || die 'copy takes one NAME'
    copy=$dir/exp-${names[0]}
    if [[ ! -d "$copy" ]]; then
      mkdir -p "$copy.part" || fail "cannot create $copy.part"
      for f in "$root"/* "$root"/.[!.]*; do
        case "$(basename "$f")" in build | .git | .night | docs ) continue ;; esac
        cp -r "$f" "$copy.part/" || fail "cannot copy $f"
      done
      mkdir -p "$copy.part/docs"
      for f in "$root"/docs/* "$root"/docs/.[!.]*; do
        case "$(basename "$f")" in node_modules ) continue ;; esac
        cp -r "$f" "$copy.part/docs/" || fail "cannot copy $f"
      done
      if [[ -n "$patchfile" ]]; then
        (cd "$copy.part" && patch -p1 --no-backup-if-mismatch < "$patchfile") > "$copy.part/patch.log" 2>&1 \
          || { cat "$copy.part/patch.log" >&2; fail "the patch $patchfile does not apply"; }
        cp "$patchfile" "$copy.part/experiment.patch"
      fi
      mv "$copy.part" "$copy" || fail "cannot rename $copy.part"
    fi
    if [[ ! -s "$dir/docsroot/frozen/docs/corpus.md" ]]; then
      mkdir -p "$dir/docsroot/frozen/docs" && cp "$docs" "$dir/docsroot/frozen/docs/corpus.md" \
        || fail "cannot freeze the docs corpus $docs"
    fi
    printf 'copy %s\n' "$copy"
    ;;
  spec )
    [[ ${#names[@]} -eq 1 ]] || die 'spec takes one NAME'
    copy=$dir/exp-${names[0]}
    [[ -d "$copy" ]] || die "no copy $copy (run copy first)"
    mkdir -p "$copy/experiment"
    ( cd "$copy" && bash scripts/spec.sh commonmark --mode tests-gnu > experiment/spec-html.log 2>&1 \
        && bash scripts/spec.sh commonmark --mode tests-gnu --no-build --roundtrip > experiment/spec-roundtrip.log 2>&1 ) \
      || fail "spec.sh failed in $copy (experiment/spec-*.log)"
    { grep -h '^commonmark: .* passed' "$copy/experiment/spec-html.log" | tail -1
      grep -h '^commonmark: .* round trip' "$copy/experiment/spec-roundtrip.log" | tail -1; } > "$copy/experiment/spec.txt"
    cat "$copy/experiment/spec.txt"
    ;;
  count )
    [[ ${#names[@]} -eq 1 ]] || die 'count takes one NAME'
    copy=$dir/exp-${names[0]}
    [[ -d "$copy" ]] || die "no copy $copy (run copy first)"
    [[ ${#modes[@]} -gt 0 ]] || modes=(profile-gnu profile-nvf)
    mkdir -p "$copy/experiment"
    : > "$copy/experiment/count.tsv.part"
    for mode in "${modes[@]}"; do
      ( cd "$copy" && fobis build --mode "$mode" > "experiment/build-$mode.log" 2>&1 ) || fail "--mode $mode does not build in $copy"
      if [[ $whole -eq 1 ]]; then
        # two whole runs per stage, --repeat 2 and --repeat 1: their difference is one repetition of the stage
        ( cd "$copy" && source scripts/bench/corpora.sh && make_corpora build/bench/corpus '' > /dev/null ) \
          || fail "the corpora cannot be made in $copy"
        drv=$copy/build/profile/$mode/baruch_bench
        report=$copy/build/profile/out/$mode-report.md
        mkdir -p "$copy/build/profile/out"
        "$drv" --repeat 1 --stage stream --sink file --stream "$report" > /dev/null || fail "the report cannot be written"
        pids=()
        for stage in load parse render write stream; do
          for n in 1 2; do
            if [[ "$stage" == stream ]]; then a=(--repeat "$n" --stage stream --sink file --stream "$report")
            else a=(--repeat "$n" --stage "$stage" "$copy/build/bench/corpus/generated.md"); fi
            valgrind --tool=callgrind "--callgrind-out-file=$copy/build/profile/out/whole-$mode-$stage-$n.out" \
              "$drv" "${a[@]}" > /dev/null 2> "$copy/experiment/count-$mode-$stage-$n.log" &
            pids+=($!)
          done
        done
        for p in "${pids[@]}"; do wait "$p" || fail "a whole run of --mode $mode failed in $copy"; done
        for stage in load parse render write stream; do
          t1=$(sed -n 's/^\(summary\|totals\): *\([0-9]*\).*/\2/p' "$copy/build/profile/out/whole-$mode-$stage-1.out" | tail -1)
          t2=$(sed -n 's/^\(summary\|totals\): *\([0-9]*\).*/\2/p' "$copy/build/profile/out/whole-$mode-$stage-2.out" | tail -1)
          if [[ "$stage" == stream ]]; then c=report; b=$(wc -c < "$report"); else c=generated; b=$(wc -c < "$copy/build/bench/corpus/generated.md"); fi
          printf '%s\t%s\t%s\t%s\t%s\n' "$mode" "$c" "$stage" "$((t2 - t1))" "$b" >> "$copy/experiment/count.tsv.part"
        done
        continue
      fi
      pids=()
      for stage in load parse render write stream; do
        args=(--mode "$mode" --stage "$stage" --no-build)
        [[ "$stage" == stream ]] || args+=(--corpus generated)
        ( cd "$copy" && bash scripts/profile.sh "${args[@]}" > "experiment/count-$mode-$stage.log" 2>&1 ) &
        pids+=($!)
      done
      for p in "${pids[@]}"; do wait "$p" || fail "a profile.sh run of --mode $mode failed in $copy (experiment/count-*.log)"; done
      for stage in load parse render write stream; do
        awk -v m="$mode" -v s="$stage" '$1 == "total" && $2 == "callgrind" {
            b = $0; sub(/.*\(/, "", b); sub(/ bytes\).*/, "", b); printf "%s\t%s\t%s\t%s\t%s\n", m, $4, s, $6, b }' \
          "$copy/experiment/count-$mode-$stage.log" >> "$copy/experiment/count.tsv.part"
      done
    done
    mv "$copy/experiment/count.tsv.part" "$copy/experiment/count.tsv"
    cat "$copy/experiment/count.tsv"
    ;;
  time )
    [[ ${#names[@]} -ge 2 ]] || die 'time takes ROUND and at least one NAME (the reference first)'
    round=${names[0]}; names=("${names[@]:1}")
    [[ ${#modes[@]} -gt 0 ]] || modes=(tests-gnu tests-nvf)
    [[ -s "$dir/docsroot/frozen/docs/corpus.md" ]] || die "no frozen docs corpus in $dir/docsroot (run copy first)"
    mkdir -p "$dir/rounds"
    margs=(); for m in "${modes[@]}"; do margs+=(--mode "$m"); done
    ref=''
    for name in "${names[@]}"; do
      copy=$dir/exp-$name
      [[ -d "$copy" ]] || die "no copy $copy (run copy first)"
      args=("${margs[@]}" --docs "$dir/docsroot" --repeat "$repeat" --cpu "$cpu")
      [[ -z "$ref" ]] || args+=(--compare "$dir/rounds/$round-$ref.tsv")
      ( cd "$copy" && bash scripts/bench.sh "${args[@]}" ) > "$dir/rounds/$round-$name.txt" 2>&1 \
        || fail "bench.sh failed in $copy ($dir/rounds/$round-$name.txt)"
      cp "$copy/build/bench/results-full.tsv" "$dir/rounds/$round-$name.tsv" || fail "no results in $copy"
      [[ -n "$ref" ]] || ref=$name
      printf 'round %s %s done\n' "$round" "$name"
    done
    ;;
  summary )
    [[ ${#names[@]} -eq 2 || ${#names[@]} -eq 3 ]] || die 'summary takes NAME, REF and the timing reference (default REF)'
    [[ ${#names[@]} -eq 3 ]] && tref=${names[2]} || tref=${names[1]}
    python3 -I scripts/bench/experiment.py --dir "$dir" --name "${names[0]}" --ref "${names[1]}" --time-ref "$tref" \
      --out "scripts/bench/experiments/${names[0]}.tsv" --bench-out "scripts/bench/experiments/${names[0]}.bench.txt" || exit 1
    ;;
  * ) die "unknown command $command (--help)" ;;
esac
