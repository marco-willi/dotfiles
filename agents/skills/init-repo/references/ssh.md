# SSH keys in the container

The container user differs per container: `python` runs as `vscode` (`/home/vscode`), `agents`
as `node` (`/home/node`). Never hard-code `/home/<user>/.ssh`. Paths in `.env` (e.g. `LAMBDA_SSH_KEY_FILE`) are **container** paths
(`~/.ssh/id_ed25519`), never host paths like `C:\Users\...`.

## Default: SSH agent forwarding (no extra, no key in the container)

VS Code Dev Containers forwards the host's ssh-agent automatically (`SSH_AUTH_SOCK`). Git push and
`ssh` to a GPU box both work once the key is loaded on the host:

| Host | One-time setup |
| --- | --- |
| Windows | Admin PowerShell: `Get-Service ssh-agent \| Set-Service -StartupType Automatic; Start-Service ssh-agent`, then `ssh-add $env:USERPROFILE\.ssh\id_ed25519` (the Windows OpenSSH agent, not Git Bash's `ssh-agent`) |
| macOS | `ssh-add --apple-use-keychain ~/.ssh/id_ed25519` |
| Linux | `ssh-add ~/.ssh/id_ed25519` (agent started by the desktop session / keychain) |

Check inside the container with `ssh-add -l`. Caveats: the agent is forwarded only while VS Code is
attached (not for the `devcontainer` CLI or `docker exec` shells), and a key added after the
container started needs a window reload.

## Fallback: `ssh-mount` extra

A read-only bind mount of the host `~/.ssh` to `/mnt/host-ssh`, whose keys `post-start.sh` copies
into `$HOME/.ssh` with mode 600 (see `emit.md`). Fully rebuildable: no named volume and no one-time
`docker run` to populate it. `${localEnv:HOME}${localEnv:USERPROFILE}` resolves on all hosts as long
as only one of the two is set. If `HOME` is also set on Windows, use `${localEnv:USERPROFILE}/.ssh`.
