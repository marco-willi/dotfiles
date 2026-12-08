# Consolidation

Move durable knowledge from native memory and session histories into shared project documents. The
[governance and privacy rules](../SKILL.md#governance) apply to every step.

## Workflow

1. Identify the repository (`git rev-parse --show-toplevel`) and where it keeps knowledge.
2. Locate native memory and session files: [native-memory.md](native-memory.md). This works across
   agents, e.g. Pi reading Claude Code's memory. Report sources that are missing or unreadable and
   carry on with the rest.
3. Inspect only this project. Read memory files first; open session histories only if the user asked
   or memory leaves a gap, newest first, searching for decisions and corrections instead of reading
   them whole.
4. Read the canonical documents **before** judging candidates.
5. Extract candidate durable knowledge.
6. Classify each by type, scope and status (fact, decision, proposal, ...).
7. Check provenance (who said it, was it accepted), whether it still holds, relevance and whether it
   is already recorded.
8. Choose an action and destination.
9. Apply what is permitted; collect the rest as questions.
10. Report.

## Actions

| Action | When |
| --- | --- |
| Promote | undocumented, verified or clearly approved |
| Merge | belongs in an existing authoritative section |
| Correct | the document is demonstrably outdated |
| Reference | already documented elsewhere: link, don't repeat |
| Skip | temporary, irrelevant, redundant or secret |
| Escalate | unclear, conflicting, unapproved, or needing a new rule |

A user asking to consolidate permits Promote, Merge, Correct and Reference for facts and for
decisions the record shows the user accepted. Everything else is Escalate. If a memory note does not
show that the user accepted something, it is a proposal.

## Report

List what was promoted (with destination and source), what was skipped and why in brief, and each
open conflict or question.

Running consolidation again with nothing new must change no files: no timestamps, "consolidated"
markers or rewording.

Never modify or delete native memory or session files unless the user explicitly asks.
