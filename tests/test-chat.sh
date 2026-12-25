#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-plan start, say, cancel, repos and new: from a question to a plan PR, with both planners.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
use_planner kilo
REGISTRY="$AGENT_HOME/repos.txt"
PLAN=.plan/PLAN_limits.md
touch "$REGISTRY"

ap() { "$AGENT_HOME/agent-plan" "$@" > "$T/out" 2>&1; }
ask() { local text=$1; shift; printf '%s' "$text" | "$AGENT_HOME/agent-plan" "$@" > "$T/out" 2>&1; }
record() { cat "$STATE/planning/${2:-shop}/$1" 2> /dev/null; }
calls() { if [ -f "$T/planner-calls" ]; then wc -l < "$T/planner-calls"; else echo 0; fi; }
start_over() {
  rm -rf "$PROJECTS" "$T/github" "$STATE" "$T"/planner-*
  rm -f "$T"/api/no-* "$T/api/created" "$T/api/protection"
  mkdir -p "$STATE" "$PROJECTS" "$T/github/owner"; : > "$REGISTRY"; echo '[]' > "$T/api/prs"
  make_project shop
  SHOP="$PROJECTS/shop"
}
WRITE='mkdir -p .plan; printf "# Plan: limits\n**Goal:** g\n" > .plan/PLAN_limits.md'
clean_and_idle() { [ -z "$(git -C "$SHOP" status --porcelain)" ] && [ ! -e "$STATE/planning/shop" ] && [ "$(git -C "$SHOP" symbolic-ref --short HEAD)" = main ]; }

# --- a full chat, with each planner
for planner in kilo claude; do
  sed -i "s/^PLANNER=.*/PLANNER=$planner/" "$AGENT_HOME/config.local.sh"
  start_over
  planner_does 'answer question "1. Per user or per address?"'
  odd=$'limit "login" `now` for $HOME & \'all\'\nline 2 --help'
  TELEGRAM_BOT_TOKEN=1:SECRET ask "$odd" start shop; rc=$?
  check "$planner: a question reaches the owner" '[ $rc = 0 ] && [ "$(cat "$T/out")" = "1. Per user or per address?" ] && [ "$(record status)" = CHATTING ]'
  check "$planner: owner text, skill and mode are in the prompt" \
    'grep -qF "$odd" "$T/planner-prompt" && grep -q "^# Create Plan" "$T/planner-prompt" && grep -qx "Mode: chat" "$T/planner-prompt" && grep -qx "Project: existing" "$T/planner-prompt"'
  check "$planner: the token is not in its environment" '! grep -q SECRET "$T/planner-env"'
  check "$planner: model is PLAN_MODEL" 'grep -q "plan-model" "$T/planner-calls"'
  planner_does "$WRITE"'; answer ready "Two phases."'
  ask "per user" say shop; rc=$?
  check "$planner: the answer continues the session" 'tail -1 "$T/planner-calls" | grep -E -- "(-s|--resume) ses_1" > /dev/null && grep -q "per user" "$T/planner-prompt"'
  check "$planner: ready opens one PR" \
    '[ $rc = 0 ] && grep -q "Two phases" "$T/out" && grep -q "pull/1" "$T/out" && [ "$(jq length "$T/api/prs")" = 1 ] && [ "$(record status)" = PR_OPEN ] && [ "$(record plan)" = "$PLAN" ]'
  check "$planner: the PR has only the plan, the folder is clean" \
    '[ "$(git -C "$T/github/owner/shop.git" diff --name-only main plan/limits)" = "$PLAN" ] && [ -z "$(git -C "$SHOP" status --porcelain)" ]'
  check "$planner: no shell, no web" '! grep -iE "bash|webfetch|skip-permissions" "$T/planner-calls" > /dev/null'

  start_over; planner_does 'raw "not json"'
  ask "x" start shop; rc=$?
  check "$planner: wrong format is asked once more, chat stays open" '[ $rc = 1 ] && [ "$(calls)" = 2 ] && [ "$(record status)" = CHATTING ]'
  planner_does 'if [ "$(wc -l < "'"$T"'/planner-calls")" = 3 ]; then raw "oops"; else answer question "Better?"; fi'
  ask "y" say shop
  check "$planner: a corrected format is accepted" 'grep -qx "Better?" "$T/out"'
done
sed -i 's/^PLANNER=.*/PLANNER=kilo/' "$AGENT_HOME/config.local.sh"

# --- Kilo's limits
start_over; planner_does 'printf "%s" "$KILO_CONFIG_CONTENT" > "'"$T"'/kilo-config"; answer question "q"'
ask "x" start shop
check "Kilo: rules deny by default, grep and .env" \
  'jq -e ".agent[] | .permission | .[\"*\"] == \"deny\" and .grep == \"deny\" and .read[\"*.env\"] == \"deny\" and .external_directory == \"deny\" and .edit[\"*\"] == \"deny\"" "$T/kilo-config" > /dev/null'

loose() { start_over; planner_does "raw '$2'"; ask "x" start shop; check "Kilo: $1 is understood" '[ "$(calls)" = 1 ] && [ "$(cat "$T/out")" = "$want" ]'; }
want=$'line 1\nline 2'; loose "JSON with real line breaks" $'{\n "status": "question",\n "message": "line 1\nline 2"\n}'
want="use {id}?"; loose "a code block with text and braces around it" $'I looked at {a}.\n```json\n{"status": "question", "message": "use {id}?"}\n```\nDone {ok}.'

# --- refusals change nothing
refused() {   # <name> <reason> <command...>
  local name=$1 reason=$2 rc before after
  shift 2
  before=$(find "$T/projects" "$STATE/planning" -not -path '*/.git/*' 2> /dev/null; git -C "$SHOP" status --porcelain; git -C "$SHOP" for-each-ref refs/heads)
  ask "do it" "$@"; rc=$?
  after=$(find "$T/projects" "$STATE/planning" -not -path '*/.git/*' 2> /dev/null; git -C "$SHOP" status --porcelain; git -C "$SHOP" for-each-ref refs/heads)
  check "refused: $name" '[ $rc -ne 0 ] && grep -q -- "$reason" "$T/out" && [ "$before" = "$after" ] && [ "$(calls)" = 0 ]'
}
start_over; planner_does 'answer question "q"'
refused "unknown repo" "no repo named" start nope
refused "path" "no repo named" start ../projects/shop
refused "hidden folder" "no repo named" start .git
make_project other; git -C "$PROJECTS/other" remote set-url origin https://github.com/stranger/other.git
refused "someone else's repo" "no repo named" start other
git -C "$PROJECTS/other" remote set-url origin https://github.com.evil.example/owner/other.git
refused "look-alike address" "no repo named" start other
ln -s "$SHOP" "$PROJECTS/link"
refused "link" "no repo named" start link
rm "$PROJECTS/link"; rm -rf "$PROJECTS/other"
echo mine > "$SHOP/work.txt"
refused "uncommitted files" "work.txt" start shop
rm "$SHOP/work.txt"
echo "$SHOP|.plan/PLAN_old.md" > "$REGISTRY"; echo WAITING > "$STATE/shop.result"
refused "busy repo" "busy" start shop
check "repos shows why" 'ap repos; grep -qxF "$(printf "shop\tWAITING\t.plan/PLAN_old.md")" "$T/out"'
: > "$REGISTRY"; rm "$STATE/shop.result"
git -C "$SHOP" commit -q --allow-empty -m local
refused "unpushed commits" "not on GitHub" start shop
git -C "$SHOP" reset -q --hard origin/main
echo .plan > "$SHOP/.git/info/exclude"
refused ".plan is ignored" "ignores .plan" start shop
: > "$SHOP/.git/info/exclude"
ask "   " start shop; check "refused: empty message" 'grep -q empty "$T/out" && [ ! -e "$STATE/planning/shop" ]'
ask "x" say shop; check "refused: say without a chat" 'grep -q "no planning chat" "$T/out"'
check "repos: idle" 'ap repos; grep -qxF "$(printf "shop\tidle\t")" "$T/out"'
for url in git@github.com:Owner/shop.git ssh://git@github.com/owner/shop https://github.com/OWNER/shop.git; do
  git -C "$SHOP" config remote.origin.url "$url"
  check "repos accepts $url" 'ap repos; grep -q ^shop "$T/out"'
done

# --- one chat at a time, latest main
start_over; make_project blog
git clone -q https://github.com/owner/shop.git "$T/push"; git -C "$T/push" commit -q --allow-empty -m newer; git -C "$T/push" push -q origin main
ask "x" start shop; ask "y" start blog
check "a second chat is refused" 'grep -q "already open for shop" "$T/out" && [ ! -e "$STATE/planning/blog" ]'
check "planning starts from the newest main" '[ "$(git -C "$SHOP" log -1 --format=%s)" = newer ]'
echo "$SHOP|.plan/PLAN_old.md" > "$REGISTRY"; tick
check "the loop leaves a repo with a chat alone" '[ "$(runs)" = 0 ]'

# --- what the planner may change
start_over; planner_does "$WRITE"'; echo bad > main.txt; echo new > extra.txt; answer ready "done"'
ask "x" start shop; rc=$?
check "other changed files: answer not used, nothing on GitHub, changes in the stash" \
  '[ $rc = 1 ] && [ "$(jq length "$T/api/prs")" = 0 ] && [ "$(cat "$SHOP/main.txt")" = code ] && [ ! -e "$SHOP/extra.txt" ] && [ "$(git -C "$SHOP" stash list | wc -l)" = 1 ] && [ "$(record status)" = CHATTING ]'
planner_does 'answer ready "done"'; ask "go on" say shop
check "the draft is still there and can be published" '[ "$(record status)" = PR_OPEN ]'

start_over; planner_does "$WRITE"'; answer question "Name?"'; ask "x" start shop
planner_does 'printf "# Plan: new name\n" > .plan/PLAN_new-name.md; answer ready "renamed"'; ask "other name" say shop
check "a new name replaces the draft" '[ "$(record plan)" = .plan/PLAN_new-name.md ] && [ "$(git -C "$T/github/owner/shop.git" diff --name-only main plan/new-name)" = .plan/PLAN_new-name.md ]'

start_over; planner_does 'answer ready "done"'; ask "x" start shop; rc=$?
check "ready without a plan: chat stays open" '[ $rc = 1 ] && grep -q "no plan was written" "$T/out" && [ "$(record status)" = CHATTING ]'

start_over; planner_does "$WRITE"'; answer question "q"'; ask "x" start shop; echo mine > "$SHOP/work.txt"
before=$(calls); ask "y" say shop
check "the owner's new files stop a turn and are kept" 'grep -q work.txt "$T/out" && [ -e "$SHOP/work.txt" ] && [ "$(calls)" = "$before" ]'

start_over; planner_does "$WRITE"'; answer ready "done"'; touch "$T/api/no-create"; ask "x" start shop; rc=$?
check "PR can't be opened: draft and chat are kept" '[ $rc = 1 ] && [ -f "$SHOP/$PLAN" ] && [ "$(record status)" = CHATTING ]'
rm "$T/api/no-create"; ask "again" say shop
check "then it works" '[ "$(record status)" = PR_OPEN ] && [ "$(jq length "$T/api/prs")" = 1 ]'

start_over; mkdir "$SHOP/.kilo"; echo '{"permission":{"bash":"ask"}}' > "$SHOP/.kilo/kilo.json"
git -C "$SHOP" add .; git -C "$SHOP" commit -qm kilo; git -C "$SHOP" push -q origin main
planner_does "$WRITE"'; printf "{\n  \"\$schema\": \"https://x\",\n  \"permission\": {\n    \"bash\": \"ask\"\n  }\n}\n" > .kilo/kilo.json; answer question "q"'
ask "x" start shop; rc=$?
check "Kilo reformatting its settings is undone" '[ $rc = 0 ] && [ "$(cat "$SHOP/.kilo/kilo.json")" = "{\"permission\":{\"bash\":\"ask\"}}" ] && [ -z "$(git -C "$SHOP" stash list)" ]'
planner_does 'echo "{\"permission\":{\"bash\":\"allow\"}}" > .kilo/kilo.json; answer question "q"'; ask "y" say shop; rc=$?
check "a real change of those settings is not accepted" '[ $rc = 1 ] && [ "$(git -C "$SHOP" stash list | wc -l)" = 1 ]'

# --- timeouts and cancel
start_over; echo 'PLAN_TIMEOUT=1s' >> "$AGENT_HOME/config.local.sh"
planner_does 'sleep 20'; ask "x" start shop; rc=$?
check "timeout: says so, chat stays open" '[ $rc = 1 ] && grep -q "within 1s" "$T/out" && [ "$(record status)" = CHATTING ]'
sed -i '/^PLAN_TIMEOUT/d' "$AGENT_HOME/config.local.sh"
planner_does 'answer question "q"'; ask "hello again" say shop
check "after a failed first turn the request is not lost" 'grep -qx "x" "$T/planner-prompt" && grep -q "hello again" "$T/planner-prompt"'

start_over; planner_does "$WRITE"'; answer question "q"'; ask "x" start shop; ap cancel shop
check "cancel between turns" 'clean_and_idle && [ ! -e "$SHOP/$PLAN" ]'
start_over; planner_does "$WRITE"'; touch "'"$T"'/planner-busy"; sleep 25; touch "'"$T"'/planner-survived"'
ask "x" start shop & turn=$!
for _ in $(seq 100); do [ -e "$T/planner-busy" ] && break; sleep 0.1; done
begin=$(date +%s); "$AGENT_HOME/agent-plan" cancel shop > "$T/cancel" 2>&1; rc=$?; wait "$turn"
check "cancel during a turn stops the planner" '[ $rc = 0 ] && [ $(( $(date +%s) - begin )) -lt 12 ] && clean_and_idle && ! pgrep -f "$T/bin/kilo run" > /dev/null'
planner_does 'answer question "q"'; ask "x" start shop
check "a new chat can start afterwards" '[ "$(record status)" = CHATTING ]'

# --- new projects
start_over; planner_does "$WRITE"'; answer question "Which stack?"'
ask "track my expenses" new expense-tracker; rc=$?
check "new: private repo, folder in the root, planning started" \
  '[ $rc = 0 ] && grep -qxF "repo create owner/expense-tracker --private --add-readme" "$T/api/created" && [ -d "$PROJECTS/expense-tracker/.git" ] && grep -q "Which stack" "$T/out" && [ "$(record status expense-tracker)" = CHATTING ]'
check "new: main is protected, also for admins" 'jq -e ".enforce_admins and .required_pull_request_reviews.required_approving_review_count == 0" "$T/api/protection" > /dev/null'
check "new: prompt says so and lists tools" 'grep -qx "Project: new" "$T/planner-prompt" && grep -q "^- python3: Python 3" "$T/planner-prompt" && grep -q "track my expenses" "$T/planner-prompt"'
planner_does 'answer ready "ok"'; ask "node" say expense-tracker
check "new: ends in a plan PR" '[ "$(record status expense-tracker)" = PR_OPEN ]'

nothing_made() { [ ! -e "$T/api/created" ] && [ "$(find "$PROJECTS" -mindepth 1 -maxdepth 1 | wc -l)" = 1 ]; }
start_over
for bad in "../x" "a/b" "Shop" "-x" ".x" "a b" "1x" ""; do
  ask "t" new "$bad"; check "new: name '$bad' is refused" 'nothing_made'
done
ask "t" new shop; check "new: existing folder is refused" 'nothing_made && grep -q "already exists" "$T/out"'
git init -q --bare "$T/github/owner/remote-only.git"
ask "t" new remote-only; check "new: existing GitHub repo is refused" 'nothing_made && grep -q "already exists on GitHub" "$T/out"'
planner_does 'answer question "q"'; ask "x" start shop
ask "t" new second; check "new: refused while a chat is open" 'nothing_made && grep -q "already open" "$T/out"'
ap cancel shop
touch "$T/api/no-clone"; ask "t" new fresh
check "new: failed clone says what exists" 'grep -q "was created on GitHub" "$T/out" && grep -q "gh repo clone owner/fresh $PROJECTS/fresh" "$T/out"'
rm "$T/api/no-clone"; "$T/bin/gh" repo clone owner/fresh "$PROJECTS/fresh"; ask "t" start fresh
check "new: continues with start, still as a new project" 'grep -qx "Project: new" "$T/planner-prompt"'
ap cancel fresh; touch "$T/api/no-protect"; ask "t" new free-plan; rc=$?
check "new: missing protection is reported, not fatal" '[ $rc = 0 ] && grep -q "did not allow protecting main" "$T/out"'

finish
