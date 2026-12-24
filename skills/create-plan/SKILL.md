---
name: create-plan
description: Generate a comprehensive resumable plan based on user input. The generated plan format follows the example from `.agents/.plan/PLAN_core.md` (core-api-nest repo). Invoke the skill with `plan`, `plan to`, or `plan for` followed by the plan description. The agent writes a new plan file (default `.plan/PLAN_<slug>.md`) with status board, phases, tasks, gates, exit criteria, decision log, guardrails, traceability, backlog, and progress log sections.
license: MIT
compatibility: Works with the `plan-execute` skill for phased execution in the core-api-nest repo.
invocation: In chat, say `plan`, `plan to`, or `plan for` followed by the plan description (e.g. `plan implement JWT refresh token rotation`, `plan to add rate limiting to auth endpoints`, `plan for e2e test suite for the users module`).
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

The agent loads this skill and writes a new plan file under `.plan/` with a default name `.plan/PLAN_<slug>.md`.

## Plan format (follows `.agents/.plan/PLAN_core.md`)

Every generated plan includes these sections, in order:

1. **Header** — plan title, created date, baseline commit, issue list, replaced plans, execution instruction (`Execute with the plan-execute skill`).
2. **§0 How to execute this plan** — before-you-start, status legend (`[ ]` `[~]` `[x]` `[!]` `[-]`), phase gate command, self-review checklist, independent review at phase close.
3. **§1 Goal and scope** — goal, out of scope.
4. **§2 Status board** — table: `# | Phase | Status | Depends on | Exit gate`, plus `One PR per phase`.
5. **§3 Decision log** — table: `ID | Decision | Default | Status`.
6. **Phases (§4..§N)** — one section per phase: `## <n>. Phase <n> — <title>` followed by task checkboxes `- [ ] P<n>-<m> — <title> (skill: <skill>)` with `Do` bullets and `Verify` lines, then an `**Exit:**` line.
7. **§<n+1> Guardrails** — hard rules that always apply.
8. **§<n+2> Traceability** — table mapping audit/item IDs to tasks.
9. **§<n+3> Backlog** — table of deferred items.
10. **§<n+4> Progress log** — append-only table: `Date | Phase | Task | Note`.

## Task format

Each task uses:

```
- [ ] **P<n>-<m> — <title>** (skill: <skill-name>)
  - Do bullets describing implementation steps
  - Verify: command or test whose success proves the task is done
```

## Phase sections

Each phase:

```
## <n>. Phase <n> — <title>

- [ ] **P<n>-1 — <title>** (skill: ...)
  - ...
  - Verify: ...

- [ ] **P<n>-2 — <title>** (skill: ...)
  - ...
  - Verify: ...

**Exit:** <exit criteria>
```

## Rules

- Name the file `.plan/PLAN_<kebab-case-slug>.md` under the target repo's `.plan/` directory.
- Use the plan-execute skill naming for phases and tasks (`P<N>-<n>`).
- Status board phases start as `NOT STARTED`; dependencies listed.
- Phase gate uses the repo's lint/format/typecheck/test/build/e2e commands (check `AGENTS.md` first).
- Every task names a skill; the agent reads that skill's `SKILL.md` and `references/` before executing.
- OWNER-marked tasks require owner action; the agent prepares commands but does not run them.
- No secrets, no `.env*` values, no server addresses or SSH keys in the plan.
- Progress log starts with one row: plan creation date and note.
- All task checkboxes start as `[ ]`; all phases start as `NOT STARTED`.

## Example output

```
# Plan: implement user profile API

Created: 2026-12-10
Baseline: commit <current-head>
Issue list: none
Replaces: none

Execute with the `plan-execute` skill: `execute .plan/PLAN_implement-user-profile-api.md`. One task per run; the agent commits each task and opens one PR per phase; the owner reviews each phase.

---

## 0. How to execute this plan

### 0.1 Before you start
...

## 1. Goal and scope
...

## 2. Status board
| # | Phase | Status | Depends on | Exit gate |
|---|-------|--------|------------|-----------|
| 1 | Profile service | NOT STARTED | — | gate green |
| 2 | Profile endpoints | NOT STARTED | 1 | gate green |

One PR per phase.

## 3. Decision log
| ID | Decision | Default | Status |
|----|----------|---------|--------|

---

## 4. Phase 1 — Profile service

- [ ] **P1-1 — Create Profile entity and module** (skill: nestjs-data)
  - ...
  - Verify: ...

**Exit:** ...

## <n>. Guardrails
...

## <n+1>. Traceability
...

## <n+2>. Backlog
...

## <n+3>. Progress log
| Date | Phase | Task | Note |
|------|-------|------|------|
| 2026-12-10 | — | — | Plan created. |
```
