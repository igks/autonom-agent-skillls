#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-tick: results, failures, cooldown, pause and a failed fetch.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
make_repo
echo "$T/app|.plan/PLAN_a.md" > "$AGENT_HOME/repos.txt"
COOLDOWN="$STATE/cooldown-until"

start_over() { rm -f "$STATE"/* "$T/runs" "$T/notes" "$T/agent.sh"; }

# --- result line
result_of() {   # <name> <expected result, empty for none> <agent output>
  start_over
  printf '%s\n' "$3" > "$T/output"
  agent_does "cat '$T/output'"
  tick
  if [ -n "$2" ]; then check "result: $1" "[ \"\$(state result)\" = $2 ]"
  else check "result: $1" '[ "$(state result)" = FAILED ]'; fi
}
result_of "plain" WAITING "AGENT_RESULT: WAITING"
result_of "in backticks" DONE '`AGENT_RESULT: DONE`'
result_of "in bold" FIXED '**AGENT_RESULT: FIXED**'
result_of "last one wins" BLOCKED $'AGENT_RESULT: DONE\nAGENT_RESULT: BLOCKED'
result_of "inside a sentence does not count" "" "I will print AGENT_RESULT: DONE later"
result_of "unknown word does not count" "" "AGENT_RESULT: MAYBE"

# --- which states run
start_over; agent_does 'echo "AGENT_RESULT: DONE"'; tick; tick
check "DONE: does not run again, one message" '[ "$(runs)" = 1 ] && [ "$(notes)" = 1 ]'
start_over; agent_does 'echo "AGENT_RESULT: BLOCKED"'; tick; tick
check "BLOCKED: does not run again, one message" '[ "$(runs)" = 1 ] && [ "$(notes)" = 1 ]'

# --- models
start_over; agent_does '[ "$model" = model-2 ] && echo "AGENT_RESULT: WAITING"'; tick
check "second model is tried when the first gives no result" \
  '[ "$(paste -sd" " "$T/runs")" = "model-1 model-2" ] && [ "$(state result)" = WAITING ] && [ ! -e "$COOLDOWN" ]'

# --- failures
start_over; agent_does 'echo oops'; tick
check "all models fail: counted, cooldown starts" '[ "$(state fails)" = 1 ] && [ -e "$COOLDOWN" ]'
tick
check "nothing runs during the cooldown" '[ "$(runs)" = 2 ]'
echo 1 > "$COOLDOWN"; tick
check "runs again after the cooldown" '[ "$(runs)" = 4 ] && [ "$(state fails)" = 2 ]'
echo 1 > "$COOLDOWN"; tick
check "third failure: PAUSED, one message" '[ "$(state result)" = PAUSED ] && [ "$(notes)" = 1 ]'
echo 1 > "$COOLDOWN"; tick
check "PAUSED: waits" '[ "$(runs)" = 6 ]'
echo 1 > "$STATE/app.until"; agent_does 'echo "AGENT_RESULT: WAITING"'; tick
check "PAUSED: tries again after the wait" '[ "$(runs)" = 7 ] && [ "$(state result)" = WAITING ] && [ "$(state fails)" = 0 ]'

start_over; agent_does 'echo "Error 429: too many requests"'; tick
check "rate limit: cooldown, not counted as a failure" '[ -e "$COOLDOWN" ] && [ -z "$(state fails)" ] && [ "$(state result)" = FAILED ]'

start_over; agent_does 'git commit -q --allow-empty -m "P1-1: task"'; tick
check "killed after a commit: progress, not a failure" \
  '[ "$(runs)" = 1 ] && [ "$(state result)" = FAILED ] && [ -z "$(state fails)" ] && [ ! -e "$COOLDOWN" ]'
check "the commit is kept" '[ "$(git -C "$T/app" log -1 --format=%s)" = "P1-1: task" ]'

# --- clean, up-to-date folder
start_over; echo junk > "$T/app/junk"; agent_does '[ ! -e junk ] && echo "AGENT_RESULT: WAITING"'; tick
check "leftover files are removed before a run" '[ "$(state result)" = WAITING ]'

start_over; echo 1 > "$STATE/app.fails"; git -C "$T/app" remote set-url origin "$T/gone.git"; tick
check "failed fetch: agent is not started" '[ "$(runs)" = 0 ]'
check "failed fetch: not counted, no cooldown" '[ "$(state fails)" = 1 ] && [ ! -e "$COOLDOWN" ]'
git -C "$T/app" remote set-url origin "$T/remote.git"

start_over; agent_does "git remote set-url origin '$T/gone.git'"; tick
check "fetch fails after a run: no other model, not counted" '[ "$(runs)" = 1 ] && [ -z "$(state fails)" ] && [ ! -e "$COOLDOWN" ]'
git -C "$T/app" remote set-url origin "$T/remote.git"

finish
