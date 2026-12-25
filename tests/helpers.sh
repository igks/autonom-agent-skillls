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
cp "$KIT"/tools/agent-* "$KIT"/tools/*.py "$KIT/tools/config.sh" "$KIT/tools/lib.sh" "$AGENT_HOME/"
mkdir -p "$T/skills"; cp -r "$KIT/skills/create-plan" "$T/skills/"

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
  "pr view"*url*)        echo "https://github.com/owner/app/pull/\$3" ;;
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
  "pr comment"*)         [ -e "$T/api/no-comment" ] && exit 1
                         jq --rawfile b "\$5" '. + [{id: (length + 9000), user: {login: "owner"}, created_at: "2026-03-01", body: \$b}]' \
                           "$T/api/conversation" > "$T/api/c.new" && mv "$T/api/c.new" "$T/api/conversation" ;;
  "api -X PATCH"*)       cp "\${6#body=@}" "$T/api/body" ;;
  "api -X PUT"*protection*) [ -e "$T/api/no-protect" ] && exit 1; cat > "$T/api/protection" ;;
  "repo view"*)          [ -d "$T/github/\$3.git" ] ;;
  "repo create"*)        echo "\$*" >> "$T/api/created"; [ -e "$T/api/no-repo" ] && exit 1
                         git init -q --bare "$T/github/\$3.git" && git clone -q "$T/github/\$3.git" "$T/github/seed" 2> /dev/null &&
                         echo "# new" > "$T/github/seed/README.md" && git -C "$T/github/seed" add . && git -C "$T/github/seed" commit -qm "Initial commit" &&
                         git -C "$T/github/seed" push -q origin main; rm -rf "$T/github/seed" ;;
  "repo clone"*)         [ -e "$T/api/no-clone" ] && exit 1; git clone -q "https://github.com/\$3.git" "\$4" ;;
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

# Repos in PROJECTS_ROOT, with GitHub addresses that lead to local folders, and a stand-in planner.
#   use_planner <kilo|claude>
# The test puts what the planner does in $T/planner.sh. It sees the owner's text in $prompt, and
# answers with: answer <status> <message>. Each call adds a line to $T/planner-calls.
use_planner() {
  PROJECTS="$T/projects"
  mkdir -p "$PROJECTS" "$T/github/owner"
  git config --global "url.$T/github/.insteadOf" "https://github.com/"
  cat >> "$AGENT_HOME/config.local.sh" <<CONFIG
PROJECTS_ROOT="$PROJECTS"
PLANNER=$1
PLAN_MODEL=plan-model
CONFIG
  [ -e "$T/bin/kilo.loop" ] || mv "$T/bin/kilo" "$T/bin/kilo.loop"
  cat > "$T/bin/kilo" <<FAKE
#!/usr/bin/env bash
case " \$* " in *" --agent "*) ;; *) exec "$T/bin/kilo.loop" "\$@" ;; esac
prompt="\${@: -1}"; session=ses_1
printf '%s\n' "\${*:1:\$#-1}" >> "$T/planner-calls"
printf '%s' "\$prompt" > "$T/planner-prompt"; env > "$T/planner-env"
raw() { jq -cn --arg t "\$1" '{type: "text", sessionID: "ses_1", part: {text: \$t}}'; }
answer() { raw "Here it is: \$(jq -cn --arg s "\$1" --arg m "\$2" '{status: \$s, message: \$m}')"; }
source "$T/planner.sh"
FAKE
  cat > "$T/bin/claude" <<FAKE
#!/usr/bin/env bash
prompt=\$(cat)
printf '%s\n' "\$*" >> "$T/planner-calls"
printf '%s' "\$prompt" > "$T/planner-prompt"; env > "$T/planner-env"
raw() { jq -cn --arg t "\$1" '{type: "result", is_error: false, session_id: "ses_1", result: \$t}'; }
answer() { jq -cn --arg s "\$1" --arg m "\$2" '{type: "result", is_error: false, session_id: "ses_1", result: "", structured_output: {status: \$s, message: \$m}}'; }
source "$T/planner.sh"
FAKE
  chmod +x "$T/bin/kilo" "$T/bin/claude"
}
planner_does() { echo "$1" > "$T/planner.sh"; }

# make_project <name>: a repo in PROJECTS_ROOT with code in it.
make_project() {
  local dir="$PROJECTS/$1"
  git init -q --bare "$T/github/owner/$1.git"
  git clone -q "https://github.com/owner/$1.git" "$dir" 2> /dev/null
  echo "code" > "$dir/main.txt"; git -C "$dir" add .; git -C "$dir" commit -qm init; git -C "$dir" push -q origin main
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
