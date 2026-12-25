#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-bot against stand-ins for Telegram, GitHub and the planner.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
use_planner kilo
LOCAL="$AGENT_HOME/config.local.sh"
REQUESTS="$T/requests"
touch "$AGENT_HOME/repos.txt" "$REQUESTS"
make_project shop; make_project blog
SHOP="$PROJECTS/shop"

# --- settings
bot_check() { "$AGENT_HOME/agent-bot" --check > "$T/out" 2>&1; }
bot_check; rc=$?
check "no token: refuses, and the service stays stopped" '[ $rc = 78 ] && grep -q TELEGRAM_BOT_TOKEN "$T/out"'
python3 "$KIT/tests/fake-telegram.py" "$T" 2> /dev/null & server=$!
bot=""
trap 'kill $server $bot 2> /dev/null; rm -rf "$T"' EXIT
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
cp "$LOCAL" "$T/base.sh"
settings() { { cat "$T/base.sh"; printf 'export TELEGRAM_BOT_TOKEN=1:SECRET\nTELEGRAM_CHAT_ID=99\nTELEGRAM_BASE_URL=http://127.0.0.1:%s\n' "$(cat "$T/port")"; echo "${1:-}"; } > "$LOCAL"; }
settings TELEGRAM_CHAT_ID=-100; bot_check; check "group chat is refused" 'grep -q "private chat" "$T/out"'
settings PROJECTS_ROOT=/nowhere; bot_check; check "missing root is refused" 'grep -q PROJECTS_ROOT "$T/out"'
settings; bot_check; check "good settings" 'grep -q "fine: kilo plans with plan-model" "$T/out"'

# --- talking to the bot
id=100
push() { id=$((id + 1)); jq -cn --argjson id $id "$@" >> "$T/updates"; }
says() { push --arg t "$1" --argjson u "${2:-99}" --argjson c "${3:-99}" --arg k "${4:-private}" \
  '{update_id: $id, message: {from: {id: $u}, chat: {id: $c, type: $k}, text: $t}}'; }
press() { push --arg d "$1" --argjson u "${2:-99}" \
  '{update_id: $id, callback_query: {id: "1", from: {id: $u}, data: $d, message: {from: {id: 5}, chat: {id: 99, type: "private"}}}}'; }
texts() { jq -r 'select(.path | endswith("sendMessage")) | .text' "$REQUESTS"; }
heard() { local _; for _ in $(seq 80); do texts | grep -F -- "$1" > /dev/null && return 0; sleep 0.1; done; return 1; }
quiet() { sleep 0.7; [ -z "$(texts)" ]; }
button() { jq -r 'select(.reply_markup) | .reply_markup | fromjson | .inline_keyboard[][] | select(.text == "'"$1"'") | .callback_data' "$REQUESTS" | tail -1; }
fresh() { : > "$REQUESTS"; }
start_bot() { "$AGENT_HOME/agent-bot" >> "$T/bot.log" 2>&1 & bot=$!; }
stop_bot() { kill "$bot"; wait "$bot" 2> /dev/null; }
record() { cat "$STATE/planning/${2:-shop}/$1" 2> /dev/null; }
reached() { local _; for _ in $(seq 100); do [ "$(record status "${2:-shop}")" = "$1" ] && return 0; sleep 0.1; done; return 1; }

start_bot
says /help; check "help" 'heard "/plan <repo>"'
check "token is not in the process list or environment" \
  '! tr "\0" "\n" < "/proc/$bot/cmdline" | grep SECRET > /dev/null && ! tr "\0" "\n" < "/proc/$bot/environ" | grep SECRET > /dev/null'
"$AGENT_HOME/agent-bot" > "$T/out" 2>&1; check "only one bot at a time" 'grep -q "already running" "$T/out"'

fresh; planner_does 'answer question "q"'
says "/plan shop steal" 666 666; says "/plan shop steal" 666 99; says "/plan shop steal" 99 -5 group; says "/cancel" 666 666
check "strangers and groups get no answer and start nothing" 'quiet && [ ! -e "$STATE/planning/shop" ]'

# --- /plan <repo>
planner_does 'answer question "1. Per user?"'
says $'/plan shop limit `logins` to "$5"\n& more'
check "plan: confirmed at once, then the question, with the repo name" 'heard "[shop] Reading the code" && heard "[shop] 1. Per user?"'
check "plan: the text arrives unchanged" 'grep -qF "limit \`logins\` to \"\$5\"" "$T/planner-prompt" && grep -qx "& more" "$T/planner-prompt"'
check "token is not in the planner's environment" '! grep -q SECRET "$T/planner-env"'
fresh; says "/plan blog other"; check "a second plan is refused" 'heard "[shop] A planning chat is still open"'
fresh; says "/new thing x"; check "a new project is refused meanwhile" 'heard "still open"'

# --- restart keeps the chat
stop_bot; fresh; before=$(wc -l < "$T/planner-calls"); start_bot; sleep 0.7
check "restart: nothing is repeated" '[ "$(wc -l < "$T/planner-calls")" = "$before" ] && [ -z "$(texts)" ]'
planner_does 'touch "'"$T"'/busy"; while [ ! -e "'"$T"'/go" ]; do sleep 0.1; done; mkdir -p .plan; echo "# Plan: limits" > .plan/PLAN_limits.md; answer question "Sure?"'
says "per user"; for _ in $(seq 100); do [ -e "$T/busy" ] && break; sleep 0.1; done
says /status; check "answers /status while the planner works" 'heard "shop: planning chat is open" && heard "blog: idle"'
says "and per address"; check "a message meanwhile is kept" 'heard "use this message next"'
planner_does 'mkdir -p .plan; echo "# Plan: limits" > .plan/PLAN_limits.md; answer ready "All set."'
touch "$T/go"
check "it is used next, and the chat ends with the PR" 'heard "[shop] All set." && heard "https://github.com/owner/app/pull/1" && grep -q "and per address" "$T/planner-prompt"'
fresh; says "hello"; check "text without a chat" 'heard "No planning chat is open"'
fresh; says "/status@my_bot"; check "status shows the PR" 'heard "plan waits for your review" && heard "PR #1 .plan/PLAN_limits.md"'

# --- /plan with buttons
planner_does 'answer question "Blog question"'
fresh; says "/plan Shop is not a repo name"; heard "Which repo?"
check "buttons only for free repos" '[ -n "$(button blog)" ] && [ -z "$(button shop)" ]'
data=$(button blog); press "$data" 666; press "ffffffff:0"
check "forged buttons start nothing" 'heard "no longer valid" && [ ! -e "$STATE/planning/blog" ]'
press "$data"; check "the button starts planning" 'heard "[blog] Blog question" && grep -qx "Shop is not a repo name" "$T/planner-prompt"'
fresh; before=$(wc -l < "$T/planner-calls"); press "$data"
check "pressing again does nothing" 'heard "no longer valid" && [ "$(wc -l < "$T/planner-calls")" = "$before" ]'

# --- cancel and interruptions
rm -f "$T/busy"; planner_does 'touch "'"$T"'/busy"; sleep 30; answer question late'
fresh; says "go"; for _ in $(seq 100); do [ -e "$T/busy" ] && break; sleep 0.1; done
says /cancel; check "cancel during a turn" 'heard "[blog] Cancelled planning" && [ ! -e "$STATE/planning/blog" ] && [ -z "$(git -C "$PROJECTS/blog" status --porcelain)" ]'
sleep 0.5; check "the stopped turn sends nothing" '! texts | grep -E "late|usable|open for" > /dev/null'
fresh; says /cancel; check "cancel without a chat" 'heard "No planning chat is open"'

rm -f "$T/busy"; says "/plan blog again"; for _ in $(seq 100); do [ -e "$T/busy" ] && break; sleep 0.1; done
pkill -KILL -P "$bot"; kill -KILL "$bot"; wait "$bot" 2> /dev/null; kill "$(record turn blog)" 2> /dev/null
fresh; planner_does 'answer question "Back again"'; start_bot
check "killed during a turn: asks to send it again" 'heard "[blog] I was restarted while working"'
says "again please"; check "and continues" 'heard "[blog] Back again"'
says /cancel; heard "Cancelled planning"

# --- /reset
echo "$PROJECTS/blog|.plan/PLAN_b.md" > "$AGENT_HOME/repos.txt"; echo WAITING > "$STATE/blog.result"
fresh; says "/reset blog"; check "reset only when blocked or paused" 'heard "can be reset" && [ -e "$STATE/blog.result" ]'
echo BLOCKED > "$STATE/blog.result"; fresh; says "/reset blog"; check "reset" 'heard "reset:" && [ ! -e "$STATE/blog.result" ]'
fresh; says "/reset ../blog"; check "reset with a path is refused" 'heard "/reset <repo>"'
: > "$AGENT_HOME/repos.txt"

# --- /new
made() { if [ -f "$T/api/created" ]; then wc -l < "$T/api/created"; else echo 0; fi; }
fresh; says "/new Bad_Name x"; check "new: bad name" 'heard "lowercase"'
planner_does 'answer question "Which stack?"'
fresh; says "/new expenses track my money"
check "new: shows what will be created, and waits" 'heard "GitHub: owner/expenses (private)" && heard "Folder: $PROJECTS/expenses" && [ "$(made)" = 0 ]'
data=$(button Create); press "$(button Cancel)"
check "new: cancel creates nothing" 'heard "Nothing was created"'
press "$data"; check "new: Create after Cancel does nothing" 'heard "no longer valid" && [ "$(made)" = 0 ]'
fresh; says "/new expenses track my money"; heard "Create this project"; data=$(button Create); press "$data"; press "$data"
check "new: a double press creates one project, then plans it" 'heard "[expenses] Created https://github.com/owner/expenses" && heard "Which stack?" && heard "no longer valid" && [ "$(made)" = 1 ]'
planner_does 'mkdir -p .plan; echo "# Plan: e" > .plan/PLAN_e.md; answer ready "Done."'
says "node"; check "new: ends in a plan PR" 'reached PR_OPEN expenses'

# --- long texts, Telegram problems
planner_does 'answer question "$(for i in $(seq 1200); do echo "line $i é"; done)"'
fresh; says "/plan blog long"; heard "line 1200 é"
check "long answers are split, nothing is lost" '[ "$(texts | grep -c "^\(\[blog\] \)\?line ")" = 1200 ] && [ "$(jq "select(.text) | .text | length" "$REQUESTS" | sort -n | tail -1)" -le 4096 ]'
says /cancel; heard "Cancelled planning"
touch "$T/telegram-down"; sleep 1; fresh; says /help; rm "$T/telegram-down"
check "Telegram was down: continues by itself" 'heard "/plan <repo>"'
stop_bot
check "the log has no token and no errors" '! grep -E "SECRET|error while|Traceback" "$T/bot.log"'

finish
