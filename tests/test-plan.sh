#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-plan: planning records, plan PRs, and starting a plan when its PR is merged.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
make_repo
APP="$T/app"
REGISTRY="$AGENT_HOME/repos.txt"
RECORD="$STATE/planning/app"
PLAN=.plan/PLAN_a.md
LOG="$AGENT_HOME/logs/tick.log"
touch "$REGISTRY"

plan_cmd() { "$AGENT_HOME/agent-plan" "$@" > "$T/out" 2>&1; }
record() { cat "$RECORD/$1" 2> /dev/null; }
make_record() {   # <status> <plan> [pr]
  mkdir -p "$RECORD"
  echo "$1" > "$RECORD/status"; echo "$2" > "$RECORD/plan"; echo "${3:-1}" > "$RECORD/pr"
  echo main > "$RECORD/base"; echo "$APP" > "$RECORD/dir"
}
pr_count() { jq length "$T/api/prs"; }
set_pr() { jq --arg s "$1" 'map(.state = $s)' "$T/api/prs" > "$T/prs.new" && mv "$T/prs.new" "$T/api/prs"; }
write_plan() {   # <file>
  mkdir -p "$APP/.plan"
  cat > "$APP/$1" <<'PLAN'
# Plan: rate limits

## 1. Goal and scope
**Goal:** limit `login` to $5 a minute.
**Out of scope:** the rest.

## 3. Decision log
| ID | Decision | Default | Status |
|----|----------|---------|--------|
| D-1 | Where to count | Redis | OPEN |
| D-2 | Status code | 429 | DECIDED 2026-01-01 |

## 4. Phase 1 — Count requests
## 5. Phase 2: Tell the user
PLAN
}
# A new repo and no plans, PRs, records or runs.
start_over() {
  rm -rf "$T/app" "$T/remote.git" "$T/other" "$STATE" "$T/runs" "$T/notes" "$T/prompt" "$T/agent.sh" "$LOG"
  rm -f "$T/api/down" "$T/api/no-create"
  mkdir -p "$STATE"; : > "$REGISTRY"; echo '[]' > "$T/api/prs"
  make_repo
}
# What the owner does on GitHub: normal, squash or rebase merge of plan/a.
merge_pr() {
  rm -rf "$T/other"; git clone -q "$T/remote.git" "$T/other"
  (
    cd "$T/other" || exit 1
    git commit -q --allow-empty -m "other work"
    case "${1:-merge}" in
      merge) git merge -q --no-ff -m merge origin/plan/a ;;
      squash) git merge -q --squash origin/plan/a > /dev/null && git commit -qm squash ;;
      rebase) git cherry-pick origin/plan/a > /dev/null ;;
    esac
    git push -q origin main; git push -q origin --delete plan/a
  )
  set_pr MERGED
}

# --- records and locks
agent_does 'echo "AGENT_RESULT: WAITING"'
echo "$APP|$PLAN" > "$REGISTRY"
"$AGENT_HOME/agent-status" > "$T/before"
check "no records: agent-status shows no planning table" '! grep -q PLANNING "$T/before"'
make_record CHATTING "$PLAN"; tick
check "CHATTING: the loop leaves the repo alone" '[ "$(runs)" = 0 ]'
echo '[{"number": 1, "state": "OPEN", "headRefName": "plan/a", "createdAt": "2026-01-01"}]' > "$T/api/prs"
make_record PR_OPEN "$PLAN"; tick
check "PR_OPEN: the loop leaves the repo alone" '[ "$(runs)" = 0 ]'
"$AGENT_HOME/agent-status" > "$T/after"
check "agent-status lists the plan PR" 'grep -E "^app +PR_OPEN +#1 " "$T/after" > /dev/null && grep -q "^app .*START" "$T/after"'
"$AGENT_HOME/agent-register" --reset "$APP" > /dev/null
"$AGENT_HOME/agent-register" --remove "$APP" > /dev/null
check "--reset and --remove keep the record" '[ "$(record status)" = PR_OPEN ]'
echo "$APP|$PLAN" > "$REGISTRY"; make_record MERGED .plan/PLAN_next.md; tick
check "MERGED: an active plan keeps running" '[ "$(runs)" = 1 ]'
start_over; agent_does 'echo "AGENT_RESULT: WAITING"'

git clone -q "$T/remote.git" "$T/second"
printf '%s\n' "$APP|$PLAN" "$T/second|$PLAN" > "$REGISTRY"
mkdir -p "$STATE/locks"
flock "$STATE/locks/app" "$AGENT_HOME/agent-tick.sh"
check "a repo in use is skipped, others run" '[ "$(runs)" = 1 ] && [ ! -e "$STATE/app.result" ] && [ -e "$STATE/second.result" ]'
tick
check "it runs on the next tick" '[ "$(state result)" = WAITING ]'
agent_does 'flock -n "$AGENT_HOME/state/locks/$(basename "$PWD")" true || echo held > "$AGENT_HOME/held"; echo "AGENT_RESULT: WAITING"'
rm "$STATE/app.result"; tick
check "the repo is locked while the agent works" '[ -e "$AGENT_HOME/held" ]'
rm -rf "$T/second"

# --- publish: refusals change nothing
snapshot() {
  git -C "$APP" status --porcelain -uall; git -C "$APP" for-each-ref refs/heads; git -C "$APP" symbolic-ref HEAD
  git -C "$T/remote.git" for-each-ref; find "$STATE/planning" -type f -exec cat {} + 2> /dev/null; cat "$T/api/prs"
  find "$APP" -path "$APP/.git" -prune -o -type f -exec md5sum {} +
}
refused() {   # <name> <reason> <args...>
  local name=$1 reason=$2 rc before after
  shift 2
  before=$(snapshot); plan_cmd publish "$@"; rc=$?; after=$(snapshot)
  check "refused: $name" '[ $rc -ne 0 ] && grep -q "$reason" "$T/out" && [ "$before" = "$after" ]'
}
start_over
refused "missing plan" "plan not found" "$PLAN" "$APP"
write_plan "$PLAN"
refused "path outside the repo" "inside the repo" ../PLAN_a.md "$APP"
echo x > "$APP/work.txt"
refused "other uncommitted files" "work.txt" "$PLAN" "$APP"
rm "$APP/work.txt"; echo .plan > "$APP/.git/info/exclude"
refused "ignored plan" "ignored by git" "$PLAN" "$APP"
: > "$APP/.git/info/exclude"
echo "$APP|.plan/PLAN_old.md" > "$REGISTRY"
refused "repo without a finished plan" "busy" "$PLAN" "$APP"
echo WAITING > "$STATE/app.result"
refused "repo waiting for review" "busy" "$PLAN" "$APP"
echo "/elsewhere/app|$PLAN" > "$REGISTRY"
refused "same folder name registered elsewhere" "also named" "$PLAN" "$APP"
: > "$REGISTRY"
make_record PR_OPEN .plan/PLAN_b.md 7
refused "plan PR already open" "#7" "$PLAN" "$APP"
rm -r "$RECORD"
flock "$STATE/locks/app" "$AGENT_HOME/agent-plan" publish "$PLAN" "$APP" > "$T/out" 2>&1
check "refused: folder in use" 'grep -q "in use" "$T/out" && [ "$(pr_count)" = 0 ]'
git -C "$APP" commit -q --allow-empty -m local
refused "unpushed commits on main" "not on GitHub" "$PLAN" "$APP"
git -C "$APP" reset -q --hard origin/main
echo '[{"number": 1, "state": "CLOSED", "headRefName": "plan/a", "createdAt": "2026-01-01", "isCrossRepository": false}]' > "$T/api/prs"
git -C "$APP" push -q origin main:plan/a
refused "name of an earlier plan PR" "another name" "$PLAN" "$APP"
git -C "$APP" push -q origin --delete plan/a; echo '[]' > "$T/api/prs"
git -C "$APP" remote set-url origin "$T/gone.git"
refused "remote can't be reached" "fetch" "$PLAN" "$APP"
git -C "$APP" remote set-url origin "$T/remote.git"

# --- publish
rm -rf "$T/other"; git clone -q "$T/remote.git" "$T/other"
git -C "$T/other" commit -q --allow-empty -m newer; git -C "$T/other" push -q origin main
mkdir "$T/tmp"
TMPDIR="$T/tmp" plan_cmd publish "$PLAN" "$APP"; rc=$?
check "no errors and no temporary files left" '! grep -qE "unbound|line [0-9]+:" "$T/out" && [ -z "$(ls -A "$T/tmp")" ]'
remote() { git -C "$T/remote.git" "$@"; }
check "published" '[ $rc = 0 ] && grep -q "https://github.com/owner/app/pull/1" "$T/out" && [ "$(pr_count)" = 1 ]'
check "one commit with only the plan, on the newest main" \
  '[ "$(remote log --format=%s main..plan/a)" = "plan: rate limits" ] && [ "$(remote diff --name-only main plan/a)" = "$PLAN" ] && [ "$(remote rev-parse plan/a^)" = "$(remote rev-parse main)" ]'
check "PR title, branch and base" '[ "$(jq -r ".[0] | [.title, .headRefName, .baseRefName] | join(\"|\")" "$T/api/prs")" = "Plan: rate limits|plan/a|main" ]'
check "PR body: goal, phases, open decisions, what merging does" \
  'grep -qF "limit \`login\` to \$5 a minute." "$T/api/body" && grep -q "1.*Count requests" "$T/api/body" && grep -q "2.*Tell the user" "$T/api/body" && grep -q "D-1.*Where to count.*Redis" "$T/api/body" && ! grep -q D-2 "$T/api/body" && grep -qi "merg.*phase 1" "$T/api/body"'
check "record is complete" '[ "$(record status) $(record pr) $(record plan) $(record base) $(record dir)" = "PR_OPEN 1 $PLAN main $APP" ]'
check "folder is clean, on main, without a leftover branch" \
  '[ -z "$(git -C "$APP" status --porcelain)" ] && [ "$(git -C "$APP" branch --format="%(refname:short)")" = main ]'

start_over; write_plan "$PLAN"
echo "$APP|.plan/PLAN_old.md" > "$REGISTRY"; echo DONE > "$STATE/app.result"
(cd "$APP" && "$AGENT_HOME/agent-plan" publish "./$PLAN" > "$T/out" 2>&1)
check "a repo with a finished plan is accepted, from its own folder" '[ "$(record status)" = PR_OPEN ] && [ "$(record plan)" = "$PLAN" ]'

# --- publish: failures can be repeated
kept() { [ -f "$APP/$PLAN" ] && grep -q "rate limits" "$APP/$PLAN" && [ "$(git -C "$APP" branch --format='%(refname:short)')" = main ] && [ ! -e "$RECORD" ]; }
start_over; write_plan "$PLAN"
printf '#!/bin/sh\nexit 1\n' > "$T/remote.git/hooks/pre-receive"; chmod +x "$T/remote.git/hooks/pre-receive"
plan_cmd publish "$PLAN" "$APP"; rc=$?
check "failed push: plan is kept" '[ $rc -ne 0 ] && kept && [ "$(pr_count)" = 0 ]'
rm "$T/remote.git/hooks/pre-receive"; touch "$T/api/no-create"
plan_cmd publish "$PLAN" "$APP"; rc=$?
check "failed PR: plan is kept, and says the branch is on GitHub" '[ $rc -ne 0 ] && kept && grep -q "plan/a" "$T/out"'
rm "$T/api/no-create"; echo "one more line" >> "$APP/$PLAN"
plan_cmd publish "$PLAN" "$APP"
check "second try: one PR with the newest plan" \
  '[ "$(pr_count)" = 1 ] && [ "$(record pr)" = 1 ] && remote show "plan/a:$PLAN" | grep "one more line" > /dev/null && [ "$(remote diff --name-only main plan/a)" = "$PLAN" ]'
rm -r "$RECORD"; write_plan "$PLAN"
plan_cmd publish "$PLAN" "$APP"
check "open PR without a record is used again" '[ "$(pr_count)" = 1 ] && [ "$(record pr)" = 1 ]'

start_over; write_plan "$PLAN"
printf '#!/bin/sh\nexit 1\n' > "$APP/.git/hooks/pre-commit"; chmod +x "$APP/.git/hooks/pre-commit"
plan_cmd publish "$PLAN" "$APP"; rc=$?
check "failed commit: plan is kept" '[ $rc -ne 0 ] && kept'
rm "$APP/.git/hooks/pre-commit"
git -C "$APP" checkout -q -b plan/a; git -C "$APP" add .plan; git -C "$APP" commit -qm "plan: rate limits"
plan_cmd publish "$PLAN" "$APP"
check "killed after the commit: continues" '[ "$(pr_count)" = 1 ] && [ "$(record status)" = PR_OPEN ] && [ -z "$(git -C "$APP" status --porcelain)" ]'

# --- merge starts the plan
published() { start_over; write_plan "$PLAN"; plan_cmd publish "$PLAN" "$APP"; agent_does 'echo "AGENT_RESULT: WAITING"'; }
for how in merge squash rebase; do
  published; tick
  before=$(runs); merge_pr "$how"; tick
  check "$how: registered and started in one tick" \
    '[ "$before" = 0 ] && [ "$(runs)" = 1 ] && [ "$(cat "$REGISTRY")" = "$APP|$PLAN" ] && grep -qx "Use the execute-plan skill. execute $PLAN" "$T/prompt" && [ -f "$APP/$PLAN" ]'
  check "$how: record removed, one message" '[ ! -e "$RECORD" ] && [ "$(notes)" = 1 ]'
done
tick; tick
check "registered only once" '[ "$(wc -l < "$REGISTRY")" = 1 ] && [ "$(state result)" = WAITING ] && [ "$(notes)" = 1 ]'

published; merge_pr
echo $(( $(date +%s) + 600 )) > "$STATE/cooldown-until"
flock "$AGENT_HOME/.lock" "$AGENT_HOME/agent-tick.sh"
check "registered during a cooldown and another run" '[ -s "$REGISTRY" ] && [ "$(runs)" = 0 ]'

published; merge_pr
echo "$APP|.plan/PLAN_old.md" > "$REGISTRY"; echo WAITING > "$STATE/app.result"
echo '[{"number": 1, "state": "MERGED", "headRefName": "plan/a"}, {"number": 2, "state": "OPEN", "headRefName": "phase/old/1-x", "createdAt": "2026-01-01"}]' > "$T/api/prs"
tick; tick
check "an active plan is not replaced, one message" '[ "$(cat "$REGISTRY")" = "$APP|.plan/PLAN_old.md" ] && [ "$(record status)" = MERGED ] && [ "$(notes)" = 1 ]'
echo DONE > "$STATE/app.result"; tick
check "it starts when the active plan is done" '[ "$(cat "$REGISTRY")" = "$APP|$PLAN" ] && [ ! -e "$RECORD" ] && [ "$(runs)" = 1 ]'

published; merge_pr; git -C "$APP" pull -q
"$AGENT_HOME/agent-register" "$PLAN" "$APP" > /dev/null 2>&1; echo WAITING > "$STATE/app.result"
"$AGENT_HOME/agent-plan" check
check "already registered by hand: state is kept, record removed" '[ "$(state result)" = WAITING ] && [ ! -e "$RECORD" ]'

published; set_pr CLOSED; tick; tick
check "closed: not registered, one message, branch kept" \
  '[ ! -s "$REGISTRY" ] && [ ! -e "$RECORD" ] && [ "$(notes)" = 1 ] && remote rev-parse -q --verify plan/a > /dev/null'

published; merge_pr; touch "$T/api/down"; tick
check "GitHub can't be reached: nothing changes" '[ "$(record status)" = PR_OPEN ] && [ "$(notes)" = 0 ]'
rm "$T/api/down"; git -C "$APP" remote set-url origin "$T/gone.git"; tick; tick
check "fetch fails after the merge: waits without a message" '[ "$(record status)" = MERGED ] && [ ! -s "$REGISTRY" ] && [ "$(notes)" = 0 ]'
git -C "$APP" remote set-url origin "$T/remote.git"; tick
check "continues when GitHub is back" '[ -s "$REGISTRY" ] && [ "$(runs)" = 1 ]'

published; merge_pr; echo mine > "$APP/work.txt"; tick; tick
check "uncommitted work is kept, reported once" '[ -e "$APP/work.txt" ] && [ ! -s "$REGISTRY" ] && [ "$(notes)" = 1 ]'
rm "$APP/work.txt"; tick
check "starts when the folder is clean" '[ -s "$REGISTRY" ]'

published; git -C "$APP" fetch -q; merge_pr
git -C "$T/other" mv "$PLAN" .plan/PLAN_renamed.md; git -C "$T/other" commit -qm rename; git -C "$T/other" push -q origin main
tick; tick
check "renamed plan: reported once" '[ ! -s "$REGISTRY" ] && [ "$(record status)" = MERGED ] && [ "$(notes)" = 1 ]'
plan_cmd cancel "$APP"
check "cancel removes the record" '[ ! -e "$RECORD" ]'

start_over; write_plan "$PLAN"
git -C "$APP" add .plan; git -C "$APP" commit -qm plan; git -C "$APP" push -q origin main; tick
check "a plan merged by hand is not registered" '[ ! -s "$REGISTRY" ] && [ "$(runs)" = 0 ]'

for i in 1 2 3 4 5 6; do
  mkdir -p "$T/many/r$i"; git -C "$T/many/r$i" init -q; mkdir "$T/many/r$i/.plan"; echo x > "$T/many/r$i/$PLAN"
  (cd "$T/many/r$i" && git remote add origin "$T/many/r$i.git" && git init -q --bare "$T/many/r$i.git" && git add . && git commit -qm p && git push -q origin main)
done
for i in 1 2 3 4 5 6; do "$AGENT_HOME/agent-register" "$PLAN" "$T/many/r$i" > /dev/null 2>&1 & done; wait
check "registering at the same time loses nothing" '[ "$(wc -l < "$REGISTRY")" = 6 ]'

finish
