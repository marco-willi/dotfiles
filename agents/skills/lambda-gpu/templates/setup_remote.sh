#!/bin/bash
# Prepare the Lambda Labs box for <project-name>. Runs ON the box.
#
# Usage (from your machine, after sync_up.sh or with the repo cloned):
#   ./scripts/lambda/ssh.sh 'bash ~/<project-name>/scripts/lambda/setup_remote.sh'
#
# Lambda Stack ships PyTorch + CUDA system-wide, so the venv inherits it
# (--system-site-packages) instead of reinstalling torch.

set -e

PROJECT_DIR="${PROJECT_DIR:-$HOME/<project-name>}"
VENV_DIR="$HOME/.venvs/<project_name>"

echo "[1/3] GPU"
if command -v nvidia-smi &>/dev/null; then
    nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader
else
    echo "WARNING: nvidia-smi not found"
fi

echo "[2/3] Python environment"
cd "$PROJECT_DIR"
if [[ ! -d "$VENV_DIR" ]]; then
    python3 -m venv --system-site-packages "$VENV_DIR"
fi
# shellcheck source=/dev/null
source "$VENV_DIR/bin/activate"
if ! grep -q "$VENV_DIR" ~/.bashrc; then
    echo "source $VENV_DIR/bin/activate" >> ~/.bashrc
fi
pip install -q --upgrade pip
pip install -q -e ".[dev]"   # <env-setup-command> adjust if not setuptools/pip

echo "[3/3] Verify"
python -c "import torch; print('torch', torch.__version__, '| cuda', torch.cuda.is_available())"

echo ""
echo "Ready. Run long jobs in tmux:  tmux new -s train"
echo "Or auto-terminate when done:   ./scripts/lambda/run_and_terminate.sh <command...>"
