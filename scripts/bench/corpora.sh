# The benchmark corpora, shared by scripts/bench.sh and scripts/profile.sh (sourced, not run).
#
# make_corpora DIR DOCS [EXCLUDE...]
#   writes into DIR: spec.md, the CommonMark 0.31.2 specification (src/tests/spec/commonmark-0.31.2/spec.txt, checked
#   against its pinned SHA-256); generated.md, the 10 MB synthetic document (scripts/bench/generate.py, seed 20261128);
#   with DOCS (a directory, '' for none) docs.md, every hand-written page under DOCS/<repository>/docs (as
#   scripts/corpus.sh lists them) concatenated in that order, the repositories named EXCLUDE left out entirely.
#   Sets `corpora` (spec generated, then docs docs+ext with DOCS) and `pages` (the pages of docs.md, 0 without DOCS).
#   Returns 1 with a message on standard error when a corpus cannot be made. Run from the repository root. Each file
#   is written aside and then renamed, so that a run reading it at the same time (another profile.sh) never sees it
#   half written.
make_corpora() {
  local dir=$1 docs=$2 repo name skip e page
  shift 2
  mkdir -p "$dir" || { printf 'cannot create %s\n' "$dir" >&2; return 1; }
  # the specification, pinned (https://raw.githubusercontent.com/commonmark/commonmark-spec/0.31.2/spec.txt, CC-BY-SA 4.0)
  local spec=src/tests/spec/commonmark-0.31.2/spec.txt
  [[ "$(sha256sum "$spec" 2>/dev/null | cut -d' ' -f1)" == 257c41ad946f7a1414a499aca402a1aa8fdac3678532266611348c1cf54f4b80 ]] \
    || { printf '%s is not the pinned CommonMark 0.31.2 specification\n' "$spec" >&2; return 1; }
  cp "$spec" "$dir/spec.md.$$" && mv "$dir/spec.md.$$" "$dir/spec.md" \
    || { printf 'cannot copy the specification\n' >&2; return 1; }
  python3 -I scripts/bench/generate.py "$dir/generated.md.$$" > /dev/null && mv "$dir/generated.md.$$" "$dir/generated.md" \
    || { printf 'the generator failed\n' >&2; return 1; }
  corpora=(spec generated)
  pages=0
  [[ -n "$docs" ]] || return 0
  [[ -d "$docs" ]] || { printf 'no directory %s\n' "$docs" >&2; return 1; }
  docs=$(cd "$docs" && pwd)
  : > "$dir/docs.md.$$"
  for repo in "$docs"/*/; do
    repo=${repo%/}
    name=$(basename "$repo")
    skip=0
    for e in "$@"; do [[ "$name" == "$e" ]] && skip=1; done
    [[ $skip -eq 0 && -d "$repo/docs" ]] || continue
    while IFS= read -r page; do
      cat "$page" >> "$dir/docs.md.$$" && printf '\n\n' >> "$dir/docs.md.$$"
      pages=$((pages + 1))
    done < <(find "$repo/docs" \( -name node_modules -o -name dist -o -name api -o -name third_party \
                                  -o -name .vitepress \) -prune -o -type f -name '*.md' -print | LC_ALL=C sort)
  done
  [[ $pages -gt 0 ]] || { printf 'no page under %s/*/docs\n' "$docs" >&2; return 1; }
  mv "$dir/docs.md.$$" "$dir/docs.md" || { printf 'cannot write %s/docs.md\n' "$dir" >&2; return 1; }
  corpora+=(docs docs+ext)
}
