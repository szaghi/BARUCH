#!/usr/bin/env bash
# Throughput of BARUCH's parse, HTML rendering and Markdown writing, against cmark run locally, and of its streaming
# writer (plans szaghi/BARUCH#1, step 7.1, and #5, step 1.2; reference page docs/reference/performance.md).
#
# Usage: bash scripts/bench.sh [OPTIONS]
#
# Options
#   --mode MODE      fobos mode that compiles the driver (repeatable; default tests-gnu tests-nvf tests-intel, each
#                    compiler on PATH); built into build/bench/MODE/. MODE:FLAGS adds FLAGS to the mode's compile and
#                    link flags, in a build directory of its own (build/bench/MODE+FLAGS, the flags made a file name),
#                    its rows named "BARUCH MODE FLAGS": a what-if of the compiler's flags, beside the mode itself.
#   --cmark PATH     the cmark executable (default: cmark on PATH; without one the cmark rows are left out).
#   --docs ROOT      add the docs corpus: every hand-written page under ROOT/<repository>/docs, as scripts/corpus.sh
#                    lists them, concatenated in that order into one document.
#   --exclude NAME   leave the repository ROOT/NAME out of the docs corpus entirely (repeatable): it is not even listed.
#   --repeat N       times each measurement is taken, the best kept (default 5).
#   --cpu N          run every timed process on the logical CPU N alone (taskset -c N), recorded in the header.
#   --sizes LIST     scaling (plan szaghi/BARUCH#5, step 2.6): in place of the corpora, the generated document cut at
#                    each size of the comma-separated LIST, in MB (e.g. 0.1,1,10,100: generate.py --bytes, the same
#                    seed; build/bench/corpus/generated-NMB.md), and no streaming writer rows.
#   --save           store the results as scripts/bench/baselines/DATE.tsv and DATE.md (DATE-2, DATE-3... when the
#                    date is taken: a baseline is never overwritten).
#   --compare FILE   print each result over the same row of a stored baseline (FILE.tsv): above 1 is faster.
#   --table FILE     print a stored baseline (FILE.tsv) as the Markdown of its DATE.md, and nothing else.
#   -h, --help       this text.
#
# The corpora (build/bench/corpus/): spec.md, the CommonMark 0.31.2 specification (src/tests/spec/commonmark-0.31.2/
# spec.txt); generated.md, a 10 MB document (scripts/bench/generate.py, seed 20261128); docs.md with --docs. BARUCH's
# numbers come from its driver (src/tests/bench/baruch_bench.F90): in-process wall clock, the file already in memory,
# best of N, for the parse (bytes to tree), the rendering and the writing of the parsed tree; parse+render and
# parse+write are the sums. cmark has no parse-only command: its numbers are the wall clock of `cmark --unsafe FILE`
# (parse+render) and `cmark --to commonmark FILE` (parse+write), best of N, minus the best of N of cmark on an empty
# file (the start of the process). Every rate is the input's bytes over the time, in MB/s (MB = 10^6 bytes). The
# column "= cmark" says whether BARUCH's HTML equals cmark's byte for byte: yes, U+FFFD (equal once each ill-formed
# UTF-8 sequence of cmark's output is replaced as BARUCH replaces it on input), or no. The docs corpus also runs with
# BARUCH's GFM and VitePress extensions (docs+ext, toc left out: see the extensions below), a row with no cmark
# counterpart. The streaming writer has two rows, in the write column: stream, the driver's 10 MB report
# (src/tests/bench/baruch_bench_report.F90) written by `markdown_writer` into a file (build/bench/MODE/stream.md),
# rated by the report's bytes, and stream-null, the same into /dev/null; the driver also reads the file back and
# checks what it holds. The header records the load average before the runs and the CPU they were bound to (--cpu).
# The last column, max RSS, is the peak resident memory of BARUCH's driver process over its run (GNU time's %M, in
# MB = 10^6 bytes: the input, the tree, the HTML and the Markdown of the largest repetition, the program itself).
# Exit status: 0, 1 when a driver fails, 2 on a usage or build error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'bench.sh: %s\n' "$1" >&2; exit 2; }
table() { # a results file as Markdown: its header lines as a list, then three tables (compilers by name)
  grep '^#' "$1" | sed 's/^# /- /; s/10^6/10⁶/'
  awk -F'\t' '
    function name(t) { sub(/^BARUCH tests-gnu$/, "gfortran", t); sub(/^BARUCH tests-nvf$/, "nvfortran", t)
                       sub(/^BARUCH tests-intel$/, "ifx", t); return t }
    !/^#/ && $1 != "tool" && ($2 == "stream" || $2 == "stream-null") {
      t = name($1); if (!(t in sseen)) { sseen[t] = 1; stools[++ns] = t }; sw[t, $2] = $6; next }
    !/^#/ && $1 != "tool" {
      t = name($1); n++; tool[n] = t; corpus[n] = $2
      if (!(t in seen)) { seen[t] = 1; tools[++nt] = t }
      if (!($2 in cseen)) { cseen[$2] = 1; corpora[++nc] = $2 }
      st[t, $2] = sprintf("%s | %s | %s", $4, $5, $6); pr[t, $2] = $7; pw[t, $2] = $8
      if ($9 != "-") eq[$2] = ($2 in eq && eq[$2] != $9) ? "differs by compiler" : $9 }
    END {
      printf "\nBARUCH, stage by stage (MB/s):\n\n| Built with | Corpus | Parse | Render | Write |\n|---|---|--:|--:|--:|\n"
      for (k = 1; k <= n; k++) if (tool[k] != "cmark") printf "| %s | %s | %s |\n", tool[k], corpus[k], st[tool[k], corpus[k]]
      for (m = 1; m <= 2; m++) {
        printf "\n%s, against cmark (MB/s):\n\n| Corpus |", (m == 1 ? "Parse + render" : "Parse + write")
        for (a = 1; a <= nt; a++) printf " %s |", tools[a]
        if (m == 1) printf " HTML = cmark |"
        printf "\n|---|"; for (a = 1; a <= nt; a++) printf "--:|"; if (m == 1) printf ":-:|"; printf "\n"
        for (c = 1; c <= nc; c++) {
          printf "| %s |", corpora[c]
          for (a = 1; a <= nt; a++) { v = (m == 1 ? pr[tools[a], corpora[c]] : pw[tools[a], corpora[c]]); printf " %s |", (v == "" ? "-" : v) }
          if (m == 1) printf " %s |", (corpora[c] in eq ? eq[corpora[c]] : "-")
          printf "\n" } }
      if (ns > 0) {
        printf "\nThe streaming writer, its 10 MB report (MB/s):\n\n| Built with | Into a file | Into /dev/null |\n|---|--:|--:|\n"
        for (a = 1; a <= ns; a++) printf "| %s | %s | %s |\n", stools[a], sw[stools[a], "stream"], sw[stools[a], "stream-null"] } }' "$1"
}

modes=()
cmark=''
docs=''
excludes=()
repeat=5
cpu=''
sizes=''
save=0
compare=''
tsv=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode ) [[ $# -ge 2 ]] || die '--mode needs a fobos mode'; modes+=("$2"); shift 2 ;;
    --cmark ) [[ $# -ge 2 ]] || die '--cmark needs a path'; cmark=$2; shift 2 ;;
    --docs ) [[ $# -ge 2 ]] || die '--docs needs a directory'; docs=$2; shift 2 ;;
    --exclude ) [[ $# -ge 2 ]] || die '--exclude needs a name'; excludes+=("$2"); shift 2 ;;
    --repeat ) [[ $# -ge 2 && "$2" =~ ^[1-9][0-9]*$ ]] || die '--repeat needs a positive number'; repeat=$2; shift 2 ;;
    --cpu ) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die '--cpu needs a CPU number'; cpu=$2; shift 2 ;;
    --sizes ) [[ $# -ge 2 && "$2" =~ ^[0-9]+(\.[0-9]+)?(,[0-9]+(\.[0-9]+)?)*$ ]] || die '--sizes needs sizes in MB, comma-separated'
              sizes=$2; shift 2 ;;
    --save ) save=1; shift ;;
    --compare ) [[ $# -ge 2 ]] || die '--compare needs a baseline file'; compare=$2; shift 2 ;;
    --table ) [[ $# -ge 2 && -f "$2" ]] || die '--table needs a results file'; tsv=$2; shift 2 ;;
    -h | --help ) usage; exit 0 ;;
    * ) die "unknown argument $1 (--help)" ;;
  esac
done
[[ ${#modes[@]} -gt 0 ]] || modes=(tests-gnu tests-nvf tests-intel)
if [[ -n "$tsv" ]]; then table "$tsv"; exit 0; fi
[[ -z "$compare" || -f "$compare" ]] || die "no baseline $compare"
if [[ -z "$cmark" ]]; then cmark=$(command -v cmark || true); fi
[[ -z "$cmark" || -x "$cmark" ]] || die "no cmark executable $cmark"

# the corpora (scripts/bench/corpora.sh)
dir=build/bench/corpus
# shellcheck source=bench/corpora.sh
source scripts/bench/corpora.sh
make_corpora "$dir" "$docs" "${excludes[@]}" || die 'the corpora cannot be made'
if [[ -n "$sizes" ]]; then
  # the generated document at each size, in place of the corpora
  corpora=()
  IFS=, read -r -a list <<< "$sizes"
  for mb in "${list[@]}"; do
    name=generated-${mb}MB
    n=$(python3 -I -c 'import sys; print(round(float(sys.argv[1]) * 1e6))' "$mb") || die "a size in MB, not $mb"
    if [[ ! -s "$dir/$name.md" ]]; then
      python3 -I scripts/bench/generate.py --bytes "$n" "$dir/$name.md.$$" > /dev/null && mv "$dir/$name.md.$$" "$dir/$name.md" \
        || die "cannot generate $dir/$name.md"
    fi
    corpora+=("$name")
  done
  docs=''
fi
[[ -z "$docs" ]] || docs=$(cd "$docs" && pwd)
# the GFM and VitePress extensions of scripts/corpus.sh but toc: in a concatenation each [[toc]] lists the headings of
# every page (27 markers, 6336 headings, 10 MB of tables of contents in the 2026-11-28 corpus), which no page does
extensions=(table strikethrough tasklist autolink alert footnote
            container math frontmatter anchor attrs import fence_title)

# the time of one command, best of N [ns]
best_ns() {
  local best='' s e t i
  for ((i = 0; i < repeat; i++)); do
    s=$(date +%s%N); "$@" > /dev/null 2>&1; e=$(date +%s%N)
    t=$((e - s)); [[ -z "$best" || $t -lt $best ]] && best=$t
  done
  printf '%s' "$best"
}

# cmark's HTML with each ill-formed UTF-8 sequence made one U+FFFD per maximal subpart, as BARUCH reads its input
# (docs/reference/input.md) and cmark does not: the two then agree on a corpus with a page in another encoding
fffd='import sys; sys.stdout.buffer.write(sys.stdin.buffer.read().decode("utf-8", "replace").encode("utf-8"))'
results=build/bench/results.tsv
: > "$results"
status=0
run=()
if [[ -n "$cpu" ]]; then
  command -v taskset > /dev/null || die '--cpu needs taskset'
  taskset -c "$cpu" true 2> /dev/null || die "no CPU $cpu to bind to"
  run=(taskset -c "$cpu")
fi
load=$(cut -d' ' -f1-3 /proc/loadavg 2> /dev/null)
for mode in "${modes[@]}"; do
  out=build/bench/$mode
  build=(fobis build --mode "$mode" --target src/tests/bench/baruch_bench.F90)
  if [[ "$mode" == *:* ]]; then
    flags=${mode#*:}
    out=build/bench/${mode%%:*}+$(printf '%s' "$flags" | tr -c 'A-Za-z0-9.-' '_')
    build=(fobis build --mode "${mode%%:*}" --target src/tests/bench/baruch_bench.F90 --cflags "-c $flags" --lflags "$flags")
  fi
  log=$("${build[@]}" --build-dir "$out/" 2>&1) || {
    printf '%s\n' "$log" >&2; die "the driver does not build with --mode $mode"; }
  [[ -x "$out/baruch_bench" ]] || die "no driver $out/baruch_bench"
  for corpus in "${corpora[@]}"; do
    file=$dir/${corpus%+ext}.md
    options=(--repeat "$repeat")
    if [[ "$corpus" == *+ext ]]; then
      for e in "${extensions[@]}"; do options+=(--extension "$e"); done
    else
      options+=(--html "$out/$corpus.html")
    fi
    line=$(/usr/bin/time -f 'rss %M' -o "$out/$corpus.rss" "${run[@]}" "$out/baruch_bench" "${options[@]}" "$file") || {
      status=1; printf 'bench.sh: %s failed on %s\n' "$mode" "$corpus" >&2; continue; }
    rss=$(awk '$1 == "rss" { printf "%.1f", $2 * 1024 / 1e6 }' "$out/$corpus.rss")
    equal='-'
    if [[ -n "$cmark" && "$corpus" != *+ext ]]; then
      if "$cmark" --unsafe "$file" | cmp -s - "$out/$corpus.html"; then equal=yes
      elif "$cmark" --unsafe "$file" | python3 -I -c "$fffd" | cmp -s - "$out/$corpus.html"; then equal=U+FFFD
      else equal=no; fi
    fi
    awk -v tool="BARUCH ${mode/:/ }" -v corpus="$corpus" -v equal="$equal" -v rss="${rss:--}" '{
      b = $2; p = $4; r = $6; w = $8
      printf "%s\t%s\t%d\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%s\t%s\n", tool, corpus, b, b/p/1e6, b/r/1e6, b/w/1e6, \
             b/(p+r)/1e6, b/(p+w)/1e6, equal, rss }' <<< "$line" >> "$results"
  done
  # the streaming writer: its report into a file and into /dev/null, read back and checked by the driver
  [[ -z "$sizes" ]] || continue
  line=$("${run[@]}" "$out/baruch_bench" --repeat "$repeat" --stream "$out/stream.md") || {
    status=1; printf 'bench.sh: %s failed on the streaming writer\n' "$mode" >&2; continue; }
  awk -v tool="BARUCH ${mode/:/ }" '{
      b = $3; f = $5; z = $7
      printf "%s\tstream\t%d\t-\t-\t%.1f\t-\t-\t-\t-\n", tool, b, b/f/1e6
      printf "%s\tstream-null\t%d\t-\t-\t%.1f\t-\t-\t-\t-\n", tool, b, b/z/1e6 }' <<< "$line" >> "$results"
done
if [[ -n "$cmark" ]]; then
  : > "$dir/empty.md"
  start=$(best_ns "${run[@]}" "$cmark" "$dir/empty.md")
  for corpus in "${corpora[@]}"; do
    [[ "$corpus" == *+ext ]] && continue
    file=$dir/$corpus.md
    html=$(best_ns "${run[@]}" "$cmark" --unsafe "$file")
    md=$(best_ns "${run[@]}" "$cmark" --to commonmark "$file")
    awk -v corpus="$corpus" -v b="$(wc -c < "$file")" -v h="$((html - start))" -v m="$((md - start))" 'BEGIN {
      if (h < 1) h = 1; if (m < 1) m = 1
      printf "cmark\t%s\t%d\t-\t-\t-\t%.1f\t%.1f\t-\t-\n", corpus, b, b/h*1e3, b/m*1e3 }' >> "$results"
  done
fi

# the table, the machine and the inputs
header() {
  printf '# %s\n' "$(date +%F)"
  printf '# cpu: %s\n' "$(lscpu 2>/dev/null | sed -n 's/^Model name: *//p' | head -1)"
  for mode in "${modes[@]}"; do
    printf '# %s: %s\n' "${mode/:/ }" "$(case "$mode" in *gnu*) gfortran --version | head -1 ;; *nvf*) nvfortran --version | sed -n 2p ;; \
                      *intel*) ifx --version | head -1 ;; *) printf '?' ;; esac)"
  done
  [[ -n "$cmark" ]] && printf '# cmark: %s\n' "$("$cmark" --version | head -1)"
  for corpus in "${corpora[@]}"; do
    [[ "$corpus" == *+ext ]] && continue
    printf '# %s: %d bytes, sha256 %s\n' "$corpus" "$(wc -c < "$dir/$corpus.md")" \
           "$(sha256sum "$dir/$corpus.md" | cut -c1-16)"
  done
  [[ -n "$docs" ]] && printf '# docs: %d pages\n' "$pages"
  printf '# load: %s (1, 5, 15 min, before the runs); bound to CPU: %s\n' "${load:-?}" "${cpu:-none}"
  printf '# repeat: best of %d; MB/s, MB = 10⁶ bytes of input\n' "$repeat"
  printf 'tool\tcorpus\tbytes\tparse\trender\twrite\tparse+render\tparse+write\t= cmark\tmax RSS\n'
}
full=build/bench/results-full.tsv
{ header; cat "$results"; } > "$full"
column -t -s $'\t' < <(grep -v '^#' "$full")

if [[ -n "$compare" ]]; then
  printf '\nover %s (above 1: faster)\n' "$compare"
  awk -F'\t' 'NR == FNR { if ($1 !~ /^#/) base[$1 FS $2] = $0; next }
    !/^#/ && $1 != "tool" && ($1 FS $2) in base {
      split(base[$1 FS $2], o, FS); line = $1 "\t" $2
      for (i = 4; i <= 8; i++) line = line "\t" (($i == "-" || o[i] == "-" || o[i] == 0) ? "-" : sprintf("%.2f", $i/o[i]))
      print line }' "$compare" "$full" | column -t -s $'\t'
fi

if [[ $save -eq 1 ]]; then
  base=scripts/bench/baselines/$(date +%F)
  n=1; stem=$base
  while [[ -e "$stem.tsv" || -e "$stem.md" ]]; do n=$((n + 1)); stem=$base-$n; done
  mkdir -p scripts/bench/baselines || die 'cannot create scripts/bench/baselines'
  cp "$full" "$stem.tsv"
  table "$full" > "$stem.md"
  printf '\nsaved %s.tsv and %s.md\n' "$stem" "$stem"
fi
exit $status
