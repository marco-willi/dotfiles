#!/bin/bash
# vastai-gpu skill template v2
# Prepare the vast.ai box for <project-name>. Runs ON the box (as root).
#
# Usage (from your machine, after sync_up.sh; prepare.sh runs both phases under deadlines):
#   ./scripts/vast/remote.sh setup [--no-gpu-check]   # phase all (or env)
#   ./scripts/vast/remote.sh burn                     # phase gpu
# On the box: bash scripts/vast/setup_remote.sh [all|env|gpu]
#
# INSTALL_MODE (set when the scripts were generated):
#   pip  a venv with --system-site-packages, so it inherits the torch + CUDA of a pytorch/pytorch
#        image instead of reinstalling, then the pip install command below.
#   uv   installs uv, then `uv sync` into the project's .venv; the project brings its own torch
#        (use its GPU group/extra), so a bare nvidia/cuda image is fine.
#
# Phase env builds the environment and writes ~/.vast_activate (its activate script, used by
# remote.sh burn/exec/gpu). Phase gpu runs the load test (gpu_check.py) unless it already passed in
# setup_instance.sh. Exit code 3 = throttled/capped GPU; remote.sh/prepare.sh then destroy the box.

set -e

PROJECT_DIR="${PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
INSTALL_MODE="${INSTALL_MODE:-<install-mode>}"   # pip | uv
VENV_DIR="$HOME/.venvs/<project_name>"
PHASE="${1:-all}"   # all | env | gpu
case "$PHASE" in all | env | gpu) ;; *) echo "ERROR: phase must be all, env or gpu" >&2; exit 2 ;; esac
cd "$PROJECT_DIR"

if [[ "$PHASE" != gpu ]]; then

echo "[1/4] GPU"
if command -v nvidia-smi &>/dev/null; then
    nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader
else
    echo "WARNING: nvidia-smi not found"
fi

echo "[2/4] Python environment ($INSTALL_MODE)"
case "$INSTALL_MODE" in
    pip)
        if [[ ! -d "$VENV_DIR" ]]; then
            python3 -m venv --system-site-packages "$VENV_DIR" 2>/dev/null || {
                apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3-venv >/dev/null
                python3 -m venv --system-site-packages "$VENV_DIR"
            }
        fi
        ACTIVATE="$VENV_DIR/bin/activate"
        # shellcheck source=/dev/null
        source "$ACTIVATE"
        pip install -q --upgrade pip
        pip install -q -e ".[dev]"   # <pip-install-command>
        ;;
    uv)
        export PATH="$HOME/.local/bin:$PATH"
        if ! command -v uv &>/dev/null; then
            curl -LsSf https://astral.sh/uv/install.sh | sh
        fi
        uv sync   # <uv-sync-command>
        ACTIVATE="$PROJECT_DIR/.venv/bin/activate"
        # shellcheck source=/dev/null
        source "$ACTIVATE"
        ;;
    *)
        echo "ERROR: INSTALL_MODE must be pip or uv, got '$INSTALL_MODE'" >&2
        exit 1
        ;;
esac
if ! grep -qF "$ACTIVATE" ~/.bashrc 2>/dev/null; then
    echo "source $ACTIVATE" >>~/.bashrc
fi
echo "$ACTIVATE" >~/.vast_activate   # non-interactive ssh does not read ~/.bashrc

echo "[3/4] Verify"
python -c "import torch; print('torch', torch.__version__, '| cuda', torch.cuda.is_available(), '| gpus', torch.cuda.device_count())"

fi   # phase env

if [[ "$PHASE" == env ]]; then
    echo "Environment ready (GPU load test skipped: remote.sh burn)."
    exit 0
fi

echo "[4/4] GPU load test"
if [[ "$PHASE" == gpu ]]; then
    # shellcheck source=/dev/null
    source "$(cat ~/.vast_activate 2>/dev/null || echo /nonexistent)" 2>/dev/null ||
        echo "WARNING: no ~/.vast_activate (env phase not run): using the system python3"
fi
if [[ -f ~/.vast_gpu_ok ]]; then
    echo "already passed in setup_instance.sh ($(cat ~/.vast_gpu_ok) TFLOPS)"
else
    rc=0
    python3 scripts/vast/gpu_check.py --secs "${VAST_GPU_CHECK_SECS:-45}" --min-tflops "${VAST_MIN_TFLOPS:-0}" || rc=$?
    # 3 = throttled/capped: remote.sh destroys the box. Other codes: the test itself failed.
    [[ $rc == 0 ]] || exit "$rc"
fi

echo ""
echo "Ready. Capped job, from your machine (start collect.sh right after, in the background):"
echo "  ./scripts/vast/remote.sh job --max-hours <H> <command...>"
echo "  ./scripts/vast/collect.sh --max-hours <H>"
