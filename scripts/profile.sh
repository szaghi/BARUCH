#!/usr/bin/env bash
# Profile one stage of BARUCH on one corpus with one compiler, and summarise it (plan szaghi/BARUCH#5; reference page
# docs/reference/performance-analysis.md).
#
# Usage: bash scripts/profile.sh --mode MODE --corpus CORPUS --stage STAGE [OPTIONS]
#        bash scripts/profile.sh --cmark CMARK --corpus CORPUS --stage parse|render|write [--tool callgrind|dhat] [OPTIONS]
#        bash scripts/profile.sh --match --corpus CORPUS --stage STAGE [--save] [--date DATE]
#        bash scripts/profile.sh --all --mode MODE [--docs ROOT] [--no-build]
#
# Options
#   --mode MODE      profile-gnu, profile-nvf or profile-intel: the fobos mode that builds the benchmark driver
#                    (src/tests/bench/baruch_bench.F90) with its compiler's release flags and debug information into
#                    build/profile/MODE/.
#   --corpus CORPUS  spec, generated, docs (needs --docs), as scripts/bench.sh makes them, generated-NMB (the
#                    generated document cut at N MB, N = 0.1, 1, 10..., as bench.sh --sizes makes it: generated-10MB
#                    is generated), or the path of a file (not with the stage stream, whose input is the driver's
#                    report).
#   --stage STAGE    load, parse, render, write, stream or all: what is collected (see below).
#   --tool TOOL      callgrind (default), cachegrind, dhat, massif, nsys, vtune, phases, callers or tree (see below).
#   --repeat N       repetitions of the stage under a sampling profiler, nsys or vtune (default 10).
#   --sink SINK      stream: write the report into its file (file, default) or into /dev/null (null: the summary's
#                    corpus is report+null).
#   --extension NAME register a built-in extension in the driver (repeatable), by the names of baruch_bench.
#   --docs ROOT      make the docs corpus from ROOT/*/docs, as scripts/bench.sh --docs does.
#   --exclude NAME   leave the repository ROOT/NAME out of the docs corpus (repeatable).
#   --top K          functions listed before "other" in the summary (default 40).
#   --depth D        phases, tree: the chain of callers kept for each function (callgrind --separate-callers, default
#                    40).
#   --save           also store the summary as scripts/bench/profiles/DATE-COMPILER-CORPUS-STAGE[-TOOL].tsv, or DATE-N
#                    with N one more than the latest of that DATE (DATE-2, DATE-3...: never a free number below it).
#                    The summaries of a name rank by date, then by N (scripts/docs_perf_figures.py and --all take the
#                    last one), so a new summary ranks after every one saved before it; a summary is never
#                    overwritten, by a parallel run either (the file is created exclusively, or the next N is taken).
#   --date DATE      the date in the name of a saved summary (default today: a sweep crossing midnight keeps one). A
#                    DATE before that of the latest summary of the same name is refused before the run (exit 2): the
#                    summary would rank below an older one.
#   --no-build       use the driver already built in build/profile/MODE/.
#   --cmark CMARK    profile cmark instead of BARUCH (the summary's compiler is cmark): CMARK is its executable, built
#                    with -O2 -g (the stages: parse = cmark_parser_feed and cmark_parser_finish, which its command line
#                    calls in place of cmark_parse_document, of `cmark --unsafe FILE`; render = cmark_render_html of the
#                    same run; write = cmark_render_commonmark of `cmark --to commonmark FILE`). Tools callgrind and
#                    dhat (one run, the blocks allocated with the stage's functions on their stack: --num-callers=50).
#   --match          no run: match the procedures of the stage built by the three compilers (summarise.py --tool
#                    match on the raw outputs of --tool callers of profile-gnu, profile-nvf and profile-intel, run
#                    before), into build/profile/summaries/match-CORPUS-STAGE.tsv (saved as DATE-match-...).
#   --all            the documented sweep (plan szaghi/BARUCH#5, G3): callgrind on every stage (load, parse, render,
#                    write) of spec, generated and docs, and the streaming writer, with --mode, four runs at a time;
#                    each total compared with the committed summary it reproduces (scripts/bench/profiles/, the latest
#                    DATE-COMPILER-CORPUS-STAGE.tsv, chosen before the runs), with the ratio of the two: `same`,
#                    `DIFFERS, slower` or `DIFFERS, faster` (exit 1), or `other corpus` when the input's SHA-256 is
#                    not the summary's (the docs corpus is made from repositories that change: the committed
#                    summaries read build/bench/corpus/docs.md of sha256 5d648f0c). With --save, each summary is also
#                    saved (as --save does), and still compared with the latest one saved before the sweep, never
#                    with itself.
#   -h, --help       this text.
#
# The driver runs the stage once (--stage STAGE --repeat 1, after the stage's untimed setup) under valgrind. Each
# stage is one procedure, and the collection runs only inside it (callgrind --dump-before and --dump-after on it: the
# counters zeroed when it is entered, the dump written when it returns, its calls counted inside it alone): load, `markdown_document%load` of the bytes in memory (sanitising, line index); parse,
# `markdown_options%parse` (bytes indexed to tree: the benchmark's parse column is load + parse); render,
# `render_html` into a `character`; write, `write_markdown` into a `character`; stream, the driver's
# `write_report` (src/tests/bench/baruch_bench_report.F90: the streaming writer writing its 10 MB report into a
# file, build/profile/out/MODE-report.md, the content made beforehand). all runs the whole driver (--repeat 1) and
# collects all of it, the start of the process and the read of the file included. The procedure's symbol depends
# on the compiler, hence a map per mode, checked against the driver with nm before the run.
#
# The tools (scripts/profile/summarise.py says what each summary holds):
#   callgrind   instructions and calls by function, collected inside the stage's procedure (exact counts).
#   cachegrind  the same run with cachegrind's cache and branch simulation (callgrind --cache-sim=yes
#               --branch-sim=yes: the simulator of cachegrind, which callgrind can restrict to the procedure):
#               D1 and LL misses, mispredicted branches, by function.
#   dhat        heap blocks and bytes allocated, by allocation site; DHAT cannot be restricted to a procedure, so
#               the stage runs once and twice, and the summary is the difference (one repetition, setup excluded).
#   massif      the heap peak of the run (setup included: a tree being rendered is on the heap) and its sites.
#   nsys        CPU sampling (nsys profile --sample=cpu, user mode) of the stage repeated N times, exported to SQLite;
#               the samples with the stage's procedure on their stack count. Wall-time attribution.
#   vtune       VTune hotspots, user-mode sampling (-knob sampling-mode=sw), the stage repeated N times. It needs
#               ptrace (kernel.yama.ptrace_scope = 0); where it cannot start, use nsys.
#   phases      callgrind with --separate-callers=D: the stage's instructions attributed to its phases (the roots of
#               each phase, by stage, are listed below in `phases_of`), the innermost root on a function's chain of
#               callers taking its instructions; with the groups (validation, accessors, the compiler's runtime, libc,
#               the allocator, the copies: exclusive instructions, whatever the phase) and the counts of calls the
#               stage names (the output buffer's reallocations). Exact, like callgrind.
#   tree        the run of phases (callgrind --separate-callers=D): the stage's call tree from its procedure, the
#               nodes of at least 0.5 % of the stage to 12 levels, each with its inclusive instructions (exact): the
#               data of the icicle charts of the performance analysis.
#   callers     callgrind's call graph: each function of the compiled code (the library, its dependencies, the
#               driver) with the inclusive instructions of the runtime and libc functions it calls, and its calls of
#               the allocation and copy entry points (the runtime map below): who pays for the allocator and the
#               copies, and the cost per call that scripts/profile/summarise.py --match compares across compilers.
#
# Outputs: the raw profile build/profile/out/MODE-CORPUS-STAGE.TOOL.out (dhat: and .dhat-1.out, the run once; nsys:
# and the .nsys-rep; vtune: the result directory .vtune) with its log (.TOOL.log) and the driver's output
# (.TOOL.stdout), the summary build/profile/summaries/COMPILER-CORPUS-STAGE.tsv for callgrind (D3),
# COMPILER-CORPUS-STAGE-TOOL.tsv for the others. A run writes all of them into a directory of its own
# (build/profile/out/.run-*, removed at its end) and moves them to these names when it is complete, so that runs in
# parallel never write into the same file (the last one to finish leaves its outputs). Two things are shared, one
# run at a time: the driver's build, and the report of the stage stream, build/profile/out/MODE-report.md (its path is
# part of what is measured: the runs of the stage wait for each other). The last line printed is the summary's total: `total TOOL MODE CORPUS STAGE ...`. Exit status: 0, 1 when
# the run or the summary fails, 2 on a usage or build error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'profile.sh: %s\n' "$1" >&2; exit 2; }
build_driver() { # build_driver MODE : fobis build, one run at a time (parallel runs share the build directory)
  local log
  mkdir -p build/profile || die 'cannot create build/profile'
  log=$( { if command -v flock > /dev/null; then flock 9; fi; fobis build --mode "$1" 2>&1; } 9> "build/profile/.build-$1.lock" ) \
    || { printf '%s\n' "$log" >&2; die "the driver does not build with --mode $1"; }
}
# the summaries saved under scripts/bench/profiles rank by date, then by N (DATE-LABEL.tsv is N = 1, DATE-LABEL-N.tsv),
# as scripts/docs_perf_figures.py and --all read them
latest_saved() { # latest_saved LABEL : "DATE N" of the latest summary saved as LABEL, nothing when there is none
  local f b d rest n best_d='' best_n=0
  for f in scripts/bench/profiles/????-??-??-"$1"*.tsv; do
    [[ -e "$f" ]] || continue
    b=${f##*/}; d=${b:0:10}; rest=${b:11}; rest=${rest%.tsv}
    [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
    if [[ "$rest" == "$1" ]]; then n=1
    elif [[ "${rest:0:${#1}+1}" == "$1-" && "${rest:${#1}+1}" =~ ^[0-9]+$ ]]; then n=$((10#${rest:${#1}+1}))
    else continue; fi  # another label sharing the prefix (LABEL-TOOL)
    if [[ "$d" > "$best_d" || ( "$d" == "$best_d" && $n -gt $best_n ) ]]; then best_d=$d; best_n=$n; fi
  done
  [[ -z "$best_d" ]] || printf '%s %s\n' "$best_d" "$best_n"
}
check_date() { # check_date LABEL : refuse a --date before that of the latest summary saved as LABEL
  local d n
  read -r d n <<< "$(latest_saved "$1")"
  [[ -z "$d" || ! "$day" < "$d" ]] || die "--date $day is before the latest saved $1 ($d): it would rank below it"
}
save_summary() { # save_summary SUMMARY LABEL : SUMMARY saved as the latest of LABEL, never overwriting one
  local d n keep
  mkdir -p scripts/bench/profiles || die 'cannot create scripts/bench/profiles'
  while :; do
    read -r d n <<< "$(latest_saved "$2")"
    if [[ -z "$d" || "$day" > "$d" ]]; then n=1
    elif [[ "$day" == "$d" ]]; then n=$((n + 1))
    else die "--date $day is before the latest saved $2 ($d): it would rank below it"; fi
    keep=scripts/bench/profiles/$day-$2
    [[ $n -eq 1 ]] || keep+=-$n
    # created exclusively: a parallel run saving the same label first makes this one take the next N
    if ( set -o noclobber; cat "$1" > "$keep.tsv" ) 2> /dev/null; then break; fi
    [[ -e "$keep.tsv" ]] || die "cannot write $keep.tsv"
  done
  printf 'saved %s\n' "$keep.tsv"
}

mode=''
cmark=''
match=0
all=0
corpus=''
stage=''
tool=callgrind
extensions=()
docs=''
excludes=()
top=40
depth=40
repeat=10
sink=file
save=0
day=$(date +%F)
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
    --depth ) [[ $# -ge 2 && "$2" =~ ^[1-9][0-9]*$ ]] || die '--depth needs a positive number'; depth=$2; shift 2 ;;
    --repeat ) [[ $# -ge 2 && "$2" =~ ^[1-9][0-9]*$ ]] || die '--repeat needs a positive number'; repeat=$2; shift 2 ;;
    --save ) save=1; shift ;;
    --sink ) [[ $# -ge 2 && ( "$2" == file || "$2" == null ) ]] || die '--sink needs file or null'; sink=$2; shift 2 ;;
    --date ) [[ $# -ge 2 && "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die '--date needs YYYY-MM-DD'; day=$2; shift 2 ;;
    --no-build ) build=0; shift ;;
    --cmark ) [[ $# -ge 2 && -x "$2" ]] || die '--cmark needs the cmark executable'; cmark=$2; shift 2 ;;
    --match ) match=1; shift ;;
    --all ) all=1; shift ;;
    -h | --help ) usage; exit 0 ;;
    * ) die "unknown argument $1 (--help)" ;;
  esac
done
if [[ $all -eq 1 ]]; then
  # the documented sweep: every stage of every corpus with one mode, totals against the committed summaries
  [[ -n "$mode" && -z "$stage" && -z "$corpus" ]] || die '--all takes --mode and no --stage or --corpus'
  case "$mode" in profile-gnu ) compiler=gfortran ;; profile-nvf ) compiler=nvfortran ;; profile-intel ) compiler=ifx ;;
                  * ) die "unknown mode $mode" ;; esac
  [[ $build -eq 0 ]] || build_driver "$mode"
  # the corpora once, before the parallel runs (docs: --docs ROOT, or the corpus already in build/bench/corpus)
  source scripts/bench/corpora.sh
  make_corpora build/bench/corpus "$docs" "${excludes[@]}" > /dev/null || die 'the corpora cannot be made'
  [[ -s build/bench/corpus/docs.md ]] || die 'no docs corpus: --docs ROOT, or build/bench/corpus/docs.md'
  mkdir -p build/profile/all || die 'cannot create build/profile/all'
  runs=()
  for c in spec generated docs; do for s in load parse render write; do runs+=("$c $s"); done; done
  runs+=("- stream")
  # the summary each run is compared with, chosen before any run: with --save each run saves its own summary as the
  # latest of its name, and a lookup made after the runs would find it (every total the same as itself)
  prevs=()
  for r in "${runs[@]}"; do
    read -r c s <<< "$r"
    name=$c; [[ "$c" == - ]] && name=report
    read -r d n <<< "$(latest_saved "$compiler-$name-$s")"
    if [[ -z "$d" ]]; then prevs+=('')
    elif [[ $n -eq 1 ]]; then prevs+=("scripts/bench/profiles/$d-$compiler-$name-$s.tsv")
    else prevs+=("scripts/bench/profiles/$d-$compiler-$name-$s-$n.tsv"); fi
  done
  status=0
  for ((i = 0; i < ${#runs[@]}; i += 4)); do
    pids=()
    for r in "${runs[@]:i:4}"; do
      read -r c s <<< "$r"
      args=(--mode "$mode" --stage "$s" --no-build)
      [[ "$c" == - ]] || args+=(--corpus "$c")
      [[ $save -eq 1 ]] && args+=(--save --date "$day")
      bash "${BASH_SOURCE[0]}" "${args[@]}" > "build/profile/all/$mode-$c-$s.log" 2>&1 &
      pids+=($!)
    done
    for p in "${pids[@]}"; do wait "$p" || status=1; done
  done
  printf '%-10s %-6s %15s %15s %8s  %s\n' corpus stage collected committed ratio result
  for ((i = 0; i < ${#runs[@]}; i++)); do
    read -r c s <<< "${runs[i]}"
    name=$c; [[ "$c" == - ]] && name=report
    got=$(awk '$1 == "total" { print $6 }' "build/profile/all/$mode-$c-$s.log")
    sum=${prevs[i]}
    committed='-'; ratio='-'
    if [[ -z "$got" ]]; then result='FAILED (see build/profile/all/)'; status=1
    elif [[ -z "$sum" ]]; then result='no committed summary'; status=1
    else
      committed=$(sed -n 's/^# total: \([0-9]*\) .*/\1/p' "$sum")
      want=$(sed -n 's/^# corpus: .*sha256 \([0-9a-f]*\).*/\1/p' "$sum")
      file=build/bench/corpus/$name.md; [[ "$name" == report ]] && file=build/profile/out/$mode-report.md
      have=$(sha256sum "$file" | cut -c1-16)
      ratio=$(awk -v a="$got" -v b="$committed" 'BEGIN { printf "%.4f", a / b }')
      if [[ "$have" != "$want" ]]; then result="other corpus ($have, summary $want)"
      elif [[ "$got" == "$committed" ]]; then result="same ($(basename "$sum"))"
      elif [[ "$got" -gt "$committed" ]]; then result="DIFFERS, slower ($(basename "$sum"))"; status=1
      else result="DIFFERS, faster ($(basename "$sum"))"; status=1; fi
    fi
    printf '%-10s %-6s %15s %15s %8s  %s\n' "$name" "$s" "${got:--}" "$committed" "$ratio" "$result"
  done
  exit $status
fi
[[ -n "$stage" ]] || die '--stage is required (--help)'
[[ -n "$mode" || -n "$cmark" || $match -eq 1 ]] || die '--mode, --cmark or --match is required (--help)'
if [[ -n "$cmark" ]]; then
  [[ -z "$mode" ]] || die '--cmark profiles cmark: no --mode'
  case "$stage" in parse | render | write ) ;; * ) die "cmark has the stages parse, render and write, not $stage" ;; esac
  case "$tool" in callgrind | dhat ) ;; * ) die "cmark is profiled with callgrind or dhat, not $tool" ;; esac
  mode=cmark
fi
[[ $match -eq 0 || ( -z "$cmark" && "$stage" != all ) ]] || die '--match takes a BARUCH stage, not all, no --cmark'
if [[ "$stage" == stream ]]; then
  [[ -z "$corpus" ]] || die 'the stage stream takes no --corpus (its input is the driver'"'"'s report)'
else
  [[ -n "$corpus" ]] || die "the stage $stage needs --corpus (--help)"
fi
case "$mode" in
  '' ) compiler=match ;;
  cmark ) compiler=cmark ;;
  profile-gnu ) compiler=gfortran ;;
  profile-nvf ) compiler=nvfortran ;;
  profile-intel ) compiler=ifx ;;
  * ) die "unknown mode $mode (profile-gnu, profile-nvf, profile-intel)" ;;
esac
case "$tool" in
  callgrind | cachegrind | dhat | massif | nsys | vtune | phases | callers | tree ) ;;
  * ) die "unknown tool $tool (callgrind, cachegrind, dhat, massif, nsys, vtune, phases, callers, tree)" ;;
esac

# the procedure of each stage, by compiler: gfortran __MODULE_MOD_PROC, nvfortran MODULE_PROC_, ifx MODULE_MP_PROC_
symbol() { # symbol MODULE PROCEDURE
  case "$compiler" in
    gfortran ) printf '__%s_MOD_%s' "$1" "$2" ;;
    nvfortran ) printf '%s_%s_' "$1" "$2" ;;
    ifx ) printf '%s_MP_%s_' "$1" "$2" ;;
  esac
}
toggles=()  # more procedures toggling the collection, after $toggle
case "$stage" in
  load ) toggle=$(symbol baruch_document load_character) ;;
  parse ) toggle=$(symbol baruch_options parse) ;;
  render ) toggle=$(symbol baruch_options render_html_character) ;;
  write ) toggle=$(symbol baruch_options write_markdown_character) ;;
  stream ) toggle=$(symbol baruch_bench_report write_report) ;;
  all ) toggle='' ;;
  * ) die "unknown stage $stage (load, parse, render, write, stream, all)" ;;
esac
if [[ "$compiler" == cmark ]]; then
  case "$stage" in
    parse ) toggle=cmark_parser_feed; toggles=(cmark_parser_finish) ;;
    render ) toggle=cmark_render_html ;;
    write ) toggle=cmark_render_commonmark ;;
  esac
fi
[[ ( "$tool" != phases && "$tool" != tree ) || "$stage" != all ]] || die "the tool $tool needs a stage (not all)"

# the phases of a stage (--tool phases): LABEL=REGEX of the root procedures, by compiler through `symbol`
alt() { # alt MODULE PROCEDURE... : the symbols of the procedures, as one alternation
  local m=$1 p out=''
  shift
  # gfortran's clones of a procedure (PROC.part.0, PROC.constprop.0, PROC.isra.0) are the procedure
  for p in "$@"; do out+="${out:+|}$(symbol "$m" "$p")"; done
  [[ "$compiler" == gfortran ]] && out="($out)(\.\w+)*"
  printf '(%s)' "$out"
}
# the allocation entry points the compiled code calls: an allocation counted once, not again inside its wrapper
case "$compiler" in
  gfortran ) alloc_rx='(malloc|realloc|calloc)' ;;
  nvfortran ) alloc_rx='(pgf90_alloc([0-9]\S*)?|pgf90_auto_alloc\S*|malloc|realloc)' ;;
  ifx ) alloc_rx='(for_alloc\S*|for_realloc\S*|_mm_malloc|malloc|realloc)' ;;
esac
# the entry points of the copies the compiled code calls, by compiler (--tool callers)
case "$compiler" in
  gfortran ) copy_rx='((__)?mem(cpy|move)\S*)' ;;
  nvfortran ) copy_rx='(pgf90_str_copy\S*|__c_mcopy\S*|(__)?mem(cpy|move)\S*)' ;;
  ifx ) copy_rx='(for_cpystr\S*|_intel_fast_mem(cpy|move)\S*|__intel_\S*mem(cpy|move)\S*|(__)?mem(cpy|move)\S*)' ;;
esac
nested() { # nested MODULE HOST PROCEDURE : the symbol of an internal procedure, by compiler
  case "$compiler" in
    gfortran ) printf '(%s\\.[0-9]+)' "$3" ;;
    nvfortran ) printf '(%s_%s_%s)' "$1" "$2" "$3" ;;
    ifx ) printf '(%s%s_MP_%s_)' "$1" "$2" "$3" ;;
  esac
}
# the extensions' procedures (built-in ones, the driver's noop, the interface's defaults): a phase of their own
ext_mods=('baruch_ext_[a-z0-9_]+' baruch_bench_noop baruch_extension)
hook_rx() { # hook_rx HOOK : the symbols of a hook's implementations ("PREFIX_HOOK" in an extension's module, or HOOK)
  local m out=''
  for m in "${ext_mods[@]}"; do out+="${out:+|}$(alt "$m" "([a-z0-9_]+_)?$1")"; done
  printf '(%s)' "$out"
}
ext_rx=$(for m in "${ext_mods[@]}"; do printf '%s|' "$(alt "$m" '[a-z0-9_]+')"; done)
ext_rx="(${ext_rx%|})"
phases_of() { # the --phase, --group and --count options of summarise.py for the stage
  local -a o=()
  case "$stage" in
    load )
      o+=(--phase "sanitize=$(alt baruch_input sanitize)" --phase "index_lines=$(alt baruch_input index_lines)"
          --phase "store=$(alt baruch_document set_source)") ;;
    parse )
      o+=(--phase "blocks=$(alt baruch_blocks parse_blocks)" --phase "inlines=$(alt baruch_inlines parse_inlines)"
          --phase "references=$(alt baruch_references build lookup)"
          --phase "post_process=$(alt baruch_options post_process)" --phase "compaction=$(alt baruch_document compact)"
          --phase "setup=$(alt baruch_document initialize)|$(alt baruch_options register_kinds)"
          --count "block_start_calls=\S+>$(hook_rx block_start)"
          --count "inline_start_calls=\S+>$(hook_rx inline_start)") ;;
    render )
      o+=(--phase "walk=$(alt baruch_walk walk_step)"
          --phase "nodes=$(alt baruch_html render_tree render_core code_block plain_text first_heading_text \
                     in_tight_list heading_level istr)"
          --phase "escaping=$(alt baruch_html escape_html escape_href)" --phase "buffer=$(alt baruch_html put cr)"
          --phase "hooks=$ext_rx"
          --phase "document=$(alt baruch_html render_html_document)"
          --count "buffer_allocations=$(alt baruch_html put)>$alloc_rx"
          --count "events=$(alt baruch_html render_tree)>$(alt baruch_html render_core)"
          --count "hook_calls=$(alt baruch_html render_tree)>$(hook_rx write_html)") ;;
    write )
      o+=(--phase "traversal=$(alt baruch_writer write_markdown_document enter_block leave_block block_piece separate \
                     write_inline_lines inline_content inline_pass enter_inline leave_inline write_heading \
                     write_code_block write_code_span finish_link what_follows next_in next_in_range is_last_in_block)"
          --phase "escaping=$(alt baruch_writer escape_text escape_markdown escape_string destination_text info_text \
                     title_text fence_line bullets_break block_start_escape)"
          --phase "read_back=$(alt baruch_writer emphasis_reads_back flipped ancestor_clash delimiter_clash \
                     sibling_edge content_edge both_flanking run_after in_parent_run run_length first_written_child \
                     written_first written_last starts_with_punctuation is_autolink defines tail_follows)"
          --phase "output=$(alt baruch_writer put put_raw put_guarded emit_text emit_line ensure push pop last_char)"
          --phase "style=$(alt baruch_writer prepass choose_list_marker written_setext written_indented break_char \
                     break_line source_line source_indent line_indent raw_indent item_padding source_blank \
                     needs_blank source_end column html_after glued_html lazy_after quote_closes glued_to_paragraph \
                     ends_open_paragraph first_text_char ends_unclosed_html html_type)"
          --phase "hooks=$(alt baruch_writer offer)|$ext_rx"
          --count "first_passes=$(alt baruch_writer inline_content)>$(alt baruch_writer inline_pass)"
          --count "retries=$(nested baruch_writer inline_content attempt)>$(alt baruch_writer inline_pass)"
          --count "escape_calls=\S+>$(alt baruch_writer escape_text)"
          --count "read_back_calls=\S+>$(alt baruch_writer emphasis_reads_back)"
          --count "buffer_allocations=$(alt baruch_writer put ensure)>$alloc_rx") ;;
    stream )
      o+=(--phase "heading=$(alt baruch_stream heading)" --phase "paragraph=$(alt baruch_stream paragraph)"
          --phase "list=$(alt baruch_stream begin_list end_list begin_item end_item item)"
          --phase "code_block=$(alt baruch_stream code_block)"
          --phase "table=$(alt baruch_stream begin_table table_row end_table)"
          --phase "flush=$(alt baruch_stream output)"
          --phase "session=$(alt baruch_stream open_file open_unit start finish)"
          --group "escaping=^($(alt baruch_stream text_escaped backslashes delimited ends_protected one_line \
                     is_raw)|$(alt baruch_writer '[a-z0-9_]+')|$(nested baruch_writer inline_content '[a-z_]+')) "
          --group "lines=^$(alt baruch_stream emit emit_lines prefixes rstrip separate separation row_line) "
          --group "buffer=^$(alt baruch_stream put) ")
      local k
      for k in heading paragraph begin_list begin_item item code_block table_row; do
        o+=(--count "$k=$(alt baruch_bench_report write_report)>$(alt baruch_stream $k)")
      done
      o+=(--count "flushes=\S+>$(alt baruch_stream output)"
          --count "buffer_allocations=$(alt baruch_stream put)>$alloc_rx") ;;
  esac
  # the groups, by the exclusive instructions of their functions
  o+=(--group "validation=^($(alt baruch_document node_ok kind_ok link_ok line_ok sibling_ok slot_ok)|$(alt \
                baruch_status status_ok)) "
      --group "accessors=^$(alt baruch_document is_node node_kind parent first_child last_child next_sibling \
                prev_sibling children_number span_first span_last int_slot string_slot heading_level list_type \
                list_start list_tight literal info destination title label attribute has_attribute \
                attributes_number attribute_name attribute_value get_string string_equals line line_first line_last \
                nth_attribute) ")
  case "$compiler" in
    gfortran ) o+=(--group 'runtime=\[libgfortran') ;;
    nvfortran ) o+=(--group 'runtime=\[lib(nvf|nvc|nvomp|nvhpcatm|nvcpumath)\.so') ;;
    ifx ) o+=(--group 'runtime=^(for_\S*|_mm_malloc|_mm_free|unset_signal_ops|__intel_\S*|_intel_\S*|cvt_\S*|__libirc\S*) \[baruch_bench\]|\[lib(imf|ifcore|ifport|intlc|svml|irng)\.so') ;;
  esac
  o+=(--group 'libc=\[(libc\.so|libm\.so|ld-linux)'
      --group 'allocator=^(malloc|free|realloc|calloc|cfree|_int_malloc|_int_free|_int_realloc|malloc_consolidate|unlink_chunk\S*|tcache\S*|sysmalloc|_mid_memalign|__libc_(malloc|free|realloc|calloc)|pgf90_alloc([0-9]\S*)?|pgf90_dealloc\S*|pgf90_auto_alloc\S*|pgf90_auto_dealloc\S*|__fort_\S*malloc\S*|__fort_\S*free\S*|for_allocate\S*|for_deallocate\S*|for_alloc\S*|for_dealloc\S*|_mm_malloc|_mm_free) '
      --group 'copies=^(__mem(cpy|move|set)\S*|mem(cpy|move|set)|__c_mcopy\S*|__c_mset\S*|__intel_\S*mem(cpy|move|set)\S*|_intel_fast_mem\S*) ')
  printf '%s\n' "${o[@]}"
}

# the corpus
if [[ "$stage" == stream ]]; then
  file=build/profile/out/${mode:-profile-gnu}-report.md  # --match: the same report, written by each build
  name=report
  [[ "$sink" == file ]] || name+=+$sink
elif [[ -f "$corpus" ]]; then
  file=$corpus
  name=$(basename "$corpus"); name=${name%.*}
else
  case "$corpus" in
    spec | generated ) ;;
    generated-*MB ) [[ "$corpus" =~ ^generated-([0-9]+(\.[0-9]+)?)MB$ ]] || die "a size in MB, not $corpus" ;;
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
  if [[ "$corpus" == generated-*MB && ! -s "$file" ]]; then
    # the generated document cut at N MB, as bench.sh --sizes makes it (generate.py --bytes)
    size=${corpus#generated-}
    size=$(python3 -I -c 'import sys; print(round(float(sys.argv[1]) * 1e6))' "${size%MB}") \
      && python3 -I scripts/bench/generate.py --bytes "$size" "$file.$$" > /dev/null && mv "$file.$$" "$file" \
      || die "cannot generate $file"
  fi
fi
# the extensions registered are part of the name: docs+table, docs+table+math...
for e in "${extensions[@]}"; do name+="+$e"; done
# the summary's name: COMPILER-CORPUS-STAGE for callgrind (D3), with -TOOL for the others, match-CORPUS-STAGE
if [[ $match -eq 1 ]]; then label=match-$name-$stage; else label=$compiler-$name-$stage; fi
[[ $match -eq 1 || "$tool" == callgrind ]] || label=$label-$tool
[[ $save -eq 0 ]] || check_date "$label"  # before the run, not after it
if [[ "$stage" != stream ]]; then
  bytes=$(wc -c < "$file")
  [[ $bytes -gt 0 ]] || die "$file is empty"
fi

if [[ $match -eq 1 ]]; then
  # the procedures of the three builds matched (the raw outputs of --tool callers of the three modes)
  raws=()
  for m in profile-gnu profile-nvf profile-intel; do
    raws+=("build/profile/out/$m-$name-$stage.callers.out")
    [[ -s "${raws[-1]}" ]] || die "no ${raws[-1]}: run --tool callers with --mode $m first"
  done
  [[ "$stage" != stream ]] || bytes=$(wc -c < "$file")
  mkdir -p build/profile/summaries || die 'cannot create build/profile/summaries'
  summary=build/profile/summaries/$label.tsv
  python3 -I scripts/profile/summarise.py --tool match --bytes "$bytes" --top "$top" \
    --label gfortran --label nvfortran --label ifx \
    --meta "mode=profile-gnu ($(gfortran --version | head -1)), profile-nvf ($(nvfortran --version | sed -n 2p)), profile-intel ($(ifx --version | head -1))" \
    --meta "corpus=$name, $bytes bytes, sha256 $(sha256sum "$file" | cut -c1-16)" \
    --meta "stage=$stage" --meta "extensions=${extensions[*]:-none}" --meta "profiler=$(valgrind --version)" \
    "${raws[@]}" "$summary" || exit 1
  [[ $save -eq 0 ]] || save_summary "$summary" "$label"
  printf 'total match %s %s %s\n' "$name" "$stage" "$(sed -n 's/^# gap: //p' "$summary")"
  exit 0
fi

# the driver
driver=build/profile/$mode/baruch_bench
[[ "$compiler" != cmark ]] || { driver=$cmark; build=0; }
[[ $build -eq 0 ]] || build_driver "$mode"
[[ -x "$driver" ]] || die "no driver $driver"
for t in ${toggle:+"$toggle"} "${toggles[@]}"; do
  nm "$driver" | grep " [Tt] $t\$" > /dev/null || die "the stage $stage has no symbol $t in $driver"
done

# the run: every output goes into a directory of this run alone, then is moved to its name in build/profile/out when
# the run is complete, so that runs in parallel never write into the same file (the driver's output, the raw profile
# and its parts); the stage stream's report is the exception (below)
out=build/profile/out
sums=build/profile/summaries
mkdir -p "$out" "$sums" || die 'cannot create build/profile'
stem=$mode-$name-$stage
work=$(mktemp -d "$out/.run-XXXXXX") || die "cannot create a directory in $out"
trap 'rm -rf "$work"' EXIT
raw=$work/$stem.$tool.out
log=$work/$stem.$tool.log
stdout=$work/$stem.$tool.stdout
if [[ "$stage" == stream ]]; then
  # the report's path is part of what is measured (a report written elsewhere counts other totals, 0.1 % apart), so it
  # stays build/profile/out/MODE-report.md, the path of the committed summaries: the runs of the stage take it one at a
  # time, holding its lock until they exit
  exec 8> "$file.lock" || die "cannot create $file.lock"
  if command -v flock > /dev/null; then flock 8; fi
fi
publish() { # publish NAME... : move the outputs NAME of the run's directory to build/profile/out (those it has)
  local f
  for f in "$@"; do
    [[ -e "$work/$f" ]] || continue
    rm -rf "${out:?}/$f" && mv "$work/$f" "$out/$f" || die "cannot move $f to $out"
  done
}
# the driver's arguments for N repetitions of the stage
stage_args() {
  if [[ "$compiler" == cmark ]]; then  # cmark's command line: parse and render in one run, write in another
    if [[ "$stage" == write ]]; then printf '%s\n' --to commonmark "$file"; else printf '%s\n' --unsafe "$file"; fi
    return
  fi
  local -a a=(--repeat "$1")
  local e
  for e in "${extensions[@]}"; do a+=(--extension "$e"); done
  case "$stage" in
    all ) a+=("$file") ;;
    stream ) a+=(--stage stream --sink "$sink" --stream "$file") ;;
    * ) a+=(--stage "$stage" "$file") ;;
  esac
  printf '%s\n' "${a[@]}"
}
mapfile -t once < <(stage_args 1)
if [[ "$stage" == stream && "$sink" == null ]]; then
  # the driver measures a report written into /dev/null by the size of its file, writing it there when it is missing:
  # written first, outside the profiler, so that the run collects the writes into /dev/null alone
  "$driver" --repeat 1 --stage stream --sink file --stream "$file" > /dev/null || die "the report $file cannot be written"
fi
failed() { # the log and the driver's output kept in build/profile/out
  publish "$stem.$tool.log" "$stem.$tool.stdout"
  tail -5 "$out/$stem.$tool.log" >&2; printf 'profile.sh: the run failed (%s)\n' "$out/$stem.$tool.log" >&2; exit 1
}
extra=()  # summarise.py options of the tool
case "$tool" in
  callgrind | cachegrind | phases | callers | tree )
    vg=(--tool=callgrind)
    [[ "$tool" == callers ]] && extra=(--entry "alloc=$alloc_rx" --entry "copy=$copy_rx")
    [[ "$tool" == cachegrind ]] && vg+=(--cache-sim=yes --branch-sim=yes)
    if [[ "$tool" == phases ]]; then vg+=("--separate-callers=$depth"); mapfile -t extra < <(phases_of); extra+=(--depth "$depth"); fi
    [[ "$tool" == tree ]] && { vg+=("--separate-callers=$depth"); extra=(--depth "$depth" --root "$toggle"); }
    if [[ -n "$toggle" && "$compiler" != cmark ]]; then
      # the stage's procedure runs once: its counters are zeroed when it is entered and dumped when it returns, so that
      # the dump holds its instructions and its calls alone (a --toggle-collect restricts the instructions, but the
      # call counts of the functions it shares with the setup keep the calls made before it: plan szaghi/BARUCH#5, 2.5)
      vg+=("--callgrind-out-file=$raw.part" "--dump-before=$toggle" "--dump-after=$toggle")
      valgrind "${vg[@]}" "$driver" "${once[@]}" > "$stdout" 2> "$log" || failed
      parts=$(grep -l -- "^desc: Trigger: --dump-after=$toggle\$" "$raw".part.* 2> /dev/null)
      [[ -n "$parts" && "$parts" != *$'\n'* ]] || { printf 'profile.sh: not one dump of the stage in %s.part.*\n' "$raw" >&2; exit 1; }
      mv "$parts" "$raw" && rm -f "$raw".part "$raw".part.*
    else
      # cmark: its parse is two procedures, one called once per block of the file read, hence a toggle (its calls are
      # not used); all: the whole run
      vg+=("--callgrind-out-file=$raw")
      if [[ -n "$toggle" ]]; then
        vg+=(--collect-atstart=no "--toggle-collect=$toggle")
        for t in "${toggles[@]}"; do vg+=("--toggle-collect=$t"); done
      fi
      valgrind "${vg[@]}" "$driver" "${once[@]}" > "$stdout" 2> "$log" || failed
    fi ;;
  dhat )
    # DHAT cannot restrict itself to a procedure: two runs, the stage once and twice, and the summary is their
    # difference (one repetition, the setup cancelled out); all is one run
    dh=(--tool=dhat "--dhat-out-file=$raw")
    [[ "$compiler" != cmark ]] || dh+=(--num-callers=50)
    valgrind "${dh[@]}" "$driver" "${once[@]}" > "$stdout" 2> "$log" || failed
    if [[ "$compiler" == cmark ]]; then
      # cmark runs a stage once: the blocks allocated with one of the stage's functions on their stack
      # (with the functions they tail-call: a jump leaves no frame of the caller on the stack DHAT records)
      case "$stage" in
        parse ) within='cmark_parser_feed|S_parser_feed|cmark_parser_finish' ;;
        render ) within='cmark_render_html' ;;
        write ) within='cmark_render_commonmark|cmark_render' ;;
      esac
      extra=(--within "($within)")
    elif [[ "$stage" != all ]]; then
      mapfile -t twice < <(stage_args 2)
      mv "$raw" "$work/$stem.dhat-1.out" || die 'cannot keep the first DHAT run'
      valgrind --tool=dhat "--dhat-out-file=$raw" "$driver" "${twice[@]}" > "$stdout" 2> "$log" || failed
      extra=(--minus "$work/$stem.dhat-1.out")
    fi ;;
  massif )
    valgrind --tool=massif --threshold=0.1 "--massif-out-file=$raw" "$driver" "${once[@]}" > "$stdout" 2> "$log" \
      || failed ;;
  vtune )
    command -v vtune > /dev/null || die 'no vtune on PATH (source /opt/intel/oneapi/vtune/latest/env/vars.sh)'
    mapfile -t many < <(stage_args "$repeat")
    vtune -collect hotspots -knob sampling-mode=sw -result-dir "$work/$stem.vtune" -- "$driver" "${many[@]}" \
      > "$log" 2>&1 && \
    vtune -report hotspots -result-dir "$work/$stem.vtune" -format csv -csv-delimiter tab -report-output "$raw" \
      >> "$log" 2>&1 || {
      publish "$stem.$tool.log"
      grep -i 'error' "$out/$stem.$tool.log" | head -3 >&2
      printf 'profile.sh: vtune failed (%s); --tool nsys samples without it\n' "$out/$stem.$tool.log" >&2; exit 1; } ;;
  nsys )
    command -v nsys > /dev/null || die 'no nsys on PATH (the NVIDIA HPC SDK compilers/bin)'
    mapfile -t many < <(stage_args "$repeat")
    # no debuginfod download: the symbols are the local ELF ones
    DEBUGINFOD_URLS='' nsys profile --sample=cpu --trace=none --cpuctxsw=none --force-overwrite=true \
      -o "$work/$stem" "$driver" "${many[@]}" > "$log" 2>&1 && \
    nsys export --type sqlite --force-overwrite=true -o "$raw" "$work/$stem.nsys-rep" >> "$log" 2>&1 \
      || failed
    [[ -n "$toggle" ]] && extra=(--within "$toggle") ;;
esac
if [[ "$stage" == stream ]]; then
  bytes=$(wc -c < "$file")
  [[ $bytes -gt 0 ]] || { printf 'profile.sh: the report %s is empty\n' "$file" >&2; exit 1; }
fi

# the summary (its name, label, is set with the corpus), written into the run's directory first
version=$(case "$compiler" in gfortran ) gfortran --version | head -1 ;; nvfortran ) nvfortran --version | sed -n 2p ;;
                              ifx ) ifx --version | head -1 ;; cmark ) "$cmark" --version | head -1 ;; esac)
case "$tool" in
  vtune ) toolversion=$(vtune --version 2> /dev/null | head -1) ;;
  nsys ) toolversion=$(nsys --version 2> /dev/null | head -1) ;;
  * ) toolversion=$(valgrind --version) ;;
esac
python3 -I scripts/profile/summarise.py --tool "$tool" --bytes "$bytes" --top "$top" "${extra[@]}" \
  --meta "mode=$mode ($version)" \
  --meta "corpus=$name, $bytes bytes, sha256 $(sha256sum "$file" | cut -c1-16)" \
  --meta "stage=$stage${toggle:+ (inside $toggle${toggles[*]:+ and ${toggles[*]}})}" \
  --meta "extensions=${extensions[*]:-none}" \
  --meta "runtime=$(ldd "$driver" | awk '/libgfortran|libnvf|libifcore|libimf/ {print $3}' | paste -sd' ' -)" \
  --meta "profiler=$toolversion" \
  --meta "driver=$(head -1 "$stdout" 2> /dev/null)" \
  "$raw" "$work/$label.tsv" || failed
# the run is complete: its outputs under their names (the last of parallel runs of one name leaves its own)
publish "$stem.$tool.out" "$stem.$tool.log" "$stem.$tool.stdout" "$stem.dhat-1.out" "$stem.nsys-rep" "$stem.vtune"
summary=$sums/$label.tsv
mv "$work/$label.tsv" "$summary" || die "cannot write $summary"
[[ $save -eq 0 ]] || save_summary "$summary" "$label"
printf 'total %s %s %s %s %s\n' "$tool" "$mode" "$name" "$stage" "$(sed -n 's/^# total: //p' "$summary")"
