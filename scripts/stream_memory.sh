#!/usr/bin/env bash
# The streaming writer's memory while writing a long table (plan step 4.1): `baruch_test_stream rows N FILE` writes a
# table of N rows into FILE, printing its resident set size (VmRSS of /proc/self/status, Linux) every N/10 rows. The
# memory must be constant: the samples after the first (the first flush allocates the buffers) within LIMIT kB of each
# other. The file must hold the N rows. Timing and memory checks live here, not in scripts/run_tests.sh, which stays
# deterministic.
#
# Usage: bash scripts/stream_memory.sh [--exe-dir DIR] [--rows N] [--limit KB]
#   --exe-dir DIR  directory of the test binaries (default exe: a tests mode built, e.g. fobis build --mode tests-gnu)
#   --rows N       rows (default 1000000)
#   --limit KB     the samples' spread allowed (default 1024)
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
exe_dir=$root/exe
rows=1000000
limit=1024
while [[ $# -gt 0 ]]; do
  case "$1" in
    --exe-dir) exe_dir=$2; shift 2 ;;
    --rows) rows=$2; shift 2 ;;
    --limit) limit=$2; shift 2 ;;
    *) echo "stream_memory: unknown argument $1" >&2; exit 2 ;;
  esac
done
exe=$exe_dir/baruch_test_stream
[ -x "$exe" ] || { echo "stream_memory: no $exe (build a tests mode first)" >&2; exit 2; }
[ -r /proc/self/status ] || { echo "stream_memory: no /proc/self/status (Linux only)" >&2; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
start=$(date +%s.%N)
"$exe" rows "$rows" "$tmp/rows.md" > "$tmp/samples.txt"
end=$(date +%s.%N)
lines=$(wc -l < "$tmp/rows.md")
# the heading, a blank line, the header and the delimiter row, then the rows
expected_lines=$((rows + 4))
awk -v limit="$limit" -v rows="$rows" -v lines="$lines" -v expected="$expected_lines" -v t0="$start" -v t1="$end" '
  $1 == "rows" && $3 == "rss_kb" { n++; kb[n] = $4 }
  END {
    if (n < 2) { print "stream_memory: fewer than 2 samples"; exit 1 }
    lo = kb[2]; hi = kb[2]
    for (i = 2; i <= n; i++) { if (kb[i] < lo) lo = kb[i]; if (kb[i] > hi) hi = kb[i] }
    printf "stream_memory: %d rows in %.2f s; RSS first %d kB, then %d..%d kB (spread %d kB, limit %d kB); %d lines\n", \
           rows, t1 - t0, kb[1], lo, hi, hi - lo, limit, lines
    if (lo < 0) { print "stream_memory: RSS unknown"; exit 1 }
    if (hi - lo > limit) { print "stream_memory: FAIL, the memory grows"; exit 1 }
    if (lines != expected) { printf "stream_memory: FAIL, %d lines expected\n", expected; exit 1 }
    print "stream_memory: ok"
  }' "$tmp/samples.txt"
