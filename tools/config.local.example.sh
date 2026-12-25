# shellcheck shell=bash disable=SC2034  # settings are used by the scripts that source this file
# Copy this file to config.local.sh and fill it in. Git ignores config.local.sh.
# Any setting from config.sh can be changed here.

# Required: the GitHub login whose merges and PR comments the loop follows.
OWNER="your-github-login"

# Required: the agent the loop runs, "kilo" or "claude".
AGENT="kilo-or-claude"

# Optional: Telegram messages about pull requests and repos that need you.
# Without these, messages are skipped.
# TELEGRAM_BOT_TOKEN=""
# TELEGRAM_CHAT_ID=""

# Optional: folders with kilo, claude, node or gh that cron can't find.
# export PATH="/path/to/bin:$PATH"

# Optional: models to try, in order.
# Kilo: names from "kilo models". Claude Code: e.g. "sonnet" or "opus".
# MODELS=("first-model" "second-model")

# Optional: another way to start the agent. Leave this out to use the default.
# The loop adds the model and the prompt at the end, and nobody can answer questions.
# AGENT_RUN=(claude -p --permission-mode acceptEdits)

# Optional: plan from Telegram. See "Plan from Telegram" in the README.
# The folder that holds the loop's project folders. Keep your own working copies elsewhere.
# PROJECTS_ROOT="$HOME/apps"
# The agent that writes plans, if it is not the same as AGENT.
# PLANNER="claude"
# The model that writes plans. Every phase depends on the plan, so use a good one.
# Kilo: a name from "kilo models", e.g. "openrouter/anthropic/claude-sonnet-5.6" (paid). Claude Code: e.g. "opus".
# PLAN_MODEL=""
