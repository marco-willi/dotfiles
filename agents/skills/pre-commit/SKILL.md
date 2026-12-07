---
name: pre-commit
description: >-
  Run pre-commit hooks on staged files only, fix the issues found, and commit once the user
  provides a message. Invoke when the user asks to run pre-commit, check linting, or lint staged
  files. Trigger on phrases like "run pre-commit", "lint staged files", "check hooks", or
  "pre-commit".
metadata:
  domain: engineering
---

# Pre-commit Skill

> **Invoke when:** User asks to run pre-commit or lint checks on staged files.

Invoking this skill is the user's authorization to **fix** issues. Do not ask "should I fix
these?" — fix them, then report. The only questions to ask are the ones listed under
"When to ask" and the commit message.

## Instructions

### Step 1 — Run pre-commit on staged files

Run directly (no subagent needed):

1. `git diff --cached --name-only` to get the staged files. If none, report "No staged files
   found." and stop.
2. `pre-commit run --files <staged files>` and read the full output.

Auto-fixing hooks (formatters, `end-of-file-fixer`, `trailing-whitespace`, `ruff --fix`, …) modify
files on the first run and report failure; that is expected.

### Step 2 — Fix, without waiting

If any hook failed, go straight to fixing. Do not stop after showing results.

1. Re-stage files modified by auto-fixing hooks: `git add <staged files>` (only files that were
   already staged; this is expected and needs no confirmation).
2. For remaining failures (linters/type checkers: `ruff`, `flake8`, `mypy`, …), read each failing
   file and fix the code according to the hook output. Prefer the minimal change that satisfies the
   hook. Re-stage each file you edit.
3. Re-run `pre-commit run --files <staged files>`. Repeat steps 1–3 up to **2 more times**.

If your harness supports subagents, use one only if the output is very large; pass it the **raw**
pre-commit output, never a summary, and use a model no weaker than the default.

Never change files that aren't staged, never use `--no-verify`, and never silence a hook
(`# noqa`, `# type: ignore`, config excludes) unless the user says so.

### When to ask

Stop and ask only for issues that are still failing after fixing, or where a fix is genuinely a
judgment call:

- a type error with several plausible resolutions (change the annotation vs. the code),
- a fix that would delete code or change behavior, or span files outside the staged set,
- a hook failing for non-code reasons (missing tool, config error, network).

Ask about those items specifically, with a recommended option. Everything else is fixed silently.

### Step 3 — Report

```
Pre-commit results (N staged files):

✔ hook-name — passed
✔ hook-name — fixed (auto): file.py
✔ hook-name — fixed (manual): file.py: <what was changed>
✘ hook-name — still failing
    file.py: <issue>   (<why it needs the user>)
```

If everything passes, continue to Step 4. If something is still failing, ask about it per "When
to ask" and do not commit.

### Step 4 — Ask for commit message

Ask the user:
> All hooks pass. Commit message?

This is the user's decision; always ask.

### Step 5 — Commit

```bash
git commit -m "<user's message>"
```

Do **not** add a co-author line.
