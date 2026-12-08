---
name: plan
description: >-
  Create, list and archive structured implementation plans for features, bug fixes, refactors,
  or any multi-step engineering work. Use this skill whenever the user asks to "plan", "design an
  approach", "figure out next steps", "break down this task", "how should we implement", or any
  variation of wanting to think through an approach before coding. Also trigger when the user
  says things like "let's think about how to do X", "what's the best way to implement Y", "I need
  a plan for Z", "archive plan 3", "close the auth plan", or "list plans". Plans are saved to
  `.dev/plans/` as numbered files (`NNN-name.md`) so they persist across conversations and agents;
  finished plans are moved to `.dev/plans/archive/`.
metadata:
  domain: engineering
---

# Plan Feature Skill

> **Invoke when:** User asks to plan, design an approach, break down a task, or think through how to implement something before writing code — or to list or archive existing plans.

Plans live in `.dev/plans/` at the repository root, independent of the agent (Claude Code, pi, …):

```
.dev/plans/
  003-add-auth-middleware.md
  004-fix-race-condition.md
  archive/
    001-compact-init-repo-skill.md
    002-split-container-env.md
```

## When to use this

Any time the user wants to think through an approach before (or instead of) jumping into code. This includes:

- Planning a new feature end-to-end
- Breaking down a large task into manageable steps
- Deciding on next steps for ongoing work
- Designing an approach for a bug fix or refactor
- Scoping out what a migration or upgrade involves

## How to create a plan

### 1. Understand the task

Before writing anything, gather enough context to write a useful plan:

- Check `.dev/plans/` for an existing plan that already covers the task — if one exists, update it instead of creating a duplicate
- Read relevant files in the codebase to understand the current state
- Look at related code, tests, and configuration
- Check git history if it helps understand recent changes or intent
- Ask the user clarifying questions if the request is ambiguous — but don't over-ask. Make reasonable assumptions and flag them in the plan.

### 2. Choose a number and name

The filename is `NNN-<name>.md`:

- `NNN` is a zero-padded, three-digit sequence number. Use the highest number found in **both** `.dev/plans/` and `.dev/plans/archive/`, plus one (start at `001`). Numbers are never reused, so "plan 7" always refers to the same plan.
- `<name>` is a short, lowercase, kebab-case description.

Examples:

- `001-add-auth-middleware.md`
- `002-migrate-to-postgres.md`
- `003-fix-race-condition.md`
- `004-refactor-api-layer.md`

Pick a name that someone scanning the directory would immediately understand.

### 3. Write the plan

Use the template below. Not every section applies to every plan — use judgment. A small bug fix might just need Steps and a couple of assumptions. A large feature needs the full treatment.

### 4. Save and present

- Save to `.dev/plans/NNN-<name>.md` (create the directory if it doesn't exist)
- Present a brief summary to the user with a link to the file
- If there are open questions, surface them clearly so the user can respond

## Plan lifecycle

Status values in the plan header:

- `Draft` — written, not yet agreed on
- `Active` — being implemented
- `Done` — completed
- `Abandoned` — dropped (add one line explaining why)

Update the status as work progresses (e.g. set `Active` when implementation starts).

## Keeping an active plan resumable

A session can end at any moment, so an active plan should be enough for another agent to continue,
without a handover. Keep its `## Progress` section current: mark steps `[x]` done, `[>]` in progress
(say what remains), `[ ]` pending or `[!]` blocked (say why), and always name the next action.

Update it at meaningful milestones: after a substantial step, after the user approves an important
decision, before launching expensive or long-running work, after important results, and on hitting
a blocker. Note or link accepted decisions and relevant validation results there. Overwrite outdated
lines: it shows where the work stands, not a log of sessions.

For small tasks, ticking the steps is enough, or nothing at all if the work finishes in one go.

## Archiving a plan

Archive when the user asks ("archive plan 3", "close the auth plan") or offer to when all steps of a plan are done.

1. Find the plan in `.dev/plans/` by number or name.
2. Update the header: set `Status:` to `Done` or `Abandoned`, and add `> **Archived:** <date>`. For abandoned plans, add a one-line reason.
3. Move it to `.dev/plans/archive/`, keeping the filename and number. Use `git mv` if the file is tracked.
4. Confirm the move to the user.

## Listing plans

When asked to list plans, show the active plans in `.dev/plans/` as `number — title — status`. Include archived plans only when asked.

## Legacy plans

If old-style plans exist (`.claude/plans/PLAN_*.md` or `.pi/plans/PLAN_*.md`), offer to migrate them: move them into `.dev/plans/`, number them in order of last modification, and rename to lowercase kebab-case. Don't migrate without the user's OK.

## Plan Template

```markdown
# Plan NNN: <Title>

> **Created:** <date>
> **Status:** Draft
> **Scope:** <one-line summary of what this plan covers>

## Goal

What are we trying to achieve? Keep this to 2-3 sentences. Focus on the outcome, not the implementation.

## Context

Brief background on why this work is needed. Reference specific files, issues, or conversations if relevant. This section helps someone picking up the plan later understand the motivation.

## Progress

<!-- Add when implementation starts; omit for trivial plans. -->

- [x] Step 1: <name> — <validation result, if relevant>
- [>] Step 2: <name> — remaining: <what is left>
- [ ] Step 3: <name>

**Next:** <the next concrete action>
**Blockers:** <omit if none>
**Decisions:** <accepted decisions or links to where they are recorded; omit if none>

## Steps

Break the work into concrete phases or steps. Each step should be:
- **Small enough to verify** — you can tell when it's done
- **Ordered by dependency** — later steps build on earlier ones
- **Independently testable** where possible

### Step 1: <Name>

**What:** Description of what to do.
**Files:** List key files that will be created or modified.
**Testable outcome:** How to verify this step is complete (e.g., "tests pass", "endpoint returns 200", "page renders without errors").

### Step 2: <Name>

**What:** ...
**Files:** ...
**Testable outcome:** ...

<!-- Add as many steps as needed -->

## Assumptions

List things you're taking as given. These help the user spot misunderstandings early.

- Assumption 1
- Assumption 2

## Open Questions

Things that need clarification before or during implementation. If there are none, omit this section.

- [ ] Question 1
- [ ] Question 2

## Risks / Trade-offs

Optional. Include if there are meaningful alternatives or things that could go wrong.

- **Risk/Trade-off:** Description. **Mitigation:** How to handle it.
```

## Guidelines

- **Right-size the plan.** A 2-step bug fix doesn't need a "Risks" section. A multi-week feature does. Match the plan's detail to the task's complexity.
- **Be specific about files.** Vague plans ("update the backend") aren't useful. Name the files, functions, and modules involved.
- **Testable outcomes matter.** The whole point of a plan is to know when each piece is done. If you can't describe how to verify a step, the step is too vague — break it down further.
- **Flag uncertainty honestly.** It's better to say "I'm not sure if X applies here — need to check" than to silently guess wrong.
- **Don't over-plan.** The plan should help the user move faster, not become a project in itself. If the task is straightforward, a short plan with 3-4 steps is perfectly fine.
- **Keep steps actionable.** Each step should describe work to do, not analysis to think about. "Investigate X" is acceptable only as a first step when genuine unknowns exist.
