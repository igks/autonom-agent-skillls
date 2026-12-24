#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # check evaluates its condition later, so quotes and "unused" values are intended
# config.sh: required settings, defaults and what config.local.sh can change.
# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
LOCAL="$AGENT_HOME/config.local.sh"

check "no settings: clear error" '! "$AGENT_HOME/agent-status" > "$T/out" 2>&1 && grep -q "OWNER is not set" "$T/out"'
cp "$KIT/tools/config.local.example.sh" "$LOCAL"
check "example not filled in: clear error" '! "$AGENT_HOME/agent-status" > "$T/out" 2>&1 && grep -q "AGENT must be" "$T/out"'

starts() {    # <name> <expected command> <settings>
  local got want=$2
  printf '%s\n' "$3" > "$LOCAL"
  got=$(bash -uc 'source "$AGENT_HOME/config.sh"; echo "${AGENT_RUN[*]} $MODEL_FLAG ${MODELS[*]}"')
  check "$1" '[ "$got" = "$want" ]'
}
starts "Kilo defaults" "kilo run --auto -m openrouter/openrouter/free kilo/kilo-auto/free" 'AGENT=kilo'
starts "Claude Code defaults" "claude -p --dangerously-skip-permissions --model sonnet" 'AGENT=claude'
starts "own start command" "claude -p --verbose --model sonnet" $'AGENT=claude\nAGENT_RUN=(claude -p --verbose)'
starts "own flag and models" "kilo run --auto --model x y" $'AGENT=kilo\nMODEL_FLAG=--model\nMODELS=(x y)'

finish
