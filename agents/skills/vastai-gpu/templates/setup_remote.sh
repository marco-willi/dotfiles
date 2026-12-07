#!/bin/bash
# Prepare the vast.ai box for <project-name>. Runs ON the box (as root).
#
# Usage (from your machine, after sync_up.sh):
#   ./scripts/vast/remote.sh setup
#
# INSTALL_MODE (set when the scripts were generated):
#   pip  a venv with --system-site-packages, so it inherits the torch + CUDA of a pytorch/pytorch
#        image instead of reinstalling, then the pip install command below.
#   uv   installs uv, then `uv sync` into the project's .venv; the project brings its own torch
#        (use its GPU group/extra), so a bare nvidia/cuda image is fine.
#
# Ends with the GPU load test (gpu_check.py) unless it already passed in setup_instance.sh. Exit
# code 3 = throttled/capped GPU; remote.sh then destroys the box.

set -e

PROJECT_DIR="${PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
INSTALL_MODE="${INSTALL_MODE:-<install-mode>}"   # pip | uv
VENV_DIR="$HOME/.venvs/<project_name>"

echo "[1/4] GPU"
if command -v nvidia-smi &>/dev/null; then
    nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader
else
    echo "WARNING: nvidia-smi not found"
fi

echo "[2/4] Python environment ($INSTALL_MODE)"
cd "$PROJECT_DIR"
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

echo "[3/4] Verify"
python -c "import torch; print('torch', torch.__version__, '| cuda', torch.cuda.is_available(), '| gpus', torch.cuda.device_count())"

echo "[4/4] GPU load test"
if [[ -f ~/.vast_gpu_ok ]]; then
    echo "already passed in setup_instance.sh ($(cat ~/.vast_gpu_ok) TFLOPS)"
else
    rc=0
    python scripts/vast/gpu_check.py --secs "${VAST_GPU_CHECK_SECS:-45}" --min-tflops "${VAST_MIN_TFLOPS:-0}" || rc=$?
    # 3 = throttled/capped: remote.sh destroys the box. Other codes: the test itself failed.
    [[ $rc == 0 ]] || exit "$rc"
fi

echo ""
echo "Ready. Capped job (pulls via collect.sh, then destroys the box), from your machine:"
echo "  ./scripts/vast/remote.sh job --max-hours <H> <command...>"
echo "  ./scripts/vast/collect.sh --max-hours <H>"
