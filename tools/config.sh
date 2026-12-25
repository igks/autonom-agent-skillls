# shellcheck shell=bash disable=SC2034  # settings are used by the scripts that source this file
# ~/agent-kit/tools/config.sh — default settings for the agent loop. Sourced by lib.sh.
# Put your own values in config.local.sh (see config.local.example.sh), not here.

# GitHub login whose PR comments/reviews count as owner feedback.
# Required: set it in config.local.sh.
OWNER=""

# Required: "kilo" or "claude". Set it in config.local.sh.
AGENT=""

# Models to try, in order. Empty means the defaults at the end of this file.
MODELS=()

# How the agent is started. Empty means the defaults at the end of this file.
AGENT_RUN=()
MODEL_FLAG=""

# Max time for one agent run. A phase with several TDD tasks on a free model can be slow.
# A killed run keeps its committed tasks and resumes on the next tick.
RUN_TIMEOUT="90m"

# When every model fails without progress, pause all repos for this long (rate limits).
COOLDOWN_MIN=60

# Failed runs in a row (no progress, not rate limits) before a repo is PAUSED.
MAX_FAILS=3

# A PAUSED repo retries by itself after this many hours.
AUTO_RETRY_HOURS=6

# Keep run logs this many days.
LOG_DAYS=7

# Needed even if your ~/.bashrc sets PATH: cron does not read that file and has a minimal PATH.
# Add wherever kilo or claude, gh, node, jq live.
export PATH="$HOME/.npm-global/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

# Optional: Telegram messages. Without these, messages are skipped.
TELEGRAM_BOT_TOKEN=""
TELEGRAM_CHAT_ID=""
TELEGRAM_BASE_URL="https://api.telegram.org"

# Optional: planning with agent-plan and the Telegram bot.
# Folder that holds the project folders, e.g. "$HOME/apps". The bot only uses repos directly inside it.
PROJECTS_ROOT=""
# "kilo" or "claude". Empty means the same as AGENT.
PLANNER=""
# Model for planning. Empty means the defaults at the end of this file.
PLAN_MODEL=""
# Max time for one answer from the planner.
PLAN_TIMEOUT="15m"

# Called by the loop: $1 = title, $2 = body. Sent as one message. Never stops the loop.
notify() {
  "$AGENT_HOME/agent-notify" "$1
$2" > /dev/null 2>&1 || log "notification failed: $1"
}

# Your own settings win over everything above.
if [ -f "$AGENT_HOME/config.local.sh" ]; then
  # shellcheck source=/dev/null
  source "$AGENT_HOME/config.local.sh"
fi

# Defaults for the chosen agent, used only for what config.local.sh did not set.
# Both start without permission questions, because nobody is there to answer.
case "$AGENT" in
  kilo)
    [ "${#AGENT_RUN[@]}" -gt 0 ] || AGENT_RUN=(kilo run --auto)
    [ -n "$MODEL_FLAG" ] || MODEL_FLAG="-m"
    [ "${#MODELS[@]}" -gt 0 ] || MODELS=("openrouter/openrouter/free" "kilo/kilo-auto/free")
    ;;
  claude)
    [ "${#AGENT_RUN[@]}" -gt 0 ] || AGENT_RUN=(claude -p --dangerously-skip-permissions)
    [ -n "$MODEL_FLAG" ] || MODEL_FLAG="--model"
    [ "${#MODELS[@]}" -gt 0 ] || MODELS=("sonnet")
    ;;
esac

# Defaults for planning. Kilo never gets a paid model that you did not choose.
[ -n "$PLANNER" ] || PLANNER=$AGENT
if [ -z "$PLAN_MODEL" ]; then
  if [ "$PLANNER" = claude ]; then PLAN_MODEL="opus"
  elif [ "$AGENT" = kilo ]; then PLAN_MODEL=${MODELS[0]}
  else PLAN_MODEL="openrouter/openrouter/free"; fi
fi
