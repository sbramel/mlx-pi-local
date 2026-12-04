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
# Run:  zsh setup-mlx-pi.sh [--qwen4-only]
#   --qwen4-only   Install only Qwen4 server + pi integration (skip 8080 setup)
#
# You must already have copied $HOME/models/* from the source Mac to this one
# (~68 GB). This script does not copy model weights.

set -euo pipefail

# Parse arguments
QWEN4_ONLY=false
for arg in "$@"; do
  case $arg in
    --qwen4-only) QWEN4_ONLY=true ;;
    -h|--help)
      echo "Usage: zsh setup-mlx-pi.sh [--qwen4-only]"
      echo "  --qwen4-only   Install only Qwen4 server + pi integration"
      exit 0
      ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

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
PI_VERSION="latest"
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

if [[ "$QWEN4_ONLY" == true ]]; then
  echo "==> QWEN4-ONLY MODE: Installing Qwen4 server + pi integration only"
  echo "    Skipping: mlx-lm, 8080 server, ollama, model-router for 8080 models"
fi

# ---------------------------------------------------------------------------
# 1. mlx-lm from the Flint-support commit (skip in qwen4-only mode)
# ---------------------------------------------------------------------------
if [[ "$QWEN4_ONLY" != true ]]; then
  echo "==> Installing mlx-lm from commit ${MLX_COMMIT}"
  "${PYTHON}" -m pip install --upgrade pip >/dev/null 2>&1 || true
  "${PYTHON}" -m pip install "mlx-lm @ git+https://github.com/ml-explore/mlx-lm@${MLX_COMMIT}"
fi

# ---------------------------------------------------------------------------
# 2. pi coding agent
# ---------------------------------------------------------------------------
echo "==> Installing pi-coding-agent (latest)"
npm install -g "@earendil-works/pi-coding-agent@latest"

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

if [[ "$QWEN4_ONLY" == true ]]; then
  # Qwen4-only: deploy only qwen4-manager and server-manager
  cp "${SCRIPT_DIR}/pi/extensions/qwen4-manager.ts" "${PI_AGENT_DIR}/extensions/qwen4-manager.ts"
  cp "${SCRIPT_DIR}/pi/extensions/server-manager.ts" "${PI_AGENT_DIR}/extensions/server-manager.ts"
  echo "    Deployed: models.json (merged), settings.json, extensions/ (qwen4-manager, server-manager)"
else
  # Full: deploy all extensions
  sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/pi/extensions/model-router.ts.template" > "${PI_AGENT_DIR}/extensions/model-router.ts"
  cp "${SCRIPT_DIR}/pi/extensions/qwen4-manager.ts" "${PI_AGENT_DIR}/extensions/qwen4-manager.ts"
  cp "${SCRIPT_DIR}/pi/extensions/server-manager.ts" "${PI_AGENT_DIR}/extensions/server-manager.ts"
  echo "    Deployed: models.json (merged), settings.json, extensions/ (model-router, qwen4-manager, server-manager)"
fi
echo "    Note: Existing models in models.json were preserved."

# ---------------------------------------------------------------------------
# 4. Deploy launchd plists with $HOME substitution
# ---------------------------------------------------------------------------
echo "==> Deploying launchd services with \$HOME substitution"
mkdir -p "${LAUNCH_AGENTS_DIR}"

if [[ "$QWEN4_ONLY" == true ]]; then
  # Qwen4-only: only deploy Qwen4 plist
  substitute_home "${SCRIPT_DIR}/launchd/local.mlx.qwen4.plist.template" "${MLX_QWEN4_PLIST}"
  echo "    Deployed: local.mlx.qwen4.plist (port 8081)"
else
  # Full: deploy both plists
  substitute_home "${SCRIPT_DIR}/launchd/local.mlx.server.plist.template" "${MLX_PLIST}"
  substitute_home "${SCRIPT_DIR}/launchd/local.mlx.qwen4.plist.template" "${MLX_QWEN4_PLIST}"
  echo "    Deployed: local.mlx.server.plist (port 8080), local.mlx.qwen4.plist (port 8081)"
fi

if [[ "$QWEN4_ONLY" != true ]]; then
  # Substitute $HOME in model-router.ts template (only needed for full install)
  sed "s|__HOME__|${HOME}|g" "${SCRIPT_DIR}/pi/extensions/model-router.ts.template" > "${PI_AGENT_DIR}/extensions/model-router.ts"
fi

# ---------------------------------------------------------------------------
# 5. Deploy ollama environment (skip in qwen4-only mode)
# ---------------------------------------------------------------------------
if [[ "$QWEN4_ONLY" != true ]]; then
  echo "==> Deploying ollama environment"
  mkdir -p "${OLLAMA_ENV_DIR}"
  cp "${SCRIPT_DIR}/ollama/ollama.env" "${OLLAMA_ENV_FILE}"
fi

# ---------------------------------------------------------------------------
# 6. Load and start the servers
# ---------------------------------------------------------------------------
if [[ "$QWEN4_ONLY" != true ]]; then
  echo "==> Loading launchd service: local.mlx.server (port 8080)"
  launchctl bootout gui/$(id -u) local.mlx.server 2>/dev/null || true
  launchctl bootstrap gui/$(id -u) "${MLX_PLIST}"
  launchctl kickstart -k gui/$(id -u)/local.mlx.server
fi

echo "==> Loading launchd service: local.mlx.qwen4 (port 8081)"
launchctl bootout gui/$(id -u) local.mlx.qwen4 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "${MLX_QWEN4_PLIST}"
launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4

# ---------------------------------------------------------------------------
# 7. Verify
# ---------------------------------------------------------------------------
echo "==> Waiting for servers..."
if [[ "$QWEN4_ONLY" == true ]]; then
  ports="8081"
else
  ports="8080 8081"
fi
for port in $ports; do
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
if [[ "$QWEN4_ONLY" != true ]]; then
  echo "  1. Copy your model directories into ${MODEL_DIR} if you have not already:"
  echo "     rsync -av <source-mac>:\${HOME}/models/ ${MODEL_DIR}/"
  echo "  2. Copy Ollama model store (optional, for Inkling-2-Mini):"
  echo "     rsync -av <source-mac>:\${HOME}/.ollama/models/ \${HOME}/.ollama/models/"
fi
echo "  3. On every boot, apply the wired-memory limit:"
echo "     sudo sysctl iogpu.wired_limit_mb=26624"
echo "  4. Use pi:"
echo "     pi --model auto                    # Auto-router on 8080 (full only)"
echo "     pi --provider qwen4-local          # Qwen4 on 8081"
echo "  5. Slash commands in pi TUI:"
echo "     /server 8080 | 8081 | off | status | help"
echo "     /qwen4 on | off | restart | status | help"
if [[ "$QWEN4_ONLY" != true ]]; then
  echo "     /models on | off | status"
  echo "     /agentic | /fast | /deep | /security | /auto"
fi