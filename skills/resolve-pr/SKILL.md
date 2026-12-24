---
name: resolve-pr
description: Resolve a GitHub PR by fetching its context and comments, applying reviewer-requested code changes, verifying with lint/typecheck/tests, committing, pushing, responding to comments, and sending a Telegram summary via the notifier skill.
---

# Resolve PR Skill

## Trigger

```
resolve pr <pr-number | branch>
```

Examples:

```
resolve pr 42
resolve pr feature/login-fix
```

## Prerequisites

- `gh` CLI authenticated (`gh auth status` shows logged in)
- Local git repo present in the working directory
- Notifier skill available (`~/.config/kilo/skills/notifier/SKILL.md`) for the final Telegram summary

## Protocol

### Step 1 — Fetch PR context

Determine the repo and PR number from the argument:

- If a number (`42`): `gh pr view 42 --repo <owner/repo> --json number,title,body,author,base,head,state`
- If a branch name: `gh pr list --repo <owner/repo> --head <branch> --json number,title,body,author,base,head,state`

Fetch the diff and changed files:

```
gh pr diff <number> --repo <owner/repo>
gh pr view <number> --repo <owner/repo> --json files
```

### Step 2 — Gather comments and reviews

List all review comments and general PR comments:

```
gh pr view <number> --comments --repo <owner/repo>
gh api repos/<owner>/<repo>/pulls/<number>/comments
```

### Step 3 — Set up local working branch

Fetch and checkout the PR branch if available locally; otherwise create a work branch:

```
git fetch origin
git checkout pr/<number>          # if PR branch exists locally
# or:
git checkout <base-branch>
git checkout -b pr-resolve/<number>
git cherry-pick <pr-head-commit>  # or merge PR branch
```

### Step 4 — Categorize each comment

Classify each comment as:

- **Code change required** — bug, logic error, style violation
- **Question / clarification** — reply on GitHub, no code change
- **Already resolved** — comment on outdated code, mark resolved
- **Out of scope** — defer to follow-up issue

### Step 5 — Implement fixes

For each code-change comment:

- Locate the referenced file/line from the diff
- Make the minimal change
- Add/update tests if the comment implies behavior change

### Step 6 — Verify

Run available project checks:

```
npm run lint        # or equivalent
npm run test        # or equivalent
npm run typecheck   # or equivalent
npm run build       # or equivalent
```

Fix any failures before committing.

### Step 7 — Commit and push

One commit per logical fix:

```
git add <files>
git commit -m "fix: address PR review comments on #<number>"
git push origin pr-resolve/<number>
```

### Step 8 — Respond to comments

Reply on GitHub to each resolved comment explaining what changed; mark the conversation as resolved. For questions needing owner input, ask and wait.

### Step 9 — Send notification via notifier skill

After fixes are pushed and comments resolved, send a Telegram summary:

```
Phase/PR: <number> — PR resolved
Tasks:
- <fix 1 summary>
- <fix 2 summary>
PR URL: https://github.com/<owner>/<repo>/pull/<number>
Status: awaiting re-review / ready to merge
```

Load `.env` first:

```bash
set -a; . /home/igks/apps/notifier/.env; set +a
notify "PR #<number> resolved" "" "Markdown"
```

Or use the HTTP endpoint:

```bash
curl -X POST http://127.0.0.1:8765/notify \
  -H "Content-Type: application/json" \
  -d '{"text":"PR #<number> resolved — awaiting re-review","parse_mode":"Markdown"}'
```

## Rules

- Never amend or squash an earlier task's commit
- Never mix two unrelated fixes in one commit
- Keep secrets and `.env*` values out of commits and notifications
- If a fix is more than trivial, stop and report instead of proceeding
- Request re-review from the original reviewer(s) after all code-change comments are addressed
