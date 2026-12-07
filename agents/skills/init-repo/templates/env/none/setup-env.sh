#!/bin/bash
# No Python project: only install pre-commit hooks (pre-commit itself via uv tool).
# Called by post-create.sh. Add a project later with `uv init`.
set -e

cd /workspace

if [ -f ".pre-commit-config.yaml" ]; then
    echo ""
    echo "Installing pre-commit hooks..."
    { uv tool install pre-commit && pre-commit install; } \
        || echo "Warning: Failed to install pre-commit hooks (continuing anyway)"
fi
