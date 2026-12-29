#!/usr/bin/env bash
# Run every tests/**/test_*.lua through scripts/run_test.py (lupa, Lua 5.1).
# Usage: bash scripts/test.sh        # JOBS=1 runs one file at a time (default 4)
# The files that measure time (os.clock) run last, one at a time, with nothing else of this
# script beside them. Another busy program can still push them over their limits.
# Prints each failure and "N passed, M failed"; exits 1 on any failure.

set -uo pipefail
cd "$(dirname "$0")/.."

export PYTHON="${PYTHON:-python}"
OUT="$(mktemp -d)" || exit 1
export OUT
trap 'rm -rf "$OUT"' EXIT

# One output file per failing test, so parallel failures do not mix; a pass leaves only its mark.
run_file() {
  local log="$OUT/$1"
  mkdir -p "${log%/*}"
  if "$PYTHON" scripts/run_test.py "$1" >"$log.log" 2>&1; then
    mv "$log.log" "$log.pass"
  fi
}
export -f run_file

files="$(find tests -type f -name 'test_*.lua' | sort)"
timed="$(printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 grep -l 'os\.clock')"
printf '%s\n' "$files" | grep -vxF "$timed" | tr '\n' '\0' | xargs -0 -n 1 -P "${JOBS:-4}" bash -c 'run_file "$1"' _
printf '%s\n' "$timed" | tr '\n' '\0' | xargs -0 -n 1 bash -c 'run_file "$1"' _

# Counted against the list, so a file that never ran is a failure too.
passed=0
failed=0
while IFS= read -r test_file; do
  log="$OUT/$test_file"
  if [[ -e "$log.pass" ]]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    # run_test.py names the file itself, unless it never started or died.
    grep -qs '^FAIL ' "$log.log" || echo "FAIL $test_file: did not finish"
    cat "$log.log" 2>/dev/null
  fi
done <<<"$files"

echo "${passed} passed, ${failed} failed"
if [[ "$failed" -gt 0 ]]; then
  exit 1
fi
