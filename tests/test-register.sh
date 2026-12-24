#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-register: which plans are accepted.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
make_repo
cd "$T/app" || exit 1
REGISTRY="$AGENT_HOME/repos.txt"

rejected() {
  local name=$1 reason=$2 out rc
  shift 2
  out=$("$AGENT_HOME/agent-register" "$@" 2>&1); rc=$?
  check "$name" '[ $rc -ne 0 ] && [ ! -s "$REGISTRY" ] && grep -q "$reason" <<< "$out"'
}

rejected "missing plan" "plan not found" .plan/PLAN_a.md
mkdir .plan; echo a > .plan/PLAN_a.md
rejected "untracked plan" "not tracked" .plan/PLAN_a.md
git add .plan
rejected "staged plan" "uncommitted changes" .plan/PLAN_a.md
git commit -qm plan
rejected "unpushed plan" "not pushed" .plan/PLAN_a.md
git push -q origin main
echo b >> .plan/PLAN_a.md
rejected "modified plan" "uncommitted changes" .plan/PLAN_a.md
git checkout -q .
rejected "plan not on the base branch" "not on origin/other" .plan/PLAN_a.md . other
git remote set-url origin "$T/gone.git"
rejected "remote can't be reached" "can't fetch" .plan/PLAN_a.md
git remote set-url origin "$T/remote.git"

out=$("$AGENT_HOME/agent-register" .plan/PLAN_a.md 2>&1); rc=$?
check "pushed plan is accepted" '[ $rc = 0 ] && grep -qxF "$T/app|.plan/PLAN_a.md" "$REGISTRY"'
check "warns that uncommitted work is deleted" 'grep -q WARNING <<< "$out"'

"$AGENT_HOME/agent-register" .plan/PLAN_a.md > /dev/null 2>&1
check "registering again keeps one line" '[ "$(wc -l < "$REGISTRY")" = 1 ]'

echo BLOCKED > "$STATE/app.result"
"$AGENT_HOME/agent-register" --reset > /dev/null
check "--reset clears the state" '[ ! -e "$STATE/app.result" ] && [ -s "$REGISTRY" ]'
"$AGENT_HOME/agent-register" --remove > /dev/null
check "--remove takes the repo out" '[ ! -s "$REGISTRY" ]'

finish
