#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# The README: its link and uninstall commands, then a first run as cron would do it.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
use_fakes
unset AGENT_HOME       # from here on, scripts must find their own folder
README="$KIT/README.md"

commands() { sed -n "/^#* *$1/,/^#* *$2/p" "$README" | awk '/^ *```bash/ {f=1; next} /^ *```/ {f=0} f'; }

# What a clone would contain.
mkdir "$HOME/agent-kit"
(cd "$KIT" && git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$HOME/agent-kit")
check "no private files in a clone" '! find "$HOME/agent-kit" | grep -E "repos\.txt|config\.local\.sh$|tools/(state|logs)|\.lock" > /dev/null'

link_test() {   # <agent> <link commands> <uninstall commands>
  local agent=$1 link="$HOME/.$1/skills/agent-kit"
  bash -e <<< "$2"
  check "$agent: skills are linked" '[ -f "$link/skills/execute-plan/SKILL.md" ]'
  bash <<< "$2" 2> /dev/null
  check "$agent: linking again changes nothing" '[ -z "$(find "$HOME/agent-kit" -type l)" ]'
  bash -e <<< "$3"
  check "$agent: uninstall removes only the link" '[ ! -e "$link" ] && [ -f "$HOME/agent-kit/skills/execute-plan/SKILL.md" ]'
}
link_lines='^(mkdir -p ~/\.(kilo|claude)/|ln )'
link_test kilo "$(commands "Option A" "Option B" | grep -E "$link_lines")" "$(commands Uninstall Troubleshooting | grep '^rm.*\.kilo/')"
link_test claude "$(commands "Option B" "4\\." | grep -E "$link_lines")" "$(commands Uninstall Troubleshooting | grep '^rm.*\.claude/')"

bash -e <<< "$(commands "1\\." "2\\." | grep '^echo .*bashrc')"
check "PATH line makes the commands available" '(source "$HOME/.bashrc"; command -v agent-status) | grep -x "$HOME/agent-kit/tools/agent-status" > /dev/null'

# The bot's service, with a stand-in for systemctl and loginctl.
for tool in systemctl sudo; do printf '#!/bin/sh\necho "%s $*" >> "%s/service"\n' "$tool" "$T" > "$T/bin/$tool"; chmod +x "$T/bin/$tool"; done
unit="$HOME/.config/systemd/user/agent-bot.service"
env PATH="$T/bin:$PATH" USER=me bash -e <<< "$(commands "Plan from Telegram" "Day to day" | grep -E '^ *(mkdir|cp|systemctl|sudo) ')"
check "bot: the service is installed and starts agent-bot" \
  'grep -qx "ExecStart=%h/agent-kit/tools/agent-bot" "$unit" && [ -x "$HOME/agent-kit/tools/agent-bot" ] && grep -q "enable --now agent-bot" "$T/service"'
env PATH="$T/bin:$PATH" bash -e <<< "$(commands Uninstall "Changing the kit" | grep -E 'agent-bot')"
check "bot: uninstall removes the service" '[ ! -e "$unit" ] && grep -q "disable --now agent-bot" "$T/service"'

cp "$T/tools/config.local.sh" "$HOME/agent-kit/tools/"
make_repo
mkdir "$T/app/.plan"; echo x > "$T/app/.plan/PLAN_a.md"
git -C "$T/app" add .plan; git -C "$T/app" commit -qm plan; git -C "$T/app" push -q origin main
agent_does 'echo "AGENT_RESULT: DONE"'
"$HOME/agent-kit/tools/agent-register" .plan/PLAN_a.md "$T/app" > "$T/out" 2>&1
check "register finds the agent" 'grep -q ^registered "$T/out" && ! grep -q "not found" "$T/out"'

cron_line=$(commands "6\\." "Your first plan" | grep -oE '\$HOME/[^ ]*agent-tick\.sh' | head -1)
env -i HOME="$HOME" PATH=/usr/bin:/bin /bin/sh -c "$cron_line"
check "the cron line runs the agent" '[ "$(runs)" = 1 ] && "$HOME/agent-kit/tools/agent-status" | grep "^app .*DONE" > /dev/null'

(cd "$HOME/agent-kit" && git init -q && git add -A)
check "git ignores settings, state and logs" \
  '! git -C "$HOME/agent-kit" ls-files | grep -E "repos\.txt|config\.local\.sh$|tools/(state|logs)|\.lock" > /dev/null'

finish
