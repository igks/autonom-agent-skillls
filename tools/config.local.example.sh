# shellcheck shell=bash disable=SC2034  # settings are used by the scripts that source this file
# Copy this file to config.local.sh and fill it in. Git ignores config.local.sh.
# Any setting from config.sh can be changed here.

# Required: the GitHub login whose merges and PR comments the loop follows.
OWNER="your-github-login"

# ---- Choose your agents: "kilo" or "claude" ---------------------------------
# To switch later, change only these two lines.

# Required: the agent the loop runs to build the phases.
AGENT="kilo-or-claude"
# The agent that writes plans from Telegram. Same as AGENT unless you name another one.
PLANNER="$AGENT"

# ---- Building: settings for each agent --------------------------------------
# MODELS: models to try, in order.
# AGENT_RUN: another way to start the agent. Leave it out to use the default. The loop adds
# the model and the prompt at the end, and nobody can answer questions.
case "$AGENT" in
  claude)
    MODELS=("sonnet")    # or "opus"
    # AGENT_RUN=(claude -p --permission-mode acceptEdits)
    ;;
  kilo)
    MODELS=("openrouter/openrouter/free" "kilo/kilo-auto/free")    # names from "kilo models"
    # AGENT_RUN=(kilo run --auto)
    ;;
esac

# ---- Planning: one model for each agent -------------------------------------
# Every phase depends on the plan, so use a good model.
case "$PLANNER" in
  claude) PLAN_MODEL="opus" ;;
  # A name from "kilo models". Better but paid: "openrouter/anthropic/claude-sonnet-5.6"
  kilo) PLAN_MODEL="openrouter/openrouter/free" ;;
esac

# ---- Shared settings (optional) ---------------------------------------------

# Telegram messages about pull requests and repos that need you.
# Without these, messages are skipped.
# TELEGRAM_BOT_TOKEN=""
# TELEGRAM_CHAT_ID=""

# Plan from Telegram. See "Plan from Telegram" in the README.
# The folder that holds the loop's project folders. Keep your own working copies elsewhere.
# PROJECTS_ROOT="$HOME/apps"

# Folders with kilo, claude, node or gh that cron can't find.
# export PATH="/path/to/bin:$PATH"
