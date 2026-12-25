---
name: create-plan
description: 'Write a phased, resumable plan file that the execute-plan skill can run, with status board, decision log, phases, tasks, gates, exit criteria, project rules, guardrails, traceability, backlog and progress log. Use when the user says "plan", "plan to" or "plan for" followed by a description. Writes .plan/PLAN_<slug>.md in the target repo.'
license: MIT
compatibility: 'Plans are run by the execute-plan skill, interactively or by the agent-tick cron loop.'
invocation: 'In chat, say `plan`, `plan to`, or `plan for` followed by the plan description (e.g. `plan implement JWT refresh token rotation`, `plan to add rate limiting to auth endpoints`, `plan for e2e test suite for the users module`).'
---

# Create Plan

## How to invoke

In your chat message, say:

```
plan <description>
plan to <description>
plan for <description>
```

Examples:

- `plan implement JWT refresh token rotation`
- `plan to add rate limiting to auth endpoints`
- `plan for e2e test suite for the users module`

The agent writes a new plan file, `.plan/PLAN_<slug>.md`, in the target repo.

## Before writing

1. Read `AGENTS.md`, `CLAUDE.md`, `README.md` and the package scripts, if they exist. Take the real lint, format, typecheck, test, build and e2e commands from them. Never invent a command.
2. Read the code the plan will change, so tasks name real files.
3. Find the base branch, the services the tests need, and the skills available in the project (`.agents/skills/`) and for the user.
4. If a choice is the owner's to make, put it in the decision log with a sensible default.

## Plan format

`execute-plan` looks sections up by number, so keep the numbers of §0 to §3 exactly as below. Use every section, in this order:

1. **Header** — plan title, created date, baseline commit, issue list, replaced plans, and how to run it.
2. **§0 How to execute this plan**
   - **§0.1 Before you start** — what to read and check first.
   - **§0.2 Status legend** — tasks: `[ ]` to do, `[~]` in progress, `[x]` done, `[!]` blocked, `[-]` skipped. Phases: `NOT STARTED`, `IN PROGRESS`, `IN REVIEW`, `DONE`.
   - **§0.3 Working rules** — one phase per run, one commit per task, one PR per phase, the owner merges.
   - **§0.4 Phase gate** — the exact commands that must pass, in one code block.
   - **§0.5 Self-review checklist** — what to check before each commit.
   - **§0.6 Project rules** — see below.
3. **§1 Goal and scope** — goal, out of scope.
4. **§2 Status board** — table: `# | Phase | Status | Depends on | Exit gate`.
5. **§3 Decision log** — table: `ID | Decision | Default | Status`.
6. **Phases (§4 onward)** — one section per phase, see below.
7. **Guardrails** — hard rules that always apply.
8. **Traceability** — table mapping audit or issue IDs to tasks.
9. **Backlog** — table of deferred items.
10. **Progress log** — append-only table: `Date | Phase | Task | Note`.

### §0.6 Project rules

Everything `execute-plan` must know about this project and can't know by itself. Write "none" where nothing applies:

- **Base branch** — where phase PRs are merged, e.g. `main`.
- **Services the gate needs** — e.g. a database for e2e tests, and which env file has the settings. Name the file only, never its values.
- **Extra checks** — checks beyond §0.4, and from which phase they apply, e.g. a production smoke test from Phase 4.
- **Read-only files** — files the agent must not change.
- **Skill install commands** — a command to install a named skill that is missing.
- **Allowed interface changes** — planned changes to public routes, APIs or schemas, with their decision ID.

### Phases and tasks

```
## <n>. Phase <N> — <title>

- [ ] **P<N>-1 — <title>** (skill: <skill-name>)
  - Do: implementation steps, naming real files
  - Ref: example code or file to follow (optional)
  - Verify: command or test whose success proves the task is done

**Exit:** <statements that must all be true to close the phase>
```

## Rules

- Name the file `.plan/PLAN_<kebab-case-slug>.md`. The slug becomes part of every branch name (`phase/<slug>/<N>-<phase>`), so keep it short and don't reuse the slug of an earlier plan in the same repo.
- Size each phase for one run and one reviewable PR, usually 2 to 5 tasks. Each phase must leave the project working.
- Every task has at least one Verify line that can be checked by a test or command.
- Name a skill only if it exists or §0.6 says how to install it; otherwise leave `(skill: ...)` out.
- Tasks that need the owner are marked `OWNER`: the agent prepares the commands but does not run them.
- No secrets, `.env*` values, server addresses or SSH keys in the plan.
- All task boxes start as `[ ]` and all phases as `NOT STARTED`. The progress log starts with one row: plan created.
- Don't commit or push the plan unless the owner asks.

## After writing

Tell the owner the file path, the open decisions, and the next steps:

1. Review the plan and answer the open decisions.
2. Run it, one of these ways:
   - Unattended, with a plan PR: `~/agent-kit/tools/agent-plan publish .plan/PLAN_<slug>.md`. It opens a pull request with only the plan. Merging it starts phase 1.
   - Unattended, without a plan PR: commit the plan, get it onto the base branch on GitHub, then run `~/agent-kit/tools/agent-register .plan/PLAN_<slug>.md`. This refuses a plan that isn't on the base branch.
   - Interactive: commit the plan, get it onto the base branch on GitHub, then say `execute .plan/PLAN_<slug>.md`.

## Example output

````
# Plan: user profile API

Created: 2026-12-10
Baseline: commit <current-head>
Issue list: none
Replaces: none

Run with the `execute-plan` skill: `execute .plan/PLAN_user-profile-api.md`. One phase per run: the agent commits each task and opens one PR for the phase; the owner reviews and merges it.

---

## 0. How to execute this plan

### 0.1 Before you start
- Read this plan and the files the phase names.

### 0.2 Status legend
Tasks: `[ ]` to do, `[~]` in progress, `[x]` done, `[!]` blocked, `[-]` skipped
Phases: NOT STARTED, IN PROGRESS, IN REVIEW, DONE

### 0.3 Working rules
- One phase per run, one commit per task, one PR per phase. The owner merges.

### 0.4 Phase gate
```bash
npm run lint
npm run test
npm run build
```

### 0.5 Self-review checklist
- [ ] Only files the task needs were changed.
- [ ] New behaviour has tests.
- [ ] No secrets in code, logs or commits.

### 0.6 Project rules
- Base branch: `main`
- Services the gate needs: none
- Extra checks: none
- Read-only files: none
- Skill install commands: none
- Allowed interface changes: new `/profile` endpoints (D-1)

## 1. Goal and scope
**Goal:** ...
**Out of scope:** ...

## 2. Status board
| # | Phase | Status | Depends on | Exit gate |
|---|-------|--------|------------|-----------|
| 1 | Profile service | NOT STARTED | none | gate green |
| 2 | Profile endpoints | NOT STARTED | 1 | gate green |

## 3. Decision log
| ID | Decision | Default | Status |
|----|----------|---------|--------|
| D-1 | Endpoint path | `/profile` | OPEN |

---

## 4. Phase 1 — Profile service

- [ ] **P1-1 — Create the Profile entity and service**
  - Do: ...
  - Verify: ...

**Exit:** ...

## 5. Phase 2 — Profile endpoints
...

## 6. Guardrails
...

## 7. Traceability
...

## 8. Backlog
...

## 9. Progress log
| Date | Phase | Task | Note |
|------|-------|------|------|
| 2026-12-10 | none | none | Plan created. |
````
