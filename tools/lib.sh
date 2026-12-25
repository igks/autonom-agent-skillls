#!/usr/bin/env bash
# ~/agent-kit/tools/lib.sh — shared functions for agent-tick, agent-register, agent-plan, agent-status, agent-feedback.

AGENT_HOME="${AGENT_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck source=config.sh
source "$AGENT_HOME/config.sh"

if [ -z "$OWNER" ]; then
  echo "OWNER is not set. Copy $AGENT_HOME/config.local.example.sh to $AGENT_HOME/config.local.sh and fill it in." >&2
  exit 1
fi
case "$AGENT" in
  kilo|claude) ;;
  *) echo "AGENT must be \"kilo\" or \"claude\". Set it in $AGENT_HOME/config.local.sh." >&2; exit 1 ;;
esac

REGISTRY="$AGENT_HOME/repos.txt"     # lines: /abs/repo/path|path/to/plan.md
STATE_DIR="$AGENT_HOME/state"
LOG_DIR="$AGENT_HOME/logs"
COOLDOWN_FILE="$STATE_DIR/cooldown-until"
PLANNING_DIR="$STATE_DIR/planning"   # one folder per repo with a planning record
LOCK_DIR="$STATE_DIR/locks"          # lock files are never deleted, or two processes could hold "the same" lock
mkdir -p "$STATE_DIR" "$LOG_DIR" "$LOCK_DIR"

log() { echo "$(date '+%F %T') $*" >> "$LOG_DIR/tick.log"; }

repo_key() { basename "$1"; }

get_state() { local f="$STATE_DIR/$1.$2"; if [ -f "$f" ]; then cat "$f"; else echo "${3:-}"; fi; }
set_state() { echo "$3" > "$STATE_DIR/$1.$2"; }
clear_state() { rm -f "$STATE_DIR/$1".*; }

# One process at a time may use a repo's folder. Fails if it is taken. Ends with the process or unlock_repo.
lock_repo() { exec 8> "$LOCK_DIR/$1" && flock -n 8; }
unlock_repo() { exec 8>&-; }

# Planning record of a repo: a plan that is being written or reviewed. Separate from the state
# above, so that agent-register --reset and --remove don't delete it.
#   status  CHATTING, PR_OPEN (the loop leaves the repo alone) or MERGED (waiting to be registered)
#   plan, base, dir, pr, reported
#   chat: planner, session, request, draft, turn (set while the planner works), cancelled
#   review: feedback, tries, revising (set while the planner works)
plan_get() { cat "$PLANNING_DIR/$1/$2" 2> /dev/null; }
plan_set() { mkdir -p "$PLANNING_DIR/$1" && printf '%s\n' "$3" > "$PLANNING_DIR/$1/$2"; }
plan_drop() { rm -rf "${PLANNING_DIR:?}/${1:?}"; }

in_cooldown() {
  [ -f "$COOLDOWN_FILE" ] && [ "$(date +%s)" -lt "$(cat "$COOLDOWN_FILE")" ]
}
start_cooldown() {
  echo $(( $(date +%s) + COOLDOWN_MIN * 60 )) > "$COOLDOWN_FILE"
  log "cooldown ${COOLDOWN_MIN}m (all models failed)"
}

# Read registry into REPO_LINES (kept out of stdin so the agent can't swallow it).
load_registry() {
  REPO_LINES=()
  [ -f "$REGISTRY" ] || return 0
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    REPO_LINES+=("$line")
  done < "$REGISTRY"
}

# ---- GitHub checks (run inside the repo folder; no model calls) -----------

# Branch prefix for a plan's phases: .plan/PLAN_My-Plan.md -> phase/my-plan/
# execute-plan §9 describes the same rule; keep them in step.
branch_prefix() {
  local slug
  slug=$(basename "$1" .md)
  slug=$(sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' <<< "$(tr '[:upper:]' '[:lower:]' <<< "${slug#PLAN_}")")
  echo "phase/${slug:-plan}/"
}

# Prints "<number> <STATE>" of the newest phase PR of a plan.
latest_phase_pr() {
  local prefix
  prefix=$(branch_prefix "$1")
  gh pr list --state all --limit 50 --json number,state,headRefName,createdAt \
    --jq "map(select(.headRefName | startswith(\"$prefix\")))"' | sort_by(.createdAt) | last // empty | "\(.number) \(.state)"'
}

# Prints new feedback on a PR as JSON. Used by the loop and, through agent-feedback, by the skills.
#   pr_feedback <pr> [extra trusted login ...]
# Feedback is new until its ID is listed in an "addressed:" comment, so comments posted
# while the agent is working are not missed. An "addressed:" comment without a list
# counts as handling everything posted before it.
# Fails if GitHub can't be read completely.
pr_feedback() {
  local pr=$1 repo me conv inline reviews extra
  shift
  repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) || return 1
  me=$(gh api user --jq .login 2>/dev/null) || me=$OWNER
  conv=$(gh api --paginate "repos/$repo/issues/$pr/comments") || return 1
  inline=$(gh api --paginate "repos/$repo/pulls/$pr/comments") || return 1
  reviews=$(gh api --paginate "repos/$repo/pulls/$pr/reviews") || return 1
  extra=$(jq -cn '$ARGS.positional' --args -- "$@") || return 1

  jq -n --arg owner "$OWNER" --arg me "$me" --argjson extra "$extra" \
    --slurpfile conv <(printf '%s' "$conv") \
    --slurpfile inline <(printf '%s' "$inline") \
    --slurpfile reviews <(printf '%s' "$reviews") '
    def login: (.user.login // "") | ascii_downcase;
    def text: .body // "";
    def is_reply: text | test("^\\s*addressed:"; "i");
    ([$owner] + $extra | map(ascii_downcase)) as $trusted
    | ([$owner, $me] | map(ascii_downcase)) as $agents
    | ($conv | add // []) as $conv
    | [$conv[] | select(is_reply and (login | IN($agents[])))] as $replies
    | [$replies[] | text | scan("<!-- agent-handled:([^>]*)-->") | .[0] | splits("\\s+")] as $handled
    | ([$replies[] | select(text | contains("agent-handled:") | not) | .created_at] | max // "") as $handled_until
    | [ ($conv[] | {id: "c\(.id)", type: "conversation", at: .created_at, login: login, body: text, reply: is_reply}),
        (($inline | add // [])[] | {id: "i\(.id)", type: "inline", at: .created_at, login: login, body: text, reply: is_reply,
                                    path: .path, line: (.line // .original_line)}),
        (($reviews | add // [])[]
          | select(.state == "CHANGES_REQUESTED" or (.state == "COMMENTED" and text != ""))
          | {id: "r\(.id)", type: "review", at: .submitted_at, login: login, body: text, reply: is_reply})
      ]
    | map(select((.reply | not) and .at > $handled_until and (.id | IN($handled[]) | not)) | del(.reply))
    | sort_by(.at)
    | [.[] | select(.login | IN($trusted[]))] as $items
    | {items: $items,
       ignored_authors: ([.[] | select(.login | IN($trusted[]) | not) | .login] | unique),
       handled_line: "<!-- agent-handled: \([$items[].id] | join(" ")) -->"}'
}

# True if the PR has new feedback. Leaves its handled line in NEW_FEEDBACK.
has_new_feedback() {
  local out
  out=$(pr_feedback "$1" 2>/dev/null) || return 1   # GitHub unreachable: try next tick
  [ "$(jq '.items | length' <<< "$out")" -gt 0 ] || return 1
  NEW_FEEDBACK=$(jq -r .handled_line <<< "$out")
}

# True if the same feedback keeps waking the agent because it never gets marked as handled.
feedback_stuck() {
  local name=$1 runs=1
  [ -n "$NEW_FEEDBACK" ] || return 1
  [ "$NEW_FEEDBACK" = "$(get_state "$name" feedback)" ] && runs=$(( $(get_state "$name" feedback-runs 0) + 1 ))
  set_state "$name" feedback "$NEW_FEEDBACK"
  set_state "$name" feedback-runs "$runs"
  [ "$runs" -gt "$MAX_FAILS" ] || return 1
  set_state "$name" result BLOCKED
  log "$name: BLOCKED, same feedback still open after $MAX_FAILS runs"
  notify "$name: agent blocked" "The same PR comments are still open after $MAX_FAILS runs.
Check the PR, then run: agent-register --reset $(pwd)"
}

# Should a repo that is waiting for review be woken up?
phase_pr_changed() {
  local info n st
  info=$(latest_phase_pr "$1") || return 1      # GitHub unreachable: don't wake, try next tick
  [ -z "$info" ] && return 0               # no phase PR yet: wake
  read -r n st <<< "$info"
  case "$st" in
    MERGED|CLOSED) return 0 ;;             # approve phase, or report closed PR
    *) has_new_feedback "$n" ;;
  esac
}

# ---- Running the agent -----------------------------------------------------

# Clean slate before a run. Keeps commits; drops uncommitted edits of a killed run.
# Ignored files (.env.local, node_modules) are kept. Use a dedicated clone for the agent.
# Fails if any step fails, so the agent never starts from outdated code.
prepare_worktree() {
  { git reset --hard -q && git clean -fdq && git fetch -q --prune origin; } 2>> "$LOG_DIR/tick.log"
}

run_agent() {
  local name=$1 plan=$2 m logf res head_before fails limited=0
  local prompt
  prompt="Use the execute-plan skill. execute $plan
Mode: unattended
OWNER: $OWNER
BRANCH_PREFIX: $(branch_prefix "$plan")"

  if ! prepare_worktree; then
    log "$name: could not clean or fetch the repo, skipped until next tick"
    return 1
  fi
  head_before=$(git rev-parse HEAD)

  for m in "${MODELS[@]}"; do
    logf="$LOG_DIR/$name-$(date +%Y%m%d-%H%M%S).log"
    log "$name: start model=$m log=$logf"

    local cmd=("${AGENT_RUN[@]}" "$MODEL_FLAG" "$m")
    timeout --kill-after=60s "$RUN_TIMEOUT" "${cmd[@]}" "$prompt" < /dev/null > "$logf" 2>&1

    # shellcheck disable=SC2016  # the backtick is a character to match, not a command
    res=$(grep -E '^[[:space:]`*]*AGENT_RESULT:[[:space:]]*(PHASE_CLOSED|FIXED|WAITING|BLOCKED|DONE)[[:space:]`*]*$' "$logf" \
          | tail -1 | grep -oE '(PHASE_CLOSED|FIXED|WAITING|BLOCKED|DONE)')

    if [ -n "$res" ]; then
      set_state "$name" result "$res"
      set_state "$name" fails 0
      log "$name: result=$res"
      case "$res" in
        DONE)
          notify "$name: plan complete" "All phases in $plan are DONE." ;;
        BLOCKED)
          notify "$name: agent blocked" "$(grep -v 'AGENT_RESULT' "$logf" | tail -n 15 | cut -c1-300)
Fix the cause, clear [!] in the plan if set, then run: agent-register --reset $(pwd)" ;;
      esac
      return 0
    fi

    log "$name: no result line from $m"
    grep -qiE 'rate.?limit|429|quota|too many requests|usage limit|limit reached|hit your .{0,20}limit' "$logf" && limited=1
    if ! prepare_worktree; then
      set_state "$name" result FAILED
      log "$name: could not clean or fetch the repo after the run, will retry next tick"
      return 1
    fi

    # Killed mid-phase but tasks were committed: progress, not a failure. Resume next tick.
    if [ "$(git rev-parse HEAD)" != "$head_before" ]; then
      set_state "$name" result FAILED
      log "$name: partial progress, will resume next tick"
      return 0
    fi
  done

  # Every model failed without progress. Pause all repos for a while.
  start_cooldown
  if [ "$limited" = 1 ]; then
    set_state "$name" result FAILED
    log "$name: rate limited, not counted as a failure"
    return 1
  fi

  fails=$(( $(get_state "$name" fails 0) + 1 ))
  set_state "$name" fails "$fails"
  if [ "$fails" -ge "$MAX_FAILS" ]; then
    set_state "$name" result PAUSED
    set_state "$name" until $(( $(date +%s) + AUTO_RETRY_HOURS * 3600 ))
    log "$name: PAUSED after $fails failed runs"
    notify "$name: agent paused" "No result after $fails runs. Auto-retry in ${AUTO_RETRY_HOURS}h. Log: $logf"
  else
    set_state "$name" result FAILED
  fi
  return 1
}

process_repo() {
  local dir=$1 plan=$2 name rc=0
  name=$(repo_key "$dir")

  if [ ! -d "$dir/.git" ]; then
    log "$name: folder missing ($dir), skipped"
    return 0
  fi
  if ! lock_repo "$name"; then
    log "$name: folder is in use, skipped until next tick"
    return 0
  fi
  case "$(plan_get "$name" status)" in
    CHATTING|PR_OPEN) ;;                  # a plan is being written or reviewed here
    *) process_locked_repo "$dir" "$plan" "$name" || rc=$? ;;
  esac
  unlock_repo
  return "$rc"
}

process_locked_repo() {
  local dir=$1 plan=$2 name=$3 last
  cd "$dir" || return 0

  last=$(get_state "$name" result START)
  case "$last" in
    DONE|BLOCKED) return 0 ;;
    PAUSED)
      [ "$(date +%s)" -ge "$(get_state "$name" until 0)" ] || return 0
      set_state "$name" fails 0 ;;
    PHASE_CLOSED|FIXED|WAITING)
      NEW_FEEDBACK=""
      phase_pr_changed "$plan" || return 0
      feedback_stuck "$name" && return 0 ;;
    *) ;;  # START, FAILED, PAUSED after its wait: run
  esac

  run_agent "$name" "$plan"
}