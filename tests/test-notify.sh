#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# agent-notify, against a local stand-in for Telegram.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
send="$AGENT_HOME/agent-notify"
LOCAL="$AGENT_HOME/config.local.sh"
REQUESTS="$T/requests"
last() { tail -1 "$REQUESTS" | jq -r "$1"; }

python3 "$KIT/tests/fake-telegram.py" "$T" & server=$!
trap 'kill "$server" 2> /dev/null; rm -rf "$T"' EXIT
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done

check "nothing set: skipped without an error" '"$send" hi | grep skipped > /dev/null'
echo 'TELEGRAM_CHAT_ID=99' > "$LOCAL"
check "token missing: clear error" '! "$send" hi 2> "$T/error" && grep -q TELEGRAM_BOT_TOKEN "$T/error"'
echo 'TELEGRAM_BOT_TOKEN=1:FAKE' > "$LOCAL"
check "chat missing: clear error" '! "$send" hi 2> "$T/error" && grep -q TELEGRAM_CHAT_ID "$T/error"'

cat > "$LOCAL" <<CONFIG
TELEGRAM_BOT_TOKEN=1:FAKE
TELEGRAM_CHAT_ID=99
TELEGRAM_BASE_URL=http://127.0.0.1:$(cat "$T/port")
CONFIG
text=$'a & b="c" é `x` $HOME\n@line 2'
check "sent" '[ "$("$send" "$text")" = sent ]'
check "text, chat and address are right" \
  '[ "$(last .text)" = "$text" ] && [ "$(last .chat_id)" = 99 ] && [ "$(last .path)" = /bot1:FAKE/sendMessage ]'
"$send" - <<< "$text" > /dev/null
check "message from stdin" '[ "$(last .text)" = "$text" ]'
check "empty stdin is not sent" '! "$send" - < /dev/null > /dev/null'
"$send" hi 55 HTML > /dev/null
check "other chat and format" '[ "$(last .chat_id)" = 55 ] && [ "$(last .parse_mode)" = HTML ]'
"$send" "$(printf 'x%.0s' $(seq 5000))" > /dev/null
check "long text is cut" '[ "$(last ".text | length")" = 4000 ]'

: > "$REQUESTS"
check "busy: tried again, then sent" '[ "$("$send" busy)" = sent ] && [ "$(jq .code "$REQUESTS" | paste -sd" ")" = "429 200" ]'
: > "$REQUESTS"
check "refused: shows the reason, not tried again" \
  '! "$send" bad 2> "$T/error" && grep -q "chat not found" "$T/error" && [ "$(wc -l < "$REQUESTS")" = 1 ]'

kill "$server"; wait "$server" 2> /dev/null
check "unreachable: fails without showing the token" '! "$send" hi > "$T/error" 2>&1 && ! grep -q FAKE "$T/error"'

finish
