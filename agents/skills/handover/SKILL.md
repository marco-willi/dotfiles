---
name: handover
description: >-
  Save the working state of an unfinished task so another agent or a fresh session can continue it.
  Use when the user says "prepare a handover", "checkpoint the current work", "I'm switching
  agents", "save the current state" or "prepare this task for another session", and before
  delegating partly finished work or running out of context or usage. Writes `.dev/HANDOVER.md`.
metadata:
  domain: engineering
---

# Handover Skill

> **Invoke when:** work that is not finished has to be continued by someone without this
> conversation.

The handover holds the working state that the plan, the documentation and git don't. It is replaced
each time, not appended to. If usage or context is nearly exhausted, write the file first and tidy
up afterwards.

## Where

- Use the project's own handover mechanism if it has one, else `.dev/HANDOVER.md` at the repository
  root.
- If the existing file is about a **different, unfinished** task, don't overwrite it. Propose a
  task-specific file such as `.dev/HANDOVER-<plan number or slug>.md` and ask.

## Workflow

1. Read the project instructions and the active plan in `.dev/plans/`.
2. Inspect git: branch, `git rev-parse --short HEAD`, `git status --short`, staged and unstaged
   diffs, stashes.
3. Establish the actual state of the task from these and from what was run, not from memory of what
   was intended.
4. Note accepted decisions and open uncertainties.
5. Durable knowledge that isn't recorded yet belongs in its canonical place, not only here: use the
   `memory` skill.
6. Note the validation performed, with results and known failures.
7. Note running processes, jobs, experiments and remote machines (including anything still billing).
8. Update the plan's progress (see the `plan` skill), then write the handover from
   [references/template.md](references/template.md).
9. Tell the user where it is, and that a new session resumes with "take over the previous session".
   Mention if the file is gitignored (`git check-ignore`) or uncommitted: it and the uncommitted
   changes then exist only in this working tree.

## Rules

- Never commit, stash, reset, checkout or discard anything.
- Don't stop, restart or start processes.
- Claim success only for what was observed. Write "not verified" where that is the truth.
- Keep observed state apart from intended next steps.
- No secrets, tokens or sensitive command arguments.
- Link to the plan and documents instead of repeating them.
