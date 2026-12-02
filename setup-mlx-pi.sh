#!/bin/zsh
#
# setup-mlx-pi.sh
#
# One-shot setup for the local MLX stack on an Apple Silicon Mac:
#   * Homebrew + Python 3.11
#   * mlx-lm built from the Flint-support commit (releases lack it yet)
#   * mlx_lm.server as a launchd service on 127.0.0.1:8080
#   * pi coding agent with the local-model router extension
#   * copied model configs (edit paths if your username differs)
#
# Run:  zsh setup-mlx-pi.sh
#
# You must already have copied $HOME/models/* from the source Mac to this one
# (~68 GB). This script does not copy model weights.

set -euo pipefail

# ---------------------------------------------------------------------------
# Determine repo root (directory containing this script)
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${(%):-%x}")" && pwd)"

# ---------------------------------------------------------------------------
# Configuration — edit only these if your layout differs
# ---------------------------------------------------------------------------
MODEL_DIR="${HOME}/models"
PI_AGENT_DIR="${HOME}/.pi/agent"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
MLX_LOG="${HOME}/Library/Logs/mlx-server.log"
MLX_PLIST="${LAUNCH_AGENTS_DIR}/local.mlx.server.plist"
OLLAMA_ENV_DIR="${HOME}/.homebrew/services"
OLLAMA_ENV_FILE="${OLLAMA_ENV_DIR}/ollama.env"
MLX_COMMIT="4cfc6478473b0668ede3eb0cc93f2a9181a15052"
PI_VERSION="1.6.0"
HOMEBREW_PREFIX="/opt/homebrew"

# ---------------------------------------------------------------------------
# 0. Prerequisites
# ---------------------------------------------------------------------------
echo "==> Checking Homebrew"
if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew not found — installing."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
eval "$(${HOMEBREW_PREFIX}/bin/brew shellenv)"

echo "==> Checking Python 3.11"
if ! brew list python@3.11 >/dev/null 2>&1; then
  brew install python@3.11
fi
PYTHON="${HOMEBREW_PREFIX}/opt/python@3.11/bin/python3.11"

echo "==> Checking Node / npm"
if ! command -v npm >/dev/null 2>&1; then
  brew install node
fi

# ---------------------------------------------------------------------------
# 1. mlx-lm from the Flint-support commit
# ---------------------------------------------------------------------------
echo "==> Installing mlx-lm from commit ${MLX_COMMIT}"
"${PYTHON}" -m pip install --upgrade pip >/dev/null 2>&1 || true
"${PYTHON}" -m pip install "mlx-lm @ git+https://github.com/ml-explore/mlx-lm@${MLX_COMMIT}"

# ---------------------------------------------------------------------------
# 2. pi coding agent
# ---------------------------------------------------------------------------
echo "==> Installing pi-coding-agent@${PI_VERSION}"
npm install -g "@earendil-works/pi-coding-agent@${PI_VERSION}"

# ---------------------------------------------------------------------------
# 3. Deploy pi agent configuration from repo
# ---------------------------------------------------------------------------
echo "==> Deploying pi agent configuration from ${SCRIPT_DIR}/pi"
mkdir -p "${PI_AGENT_DIR}/extensions"

cp "${SCRIPT_DIR}/pi/models.json" "${PI_AGENT_DIR}/models.json"
cp "${SCRIPT_DIR}/pi/settings.json" "${PI_AGENT_DIR}/settings.json"
cp "${SCRIPT_DIR}/pi/extensions/model-router.ts" "${PI_AGENT_DIR}/extensions/model-router.ts"

echo "    Deployed: models.json, settings.json, extensions/model-router.ts"
echo ""
echo "IMPORTANT: If your username is not 'sbramel', edit the model paths in:"
echo "  ${PI_AGENT_DIR}/models.json"
echo "  ${PI_AGENT_DIR}/extensions/model-router.ts"
echo "Replace /Users/sbramel/models/ with the correct path for this machine."

# ---------------------------------------------------------------------------
# 4. Deploy launchd plist for mlx_lm.server on port 8080
# ---------------------------------------------------------------------------
echo "==> Deploying launchd service local.mlx.server"
mkdir -p "${LAUNCH_AGENTS_DIR}"
cp "${SCRIPT_DIR}/launchd/local.mlx.server.plist" "${MLX_PLIST}"

# ---------------------------------------------------------------------------
# 5. Deploy ollama environment
# ---------------------------------------------------------------------------
echo "==> Deploying ollama environment"
mkdir -p "${OLLAMA_ENV_DIR}"
cp "${SCRIPT_DIR}/ollama/ollama.env" "${OLLAMA_ENV_FILE}"

# ---------------------------------------------------------------------------
# 6. Load and start the server
# ---------------------------------------------------------------------------
echo "==> Loading launchd service"
launchctl bootout gui/$(id -u) "${MLX_PLIST}" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "${MLX_PLIST}"
launchctl kickstart -k gui/$(id -u)/local.mlx.server

# ---------------------------------------------------------------------------
# 7. Verify
# ---------------------------------------------------------------------------
echo "==> Waiting for server on port 8080"
for i in $(seq 1 60); do
  if curl -sf http://127.0.0.1:8080/v1/models >/dev/null 2>&1; then
    echo "Server is up."
    curl -s http://127.0.0.1:8080/v1/models | python3 -m json.tool 2>/dev/null || curl -s http://127.0.0.1:8080/v1/models
    break
  fi
  if [ "$i" -eq 60 ]; then
    echo "Server did not respond in time. Check ${MLX_LOG}"
    exit 1
  fi
  sleep 2
done

echo ""
echo "==> Setup complete."
echo "Next steps:"
echo "  1. Copy your model directories into ${MODEL_DIR} if you have not already:"
echo "     rsync -av <source-mac>:\${HOME}/models/ ${MODEL_DIR}/"
echo "  2. Copy Ollama model store (optional, for Inkling-2-Mini):"
echo "     rsync -av <source-mac>:\${HOME}/.ollama/models/ \${HOME}/.ollama/models/"
echo "  3. On every boot, apply the wired-memory limit:"
echo "     sudo sysctl iogpu.wired_limit_mb=26624"
echo "  4. Use pi:"
echo "     pi --model auto"
