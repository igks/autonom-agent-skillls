#!/usr/bin/env bash
# ~/agent-kit/tools/agent-tick.sh — run by cron every 5 minutes.
# Polls GitHub for each registered repo and wakes the agent only when there is work.
set -uo pipefail

AGENT_HOME="${AGENT_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck source=lib.sh
source "$AGENT_HOME/lib.sh"

# Start plans whose pull request is merged. Has its own lock, so a long run or a cooldown doesn't delay it.
"$AGENT_HOME/agent-plan" check

# One tick at a time. Released automatically if this process dies.
exec 9> "$AGENT_HOME/.lock"
flock -n 9 || exit 0

find "$LOG_DIR" -name '*.log' ! -name tick.log -mtime +"$LOG_DAYS" -delete 2>/dev/null

in_cooldown && exit 0

load_registry
for line in "${REPO_LINES[@]}"; do
  dir=${line%%|*}
  plan=${line#*|}
  process_repo "$dir" "$plan" || true
  in_cooldown && break     # models exhausted: stop for all repos
done