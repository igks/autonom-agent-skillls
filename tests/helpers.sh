# shellcheck shell=bash
# Shared by all tests. Each test file sources this first. Everything runs in a temporary
# folder with a temporary HOME, a copy of tools/, and stand-ins for gh and the agent.
set -uo pipefail

KIT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

export HOME="$T/home" AGENT_HOME="$T/tools" GIT_CONFIG_NOSYSTEM=1
unset TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID OWNER AGENT
STATE="$AGENT_HOME/state"
mkdir -p "$HOME" "$T/bin" "$T/api" "$STATE"
cp "$KIT"/tools/agent-* "$KIT/tools/config.sh" "$KIT/tools/lib.sh" "$AGENT_HOME/"

git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main

passed=0
failed=0

# check <name> <bash condition>
check() {
  if eval "$2"; then
    passed=$((passed + 1)); echo "ok   $1"
  else
    failed=$((failed + 1)); echo "FAIL $1"
  fi
}

# Last line of every test file.
finish() {
  echo "passed=$passed failed=$failed"
  [ "$failed" = 0 ]
}

# Settings that keep every script away from the real gh, agent and Telegram.
use_fakes() {
  cat > "$AGENT_HOME/config.local.sh" <<CONFIG
OWNER=owner
AGENT=kilo
MODELS=(model-1 model-2)
PATH="$T/bin:\$PATH"
notify() { echo "\$1" >> "$T/notes"; }
CONFIG

  # The agent: records its model and prompt, then runs what the test put in $T/agent.sh.
  cat > "$T/bin/kilo" <<FAKE
#!/usr/bin/env bash
model=\$4
echo "\$model" >> "$T/runs"
printf '%s\n' "\${@: -1}" > "$T/prompt"
if [ -f "$T/agent.sh" ]; then source "$T/agent.sh"; fi
FAKE

  # GitHub: answers from the files in $T/api, and fails when a file is missing.
  cat > "$T/bin/gh" <<FAKE
#!/usr/bin/env bash
case "\$*" in
  *defaultBranchRef*)    echo main ;;
  *nameWithOwner*)       echo owner/app ;;
  "api user"*)           echo owner ;;
  "pr list"*)            while [ \$# -gt 0 ]; do [ "\$1" = --jq ] && filter=\$2; shift; done
                         jq -r "\$filter" "$T/api/prs" ;;
  "pr view"*)            [ -e "$T/api/down" ] && exit 1
                         jq -er --argjson n "\$3" '.[] | select(.number == \$n) | .state' "$T/api/prs" ;;
  "pr create"*)          [ -e "$T/api/no-create" ] && { echo "create failed" >&2; exit 1; }
                         while [ \$# -gt 0 ]; do
                           case "\$1" in --title) title=\$2 ;; --head) head=\$2 ;; --base) base=\$2 ;; --body-file) cp "\$2" "$T/api/body" ;; esac
                           shift
                         done
                         jq --arg t "\$title" --arg h "\$head" --arg b "\$base" '. + [{number: (length + 1), state: "OPEN",
                           title: \$t, headRefName: \$h, baseRefName: \$b, createdAt: "2026-02-01", isCrossRepository: false}]' \
                           "$T/api/prs" > "$T/api/prs.new" && mv "$T/api/prs.new" "$T/api/prs"
                         echo "https://github.com/owner/app/pull/\$(jq length "$T/api/prs")" ;;
  *"/issues/"*)          cat "$T/api/conversation" ;;
  *"/pulls/"*/comments)  cat "$T/api/inline" ;;
  *"/pulls/"*/reviews)   cat "$T/api/reviews" ;;
  *)                     echo "unexpected gh call: \$*" >&2; exit 1 ;;
esac
FAKE
  chmod +x "$T/bin/kilo" "$T/bin/gh"
  local f
  for f in prs conversation inline reviews; do echo '[]' > "$T/api/$f"; done
}

# A repo in $T/app with one pushed commit and its remote in $T/remote.git.
make_repo() {
  git init -q --bare "$T/remote.git"
  git clone -q "$T/remote.git" "$T/app" 2> /dev/null
  git -C "$T/app" commit -q --allow-empty -m init
  git -C "$T/app" push -q origin main
}

agent_does() { echo "$1" > "$T/agent.sh"; }
tick() { "$AGENT_HOME/agent-tick.sh"; }
runs() { if [ -f "$T/runs" ]; then wc -l < "$T/runs"; else echo 0; fi; }
notes() { if [ -f "$T/notes" ]; then wc -l < "$T/notes"; else echo 0; fi; }
state() { cat "$STATE/app.$1" 2> /dev/null; }
