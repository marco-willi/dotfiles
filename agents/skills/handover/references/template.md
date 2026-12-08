# Handover template

Omit empty or irrelevant sections. Take `Updated` from the system clock and `Branch` and `HEAD` from
git: `takeover` uses them to detect a stale handover.

```markdown
# Session handover

Updated: YYYY-MM-DD HH:MM
Task: <one line>
Active plan: <path, or none>
Branch: <branch>
HEAD: <short hash>
Status: active | blocked | completed

## Objective

What the user wants to achieve.

## Current state

- Completed work.
- Partially completed work.
- Relevant files.
- Important uncommitted changes.

## Decisions and constraints

- Accepted decisions.
- Relevant user requirements and limits ("don't touch X", "ask before Y").
- Rejected alternatives and why, if not documented elsewhere.
- References to canonical documentation.

## Validation

- Commands and tests run, with results.
- Known failures.
- Validation still required.

## Running processes

- Job or process identifiers.
- Log and output locations.
- Remote environment, if any.
- Last known status, and when it was observed.

## Next steps

1. Immediate next action.
2. Subsequent actions.

## Open questions

Decisions that need the user.

## Knowledge persistence

- Newly documented durable knowledge (where).
- Candidates still to consolidate.
```
