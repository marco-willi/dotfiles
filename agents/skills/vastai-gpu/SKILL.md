---
name: vastai-gpu
description: >-
  Rent and operate vast.ai marketplace GPUs from a repository, and install or upgrade the
  scripts/vast setup that does it: search offers, rent within an approved retry budget, prepare the
  box with a deadline on every step, run a job under a hard time cap that destroys the box, pull
  results, block failing hosts. No secrets go to the box by default. Invoke when the user wants
  "vast.ai" / "vastai" GPUs (RTX 4090/5090, A100, H100), to add or upgrade vast.ai scripts, or to
  operate an existing scripts/vast setup. Trigger on phrases like "set up vast", "rent a 4090 on
  vast", "train on vastai", "launch a vast box", "ssh into vast", "the box failed / is slow",
  "collect the results", "retry on another offer", "block this host".
metadata:
  domain: compute
  version: 2
---

# vastai-GPU Skill

> **Invoke when:** the user wants to use vast.ai GPUs (rent, run, collect, destroy) from a repo,
> or to install or upgrade the `scripts/vast/` setup.

- **Operate** an existing `scripts/vast/` (most invocations): this file.
- **Install or upgrade** the scripts: [references/setup.md](references/setup.md).
- **A check failed, a box is slow, block or unblock a host**: [references/hosts.md](references/hosts.md).
- Flags, variables and defaults: each script's header (`head -30 scripts/vast/<script>`). The
  human-facing why (security model, deadlines, host record, power caps): `scripts/vast/README.md`.

vast.ai is a marketplace of untrusted hosts. The host has root and can read the box, prices and
quality vary by machine, a *stopped* instance still bills, and some hosts cap or throttle the GPU
at full price. Most rentals that fail do so at setup, so how much a failure costs depends on how
early it is caught.

## Operate

1. **Before renting**, check what fails on our side:
   - Memory: on the first box of a card × model size, run a short throughput and peak-memory probe,
     and record the batch size that fits (a 4B model at batch 16 OOMs on 32 GB).
   - CUDA: RTX 50xx needs cu128 wheels and `VAST_MIN_CUDA=12.8`.
   - Inputs: multi-GB local files can make the local rsync fail; check local memory.
   - Expected step time on this card, if known (the throttle check in step 5 compares against it).
2. **Offers** (free): `list_offers.sh`. Blocked hosts are hidden and `known` marks good ones. Pick
   an offer plus 1–3 fallbacks on *different hosts*, same card, similar price.
3. **Ask for approval of a budget**, not of one offer: the offers in order, the number of tries, and
   a ceiling of tries × ~$0.10 setup + **$/h × capped hours + bandwidth**. Name the abort threshold
   for slow steps at ~15 min. Say when the hours are a guess (no throughput measured on that card yet).
4. **Rent and prepare**: `prepare.sh <offer> <fallback>... --max-tries N --max-usd X`. It rents the
   next offer after a failed box without asking and reports each failure with its cost. Exit 1
   means the budget is spent: stop and ask. Read the GPU, torch and `gpu_check.py` lines it prints.
   On the first good box of a card, suggest `VAST_MIN_TFLOPS` ≈ 0.7 × the measured TFLOPS.
   **First box on this account**: run the self-destroy smoke test first (README "First-box checks").
   Until it has passed, don't rely on `run_capped.sh` destroying the box; rely on `collect.sh`.
5. **Run**: `remote.sh job --max-hours <H> <command...>` (tmux on the box; arguments as they are). Then:
   - **At once**, start `collect.sh --max-hours <H>` in the background with the same `<H>`. Never later.
   - After the first training step: `remote.sh log` (OOM, bad arguments, step time).
   - At ~15 min: compare the step time with the expected one, and run `remote.sh gpu`. If it is
     clearly slower (above the approved threshold): `collect.sh --now`, then
     `terminate_instance.sh --failed throttle --detail "<s/step>"`, and rent the next fallback.
   - Long jobs: `collect.sh` pulls a snapshot every 30 min; `collect.sh --now` pulls one any time.
   - If the log shows final results, pull at once (`collect.sh --now`); don't wait for the marker.
6. **Finish**: `list_instances.sh` must be empty. Report the real cost (`collect.sh` prints it), the
   failed boxes and their cost, and anything still running.

## Failures

| Symptom | Caught by | Box | Next action | Counts against the budget |
| - | - | - | - | - |
| not `running`, `exited`, no SSH | `setup_instance.sh` | destroyed, recorded | `prepare.sh` rents the next offer | yes |
| power limit < 0.85 × default, load test fails | `setup_instance.sh` / burn step | destroyed, host blocked | next offer, another host | yes |
| link, HF or tools too slow | `prepare.sh` / `setup_instance.sh` | destroyed, recorded | next offer, another host | yes |
| env over its limit | `prepare.sh` env step | destroyed, recorded `env` (no block) | ours? (compiled deps: raise `VAST_ENV_SECS`, wheels), else next offer | yes |
| price above `VAST_MAX_HOURLY_USD` | `setup_instance.sh` | destroyed, not recorded | next offer | yes |
| OOM or a traceback at step 1 | `remote.sh log` | ends via `run_capped.sh` | fix batch/accumulation/arguments, then ask | no: our bug |
| slow steps at ~15 min, `remote.sh gpu` exit 3 | agent | `collect.sh --now`, `terminate_instance.sh --failed throttle` | next offer | yes |
| `collect.sh`: instance no longer exists | `collect.sh` | gone | the last snapshot is all there is; tell the user | — |
| a script prints "NOT destroyed" | any | **billing** | `terminate_instance.sh <id>` now, tell the user | — |

Details, and when a failure is ours rather than the host's: [references/hosts.md](references/hosts.md).

## Rules

- **Rent only within an approved budget** (offers, tries, $ ceiling). Past it, stop and ask.
- **Destroy only** at the planned end of an approved run, for a failed or throttled box within that
  run, or for a box that is billing by mistake. Name the instance: unpulled results are lost.
- Always destroy, never stop: a stopped instance keeps billing storage.
- Start `collect.sh` together with the job, and never treat "tmux gone" or "SSH fails" as done.
- No secrets on the box unless the user named them in `VAST_BOX_ENV_KEYS`. Never send
  `VAST_API_KEY`, cloud credentials or SSH keys; never print or commit `VAST_API_KEY`.
- Community Cloud results may be tampered with: say so when they feed a selection or a claim.
- Judge offers by `$/h`, the `W` column and the host record, not by `dlperf` or `total_flops`.
- Record failures caused by the host (`--failed`), never failures caused by us (OOM, bad arguments).
- Keep the scripts generic: project logic goes in `VAST_ON_EVENT` or a script `run_capped.sh` calls.
