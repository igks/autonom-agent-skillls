#!/usr/bin/env bash
# Runs all tests at the same time. Safe to run anywhere: they use temporary folders and
# stand-ins, never your repos, GitHub, an agent or Telegram.
#
#   tests/run.sh          failures and a summary
#   tests/run.sh -v       every check
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

for tool in git jq curl python3 flock; do
  command -v "$tool" > /dev/null || { echo "missing: $tool" >&2; exit 1; }
done

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
declare -A pids
for test in test-*.sh; do
  timeout 120 bash "$test" > "$out/$test" 2>&1 &
  pids[$test]=$!
done

status=0
for test in test-*.sh; do
  if wait "${pids[$test]}"; then
    echo "ok    $test  $(tail -1 "$out/$test")"
    if [ "${1:-}" = -v ]; then grep '^ok' "$out/$test" | sed 's/^/      /'; fi
  else
    status=1
    echo "FAIL  $test"
    sed 's/^/      /' "$out/$test"
  fi
done
exit "$status"
