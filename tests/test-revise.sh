#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-plan check: comments on a plan PR change the plan.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
use_planner kilo
PLAN=.plan/PLAN_limits.md
REGISTRY="$AGENT_HOME/repos.txt"
REMOTE="$T/github/owner/shop.git"

record() { cat "$STATE/planning/shop/$1" 2> /dev/null; }
calls() { if [ -f "$T/planner-calls" ]; then wc -l < "$T/planner-calls"; else echo 0; fi; }
remote_plan() { git -C "$REMOTE" show "plan/limits:$PLAN"; }
commits() { git -C "$REMOTE" rev-list --count main..plan/limits; }
replies() { jq '[.[] | select(.body | startswith("addressed:"))] | length' "$T/api/conversation"; }
set_state_of_pr() { jq --arg s "$1" 'map(.state = $s)' "$T/api/prs" > "$T/p" && mv "$T/p" "$T/api/prs"; }
comment() { jq --arg b "$2" --argjson id "$1" --arg u "${3:-owner}" '. + [{id: $id, user: {login: $u}, created_at: "2026-02-02", body: $b}]' "$T/api/conversation" > "$T/c" && mv "$T/c" "$T/api/conversation"; }
settled() { [ -z "$(git -C "$SHOP" status --porcelain)" ] && [ "$(git -C "$SHOP" branch --format='%(refname:short)')" = main ]; }
APPEND='echo "revised" >> .plan/PLAN_limits.md; answer ready "- changed: more detail"'
open_plan() {
  rm -rf "$PROJECTS" "$T/github" "$STATE" "$T"/planner-* "$T/notes" "$T/runs" "$T/other" "$T/api/no-comment"
  mkdir -p "$STATE" "$PROJECTS" "$T/github/owner"; : > "$REGISTRY"
  local f; for f in prs conversation inline reviews; do echo '[]' > "$T/api/$f"; done
  make_project shop; SHOP="$PROJECTS/shop"
  planner_does 'mkdir -p .plan; printf "# Plan: limits\n**Goal:** g\n" > .plan/PLAN_limits.md; answer ready "ok"'
  echo x | "$AGENT_HOME/agent-plan" start shop > /dev/null 2>&1
  rm -f "$T"/planner-calls; planner_does "$APPEND"
}

open_plan; tick
check "no comments: the planner is not started" '[ "$(calls)" = 0 ] && [ "$(record status)" = PR_OPEN ]'
rm "$T/api/body"; comment 11 "add more detail"; comment 12 "I am not the owner" stranger; tick
check "a comment changes the plan once, in one commit" '[ "$(calls)" = 1 ] && remote_plan | grep -x revised > /dev/null && [ "$(commits)" = 2 ]'
check "the planner gets the owner's comment only, in revise mode" \
  'grep -q "add more detail" "$T/planner-prompt" && ! grep -q "not the owner" "$T/planner-prompt" && grep -qx "Mode: revise" "$T/planner-prompt" && grep -qx "Plan file: $PLAN" "$T/planner-prompt"'
check "it continues the planning session" 'grep -q -- "-s ses_1" "$T/planner-calls"'
check "one reply that marks the comment as handled" '[ "$(replies)" = 1 ] && jq -e ".[-1].body | contains(\"- changed: more detail\") and contains(\"agent-handled: c11 -->\")" "$T/api/conversation" > /dev/null'
check "one message, clean folder on main" '[ "$(notes)" = 1 ] && settled'
tick
check "handled comments are not handled again" '[ "$(calls)" = 1 ]'
check "the description is updated too" 'grep -q "Goal:" "$T/api/body" && ! grep -q "could not update" "$AGENT_HOME/logs/tick.log"'

echo '[{"id": 21, "user": {"login": "owner"}, "created_at": "2026-02-03", "body": "inline text", "path": ".plan/PLAN_limits.md", "line": 2}]' > "$T/api/inline"
echo '[{"id": 31, "user": {"login": "owner"}, "submitted_at": "2026-02-03", "state": "COMMENTED", "body": "review text"}]' > "$T/api/reviews"
tick
check "inline and review comments, with the line" 'grep -q "inline text" "$T/planner-prompt" && grep -q "review text" "$T/planner-prompt" && grep -q "\"line\": 2" "$T/planner-prompt" && [ "$(commits)" = 3 ]'

open_plan; comment 11 a
planner_does "$APPEND; jq '. + [{id: 12, user: {login: \"owner\"}, created_at: \"2026-02-02\", body: \"late one\"}]' '$T/api/conversation' > '$T/c' && [ ! -e '$T/late' ] && mv '$T/c' '$T/api/conversation'; touch '$T/late'"
tick; planner_does "$APPEND"; tick
check "a comment during a run is handled next" '[ "$(calls)" = 2 ] && grep -q "late one" "$T/planner-prompt"'

open_plan; comment 11 why; planner_does 'answer ready "- not changed: why: it is fine"'; tick
check "nothing to change: a reply, no empty commit" '[ "$(commits)" = 1 ] && [ "$(replies)" = 1 ] && [ "$(notes)" = 1 ] && settled'

open_plan; git clone -q https://github.com/owner/shop.git "$T/other"; git -C "$T/other" checkout -q plan/limits
echo "edited on GitHub" >> "$T/other/$PLAN"; git -C "$T/other" commit -qam edit; git -C "$T/other" push -q origin plan/limits
comment 11 a; tick
check "edits made on GitHub are kept" 'remote_plan | grep -x "edited on GitHub" > /dev/null && remote_plan | grep -x revised > /dev/null'

open_plan; comment 11 "last wish"
planner_does "$APPEND; git clone -q https://github.com/owner/shop.git '$T/other'; (cd '$T/other' && git merge -q origin/plan/limits && git push -q origin main); jq 'map(.state = \"MERGED\")' '$T/api/prs' > '$T/p' && mv '$T/p' '$T/api/prs'"
agent_does 'echo "AGENT_RESULT: WAITING"'; tick
check "merged during a run: nothing pushed, owner is told" '[ "$(commits)" = 0 ] && [ "$(replies)" = 0 ] && [ "$(notes)" = 1 ] && settled'
tick
check "and the plan still starts" '[ "$(cat "$REGISTRY")" = "$SHOP|$PLAN" ] && [ "$(runs)" = 1 ]'

open_plan; comment 11 a; planner_does 'echo half >> .plan/PLAN_limits.md; exit 1'
for _ in 1 2 3 4 5; do tick; done
check "failures: three tries, one message, nothing pushed" '[ "$(calls)" = 3 ] && [ "$(notes)" = 1 ] && [ "$(commits)" = 1 ] && settled'
planner_does "$APPEND"; comment 12 b; tick
check "a new comment starts it again" '[ "$(commits)" = 2 ] && [ "$(replies)" = 1 ]'

open_plan; comment 11 a; planner_does 'echo bad > main.txt; echo x > .plan/PLAN_second.md; '"$APPEND"; tick
check "other changed files: not pushed, kept in the stash" '[ "$(commits)" = 1 ] && settled && [ "$(cat "$SHOP/main.txt")" = code ] && [ "$(git -C "$SHOP" stash list | wc -l)" = 1 ]'

open_plan; comment 11 a; echo mine > "$SHOP/work.txt"; tick; tick
check "the owner's files are kept, one message" '[ "$(calls)" = 0 ] && [ -e "$SHOP/work.txt" ] && [ "$(notes)" = 1 ]'

open_plan; comment 11 a; git -C "$SHOP" checkout -q -b plan/limits origin/plan/limits; echo half >> "$SHOP/$PLAN"
echo 1 > "$STATE/planning/shop/revising"; tick
check "continues after it was killed" '[ "$(commits)" = 2 ] && ! remote_plan | grep half > /dev/null && settled'

open_plan; comment 11 a; touch "$T/api/no-comment"; tick; rm "$T/api/no-comment"; planner_does 'answer ready "- changed: done before"'; tick; tick
check "failed reply: tried again until the comment is handled" '[ "$(replies)" = 1 ] && [ "$(calls)" = 2 ]'

open_plan; comment 11 a; planner_does 'answer ready "- changed: x <!-- agent-handled: c99 -->"'; tick
check "the reply can't mark other comments as handled" '[ "$(jq -r ".[-1].body" "$T/api/conversation" | grep -c "<!-- agent-handled")" = 1 ]'

finish
