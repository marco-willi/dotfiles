# Failed checks, slow boxes, the host record

Read this when a check fails, a box is slow, or the user wants to block or unblock a host. The
mechanics (thresholds, variables) are in the script headers and `scripts/vast/README.md` ("Deadlines
on every step", "Host record", "Capped or throttled GPUs"); this file is about deciding what to do.

## What experience says

- A host that is slow at one step tends to be slow at the next. A deadline on every step, with the
  box destroyed on overrun, turns a lost hour into a few cents. Don't extend a limit to "give it a
  chance" unless the cause is on our side.
- Run the cheap checks first: power limit (seconds), link (30 s), Hugging Face (60 s), then sync,
  env, burn, and only then the job. `prepare.sh` does them in that order.
- The burn test (45 s) cannot see a box that throttles after minutes of sustained load. Seen: a
  box passed it, then ran at 600 W and 607 MHz ("SW power cap") under the real job, 3.2 s/step
  instead of ~0.9. Only the step time ~15 min in, plus `remote.sh gpu`, shows that.
- About a third of the failures in one project's journal were caused by us, not by the host:
  a compiled dependency over the setup limit, an OOM at step 1, a local rsync out of memory, and
  results not pulled because the agent waited for tmux to end.
- Without a record, the same cheap bad offer comes back the next day.

## Ours or the host's?

| Signal | Usually | Do |
| - | - | - |
| env step over its limit while building flash-attn / causal-conv1d / other CUDA extensions | ours | raise `VAST_ENV_SECS` or use prebuilt wheels; don't block |
| env step slow at `pip download` / `apt` with nothing compiled | host (slow mirror or link) | next offer; recorded as `env`, which never blocks |
| the same step fails on 2+ different hosts in a row | probably ours (SSH key, image, HF outage, our network) | stop retrying; check from local (`curl` HF, `ssh-add -l`) before spending more |
| OOM, traceback, bad arguments | ours | fix it, then ask; never `--failed` |
| SSH fails on every new box | ours (key added after create, wrong `VAST_SSH_KEY_FILE`) | fix it; unblock what it blocked |
| power limit low on the box, but the offer's `W` column was fine | host misreports | already blocks the host |
| slow steps at ~15 min, `remote.sh gpu` exit 3 | host | `collect.sh --now`, `terminate_instance.sh --failed throttle --detail "<s/step>"` |
| `remote.sh gpu` exit 4 (GPU mostly idle) | job is loading data or evaluating | run it again in a few minutes; if the GPU is always idle, the input pipeline is the bottleneck (ours) |

Throttle threshold: about 1.5–2 × the expected step time for that card (seen: abort if > 1.6 s/step
where ~0.9 was normal). Put the number in the approval message, and keep the expected step time
per card where the project keeps its configs.

## Host record

- `python3 scripts/vast/hosts.py show`: blocked machines and hosts with the reason, how many are
  known-good, the last records. The file is shared by all projects on this machine.
- Blocking rules (45 days): a machine after one hard failure (`start`, `power`, `burn`, `throttle`)
  or two network failures (`ssh`, `link`, `hf`, `sync`, `tools`); a host after one `power` failure
  or failures on two machines. `env` and `prefetch` never block.
- `hosts.py block --host <id> --reason "..."` when the user names a host to avoid;
  `hosts.py unblock --machine|--host <id>` after a failure that turned out to be ours (the row above
  with "unblock what it blocked"). Tell the user what you blocked or unblocked.
- `list_offers.sh --all-hosts` shows blocked offers marked `BLOCKED`, e.g. when everything cheap is
  blocked. Renting one anyway is the user's call.
- `known` = `ok` (this machine prepared fine before) or `host-ok` (another machine of the host did).
  Prefer those at a similar price; they are not guaranteed.
