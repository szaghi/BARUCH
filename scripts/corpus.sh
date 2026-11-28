#!/usr/bin/env bash
# Round-trip a corpus of real documentation pages: every hand-written Markdown page under ROOT/*/docs, parsed with every
# GFM and VitePress extension enabled, written back and parsed again (plan szaghi/BARUCH#1, gate G6; reference page
# docs/reference/conformance.md, "The docs corpus").
#
# Usage: bash scripts/corpus.sh [OPTIONS] ROOT
#
# ROOT     a directory of repositories: the pages are the *.md files under ROOT/<repository>/docs, the directories named
#          node_modules, dist, api, third_party and .vitepress left out (installed packages, built sites, generated API
#          pages, fetched dependencies, the site's configuration).
#
# Options
#   --exclude NAME   leave the repository ROOT/NAME out entirely (repeatable): it is not even listed.
#   --mode MODE      fobos mode that compiles the driver (default tests-gnu); built into build/corpus/MODE/.
#   --canonical      write the canonical style instead of the recorded one.
#   --failures N     print the first N differing pages with their difference (default 20).
#   -h, --help       this text.
#
# The driver is the conformance driver (src/tests/spec/baruch_spec_driver.F90, --roundtrip) given the pages as its list,
# the outputs in build/corpus/out/ (NNNNN.md, a difference in NNNNN.md.fail). A page the driver cannot read, parse or
# write is an error; a driver that dies on a page is a crash: the page is reported and the run goes on after it. Printed:
# the pages and repositories, the pages equal after the round trip, the inequalities, the errors, the crashes, and the
# pages written back byte for byte (the rate). Exit status: 0 when every page round-trips (no inequality, error or
# crash), 1 otherwise, 2 on a usage or build error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'corpus.sh: %s\n' "$1" >&2; exit 2; }

mode=tests-gnu
canonical=0
shown=20
excludes=()
corpus=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --exclude ) [[ $# -ge 2 ]] || die '--exclude needs a name'; excludes+=("$2"); shift 2 ;;
    --mode ) [[ $# -ge 2 ]] || die '--mode needs a fobos mode'; mode=$2; shift 2 ;;
    --canonical ) canonical=1; shift ;;
    --failures ) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die '--failures needs a number'; shown=$2; shift 2 ;;
    -h | --help ) usage; exit 0 ;;
    -* ) die "unknown option $1 (--help)" ;;
    * ) [[ -z "$corpus" ]] || die 'one ROOT only'; corpus=$1; shift ;;
  esac
done
[[ -n "$corpus" ]] || die 'no ROOT given (--help)'
[[ -d "$corpus" ]] || die "no directory $corpus"
corpus=$(cd "$corpus" && pwd)

# the extensions of the GFM and VitePress sets (the anchors before the attributes: a lone {#id} is theirs)
extensions=(table strikethrough tasklist autolink alert footnote
            container math frontmatter anchor attrs import toc fence_title)
out=build/corpus/$mode
driver=$out/baruch_spec_driver
work=build/corpus/out
log=$(fobis build --mode "$mode" --target src/tests/spec/baruch_spec_driver.F90 --build-dir "$out/" 2>&1) || {
  printf '%s\n' "$log" >&2; die "the driver does not build with --mode $mode"; }
[[ -x "$driver" ]] || die "no driver $driver"
rm -rf "${work:?}" && mkdir -p "$work" || die "cannot create $work"

# the pages, repository by repository (an excluded repository is skipped before anything under it is read)
pages=$work/pages.txt
: > "$pages"
repositories=0
for repo in "$corpus"/*/; do
  repo=${repo%/}
  name=$(basename "$repo")
  skip=0
  for e in "${excludes[@]}"; do [[ "$name" == "$e" ]] && skip=1; done
  [[ $skip -eq 0 && -d "$repo/docs" ]] || continue
  before=$(wc -l < "$pages")
  find "$repo/docs" \( -name node_modules -o -name dist -o -name api -o -name third_party -o -name .vitepress \) -prune \
       -o -type f -name '*.md' -print | LC_ALL=C sort >> "$pages"
  [[ $(wc -l < "$pages") -gt $before ]] && repositories=$((repositories + 1))
done
total=$(wc -l < "$pages")
[[ $total -gt 0 ]] || die "no page under $corpus/*/docs"
n=0
while IFS= read -r page; do
  n=$((n + 1))
  printf '%s\t%s/%05d.md\n' "$page" "$work" "$n"
done < "$pages" > "$work/list.tsv"

options=(--roundtrip)
[[ $canonical -eq 1 ]] && options+=(--canonical)
for e in "${extensions[@]}"; do options+=(--extension "$e"); done
crashes=0
: > "$work/crashes.txt"
: > "$work/errors.txt"
"$driver" "${options[@]}" --list "$work/list.tsv" 2>> "$work/errors.txt"
if [[ $? -gt 1 ]]; then # the driver died: page by page, so that each crash is the page's
  : > "$work/errors.txt"
  n=0
  while IFS= read -r record; do
    n=$((n + 1))
    printf '%s\n' "$record" > "$work/one.tsv"
    "$driver" "${options[@]}" --list "$work/one.tsv" 2>> "$work/errors.txt"
    if [[ $? -gt 1 ]]; then
      crashes=$((crashes + 1))
      sed -n "${n}p" "$pages" >> "$work/crashes.txt"
      rm -f "$(printf '%s/%05d.md' "$work" "$n")" "$(printf '%s/%05d.md.fail' "$work" "$n")"
    fi
  done < "$work/list.tsv"
fi
errors=$(grep -c '^baruch_spec_driver: .*\.md: ' "$work/errors.txt" 2>/dev/null)
fails=0
identical=0
: > "$work/failures.txt"
n=0
while IFS= read -r page; do
  n=$((n + 1))
  written=$(printf '%s/%05d.md' "$work" "$n")
  if [[ -f "$written.fail" ]]; then
    fails=$((fails + 1))
    printf '%s: %s\n' "${page#"$corpus"/}" "$(head -c 300 "$written.fail")" >> "$work/failures.txt"
  elif [[ -f "$written" ]] && cmp -s "$page" "$written"; then
    identical=$((identical + 1))
  fi
done < "$pages"
equal=$((total - fails - errors - crashes))
style=recorded
[[ $canonical -eq 1 ]] && style=canonical
if [[ $fails -gt 0 ]]; then head -n "$shown" "$work/failures.txt"; fi
if [[ $errors -gt 0 ]]; then grep '^baruch_spec_driver: .*\.md: ' "$work/errors.txt" | head -n "$shown"; fi
if [[ $crashes -gt 0 ]]; then sed 's/^/crash: /' "$work/crashes.txt"; fi
printf 'corpus: %d pages in %d repositories under %s (%s)\n' "$total" "$repositories" "$corpus" \
       "$( [[ ${#excludes[@]} -gt 0 ]] && printf 'excluded: %s' "${excludes[*]}" || printf 'nothing excluded' )"
printf 'corpus: %d/%d round trip (%s): %d inequalities, %d errors, %d crashes\n' "$equal" "$total" "$style" "$fails" \
       "$errors" "$crashes"
awk -v i="$identical" -v t="$total" -v s="$style" \
    'BEGIN { printf "corpus: byte-identical (%s style): %d/%d (%.1f%%)\n", s, i, t, 100 * i / t }'
[[ $fails -eq 0 && $errors -eq 0 && $crashes -eq 0 ]] || exit 1
exit 0
