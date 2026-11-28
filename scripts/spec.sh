#!/usr/bin/env bash
# Run a conformance suite: build the driver, render every example, compare with the expected HTML (plan
# szaghi/BARUCH#1, step 1.4; reference page docs/reference/conformance.md); or round-trip every example (step 3.2).
#
# Usage: bash scripts/spec.sh [OPTIONS] SUITE... [OPTIONS]      (options and suites in any order)
#
# SUITE    a suite of scripts/spec/fixtures.py (`python3 -I scripts/spec/fixtures.py --list`), or `all` for every one.
#          A suite is a name bound, in that one registry, to its pinned source, its fixtures directory
#          (src/tests/spec/<dir>/: index.tsv and examples/NNNN.md, NNNN.html) and the extensions it needs. Suites,
#          named by family and feature: commonmark (CommonMark 0.31.2, the core alone); gfm-table, gfm-strikethrough,
#          gfm-tasklist, gfm-autolink, gfm-alert, gfm-footnote, gfm-footnote-regression; vp-container, vp-math,
#          vp-frontmatter, vp-anchor, vp-attrs, vp-import, vp-toc, vp-fence-title; md4c-underline. A new suite is an
#          entry of the registry: spec.sh runs it with no change here.
#
# Options
#   --mode MODE      fobos mode that compiles the driver (default tests-gnu; tests-nvf, tests-intel, the -debug
#                    ones). The driver alone is built (--target), into build/spec/MODE/ (--build-dir): exe/ and the
#                    other compilers' objects are never touched.
#   --no-build       run the driver already built for MODE.
#   --blocks-only    count only the examples with no inline syntax (the rule: scripts/spec/compare.py), size printed.
#   --failures N     show the Markdown and the normalised diff of the first N failing examples of each suite.
#   --roundtrip      (plan step 3.2) instead of the HTML: parse each example, write it back as Markdown, parse that,
#                    compare the two trees (markdown_document%equal). The written Markdown goes to
#                    build/spec/MODE/SUITE/roundtrip[-canonical]/NNNN.md, a difference to NNNN.md.fail; compare.py
#                    lists each failure (example number, path of the first differing node, what differs), the counts,
#                    and the byte-identical rate of the recorded style; the last lines are
#                    "SUITE: P/T round trip (recorded|canonical) (E exact)" and "SUITE: byte-identical ...".
#   --canonical      with --roundtrip: the writer ignores the recorded style (the canonical style).
#   --extensions L   run every suite with the extensions of the comma-separated list L instead of its own (`gfm`: the
#                    six GFM extensions, table,strikethrough,tasklist,autolink,alert,footnote; `vitepress`: the eight
#                    VitePress ones, container,math,frontmatter,anchor,attrs,import,toc,fence_title): plan gates G5 and
#                    G6, the extensions together.
#   -h, --help       this text.
#
# For each suite the driver (src/tests/spec/baruch_spec_driver.F90) gets one `--extension NAME` per extension of
# the suite and `--list build/spec/MODE/SUITE/list-html.tsv` (one "INPUT<TAB>OUTPUT" per example; list-roundtrip.tsv
# or list-roundtrip-canonical.tsv for a round trip); it writes build/spec/MODE/SUITE/html/NNNN.html, emptied first. scripts/spec/compare.py then prints passed/total per section
# and overall; the last line of each suite is "SUITE: P/T passed (E exact)".
#
# Exit status: 0 when every suite ran (whatever the count: the count is the result, compared by the plan's gates),
# 1 when the driver reported an error on an example (the counts are printed anyway), 2 on a usage or build error.
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root" || exit 2

usage() { sed -n '2,/^$/{s/^# \{0,1\}//;p}' "${BASH_SOURCE[0]}"; }
die() { printf 'spec.sh: %s\n' "$1" >&2; exit 2; }

mode=tests-gnu
build=1
compare_opts=()
names=()
roundtrip=0
canonical=0
override=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode ) [[ $# -ge 2 ]] || die '--mode needs a fobos mode'; mode=$2; shift 2 ;;
    --no-build ) build=0; shift ;;
    --blocks-only ) compare_opts+=(--blocks-only); shift ;;
    --failures ) [[ $# -ge 2 && "$2" =~ ^[0-9]+$ ]] || die '--failures needs a number'
                 compare_opts+=(--failures "$2"); shift 2 ;;
    --roundtrip ) roundtrip=1; shift ;;
    --canonical ) canonical=1; shift ;;
    --extensions ) [[ $# -ge 2 ]] || die '--extensions needs a list'; override=$2; shift 2 ;;
    -h | --help ) usage; exit 0 ;;
    -* ) die "unknown option $1 (--help)" ;;
    * ) names+=("$1"); shift ;;
  esac
done
[[ ${#names[@]} -gt 0 ]] || die 'no suite given (--help)'
[[ $canonical -eq 0 || $roundtrip -eq 1 ]] || die '--canonical needs --roundtrip'
driver_opts=()
subdir=html
outext=html
if [[ $roundtrip -eq 1 ]]; then
  driver_opts+=(--roundtrip); compare_opts+=(--roundtrip); subdir=roundtrip; outext=md
  if [[ $canonical -eq 1 ]]; then
    driver_opts+=(--canonical); compare_opts+=(--canonical); subdir=roundtrip-canonical
  fi
fi

# the registry: NAME<TAB>DIRECTORY<TAB>EXTENSIONS
declare -A suite_dir suite_ext
registry=()
while IFS=$'\t' read -r name dir ext; do
  registry+=("$name"); suite_dir[$name]=$dir; suite_ext[$name]=$ext
done < <(python3 -I scripts/spec/fixtures.py --list) || die 'cannot read the suites of scripts/spec/fixtures.py'
suites=()
for name in "${names[@]}"; do
  if [[ "$name" == all ]]; then
    suites+=("${registry[@]}")
  elif [[ -n "${suite_dir[$name]:-}" ]]; then
    suites+=("$name")
  else
    die "unknown suite $name (suites: ${registry[*]}, all)"
  fi
done

out=build/spec/$mode
driver=$out/baruch_spec_driver
if [[ $build -eq 1 ]]; then
  log=$(fobis build --mode "$mode" --target src/tests/spec/baruch_spec_driver.F90 --build-dir "$out/" 2>&1) || {
    printf '%s\n' "$log" >&2; die "the driver does not build with --mode $mode"; }
fi
[[ -x "$driver" ]] || die "no driver $driver (build it: drop --no-build)"

status=0
for name in "${suites[@]}"; do
  dir=${suite_dir[$name]}
  work=$out/$name
  if ! { rm -rf "${work:?}/$subdir" && mkdir -p "$work/$subdir"; }; then die "cannot create $work/$subdir"; fi
  # one example per line of the index, after its header: the number is the file name on four digits
  tail -n +2 "$dir/index.tsv" | while IFS=$'\t' read -r number _; do
    printf -v stem '%04d' "$((10#$number))"
    printf '%s\t%s\n' "$dir/examples/$stem.md" "$work/$subdir/$stem.$outext"
  done > "$work/list-$subdir.tsv"
  extension_opts=()
  list=${suite_ext[$name]}
  if [[ -n "$override" ]]; then # the families' names stand for their extensions
    list=,$override,
    list=${list//,gfm,/,table,strikethrough,tasklist,autolink,alert,footnote,}
    list=${list//,vitepress,/,container,math,frontmatter,anchor,attrs,import,toc,fence_title,}
    list=${list#,}
    list=${list%,}
  fi
  if [[ "$list" != - ]]; then
    IFS=, read -r -a exts <<< "$list"
    for e in "${exts[@]}"; do extension_opts+=(--extension "$e"); done
  fi
  if ! "$driver" "${extension_opts[@]}" "${driver_opts[@]}" --list "$work/list-$subdir.tsv"; then
    printf 'spec.sh: %s: the driver reported errors (above); those examples have no output and fail\n' "$name" >&2
    status=1
  fi
  python3 -I scripts/spec/compare.py --suite "$name" --actual "$work/$subdir" "${compare_opts[@]}" || die 'compare.py failed'
done
exit $status
