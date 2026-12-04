#!/bin/zsh
#
# setup-mlx-pi.sh
#
# One-shot setup for the local MLX stack on an Apple Silicon Mac:
#   * Homebrew + Python 3.11
#   * mlx-lm built from the Flint-support commit (releases lack it yet)
#   * mlx_lm.server as a launchd service on 127.0.0.1:8080
#   * mlx_vlm.server as a launchd service on 127.0.0.1:8081 (Qwen4)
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
MLX_QWEN4_PLIST="${LAUNCH_AGENTS_DIR}/local.mlx.qwen4.plist"
OLLAMA_ENV_DIR="${HOME}/.homebrew/services"
OLLAMA_ENV_FILE="${OLLAMA_ENV_DIR}/ollama.env"
MLX_COMMIT="4cfc6478473b0668ede3eb0cc93f2a9181a15052"
PI_VERSION="1.7.0"
HOMEBREW_PREFIX="/opt/homebrew"

# ---------------------------------------------------------------------------
# Helper: substitute $HOME in template files
# ---------------------------------------------------------------------------
substitute_home() {
    local template="$1"
    local output="$2"
    sed "s|__HOME__|${HOME}|g" "${template}" > "${output}"
}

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
# 3. Deploy pi agent configuration from repo (ADDITIVE merge)
# ---------------------------------------------------------------------------
echo "==> Deploying pi agent configuration from ${SCRIPT_DIR}/pi"
mkdir -p "${PI_AGENT_DIR}/extensions"

# Merge models.json additively (preserves existing user models)
echo "==> Merging models.json (additive)"
"${PYTHON}" "${SCRIPT_DIR}/merge_models.py" \
    "${PI_AGENT_DIR}/models.json" \
    "${SCRIPT_DIR}/pi/models.json.template" \
    "${HOME}"

# Deploy settings.json (overwrite - user can customize after)
cp "${SCRIPT_DIR}/pi/settings.json" "${PI_AGENT_DIR}/settings.json"

# Deploy extensions (overwrite - these are part of the stack)
sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/pi/extensions/model-router.ts.template" > "${PI_AGENT_DIR}/extensions/model-router.ts"
cp "${SCRIPT_DIR}/pi/extensions/qwen4-manager.ts" "${PI_AGENT_DIR}/extensions/qwen4-manager.ts"
cp "${SCRIPT_DIR}/pi/extensions/server-manager.ts" "${PI_AGENT_DIR}/extensions/server-manager.ts"

echo "    Deployed: models.json (merged), settings.json, extensions/"
echo "    Note: Existing models in models.json were preserved."

# ---------------------------------------------------------------------------
# 4. Deploy launchd plists with $HOME substitution
# ---------------------------------------------------------------------------
echo "==> Deploying launchd services with \$HOME substitution"
mkdir -p "${LAUNCH_AGENTS_DIR}"

substitute_home "${SCRIPT_DIR}/launchd/local.mlx.server.plist.template" "${MLX_PLIST}"
substitute_home "${SCRIPT_DIR}/launchd/local.mlx.qwen4.plist.template" "${MLX_QWEN4_PLIST}"

# Substitute $HOME in model-router.ts template
sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/pi/extensions/model-router.ts.template" > "${PI_AGENT_DIR}/extensions/model-router.ts"

# ---------------------------------------------------------------------------
# 5. Deploy ollama environment
# ---------------------------------------------------------------------------
echo "==> Deploying ollama environment"
mkdir -p "${OLLAMA_ENV_DIR}"
cp "${SCRIPT_DIR}/ollama/ollama.env" "${OLLAMA_ENV_FILE}"

# ---------------------------------------------------------------------------
# 6. Load and start the servers
# ---------------------------------------------------------------------------
echo "==> Loading launchd service: local.mlx.server (port 8080)"
launchctl bootout gui/$(id -u) local.mlx.server 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "${MLX_PLIST}"
launchctl kickstart -k gui/$(id -u)/local.mlx.server

echo "==> Loading launchd service: local.mlx.qwen4 (port 8081)"
launchctl bootout gui/$(id -u) local.mlx.qwen4 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "${MLX_QWEN4_PLIST}"
launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4

# ---------------------------------------------------------------------------
# 7. Verify
# ---------------------------------------------------------------------------
echo "==> Waiting for servers..."
for port in 8080 8081; do
  echo "  Checking port ${port}..."
  for i in $(seq 1 60); do
    if curl -sf "http://127.0.0.1:${port}/v1/models" >/dev/null 2>&1; then
      echo "  Server on ${port} is up."
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "  WARNING: Server on ${port} did not respond in time."
      break
    fi
    sleep 2
  done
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
echo "     pi --model auto                    # Auto-router on 8080"
echo "     pi --provider qwen4-local          # Qwen4 on 8081"
echo "  5. Slash commands in pi TUI:"
echo "     /server 8080 | 8081 | off | status | help"
echo "     /qwen4 on | off | restart | status | help"
echo "     /models on | off | status"
echo "     /agentic | /fast | /deep | /security | /auto"