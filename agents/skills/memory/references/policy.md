## Persistent knowledge and session continuity

Agent-specific memory and session histories are supplementary caches, not the authoritative source
of project knowledge.

Persist important decisions, verified technical findings, project conventions and validated
procedures in the appropriate shared project documentation, when they are established rather than
at session end. Use the `memory` skill to capture, consolidate or audit durable knowledge. Prefer
updating existing authoritative documents over creating new ones.

Keep active plans (`.dev/plans/`) current at meaningful milestones so that another agent can resume
work after an interruption. Use the `handover` skill when preparing to switch agents or sessions
(default document: `.dev/HANDOVER.md`) and the `takeover` skill when resuming unfinished work.

Distinguish verified facts and approved decisions from assumptions, hypotheses and proposals. Do
not introduce new behavioral rules or generalize user preferences without approval.

A subagent may not receive these instructions: pass the constraints that matter in its task.
