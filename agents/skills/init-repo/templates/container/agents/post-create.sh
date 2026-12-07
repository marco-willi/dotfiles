#!/bin/bash
# Post-create command: Runs once after container is created

set -e

echo "Running post-create setup..."

# Install dotfiles (agent skills etc.). Runs early so a later failure under `set -e` can't skip it,
# and doesn't rely on VS Code's dotfiles.repository setting (ignored by the devcontainer CLI and
# "Attach to Running Container"). Skipped if ~/dotfiles already exists (e.g. VS Code cloned it).
# Non-fatal: a clone failure (private repo, no network) must not abort container setup.
DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/marco-willi/dotfiles.git}"
if [ ! -d "$HOME/dotfiles" ]; then
    git clone --depth 1 "$DOTFILES_REPO" "$HOME/dotfiles" \
        || echo "Warning: could not clone $DOTFILES_REPO (continuing anyway)"
fi
if [ -x "$HOME/dotfiles/install.sh" ]; then
    "$HOME/dotfiles/install.sh" || echo "Warning: dotfiles install.sh failed (continuing anyway)"
fi

# Claude Code and pi are baked into the image (see Dockerfile), nothing to install here.

# Python environment (copied from the env layer: uv project, or pre-commit only)
bash /workspace/.devcontainer/setup-env.sh

echo ""
echo "Post-create setup complete!"
