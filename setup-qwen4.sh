#!/bin/zsh
#
# setup-qwen4.sh
#
# Prepare Qwen4-35B-A3B for the mlx-pi-local stack.
# Downloads the selected checkpoint, externalizes the PLE table,
# removes MTP tensors (for oQ variants), and repacks routed experts for SSD offload.
#
# Usage:
#   zsh setup-qwen4.sh [oq4e|oq5e|oq6e|oq8e|4bit|4bit-text|6bit|8bit|shiftedx|shiftedx-quality]
#
# Default: shiftedx

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${(%):-%x}")" && pwd)"
MODEL_DIR="${HOME}/models"
VENV_DIR="${HOME}/.venvs/mlx-qwen4"
SELECTED="${1:-shiftedx}"

case "${SELECTED}" in
  oq4e) REPO="mlx-community/Qwen4-35B-A3B-oQ4e-mtp" ;;
  oq5e) REPO="mlx-community/Qwen4-35B-A3B-oQ5e-mtp" ;;
  oq6e) REPO="mlx-community/Qwen4-35B-A3B-oQ6e-mtp" ;;
  oq8e) REPO="mlx-community/Qwen4-35B-A3B-oQ8e-mtp" ;;
  4bit) REPO="mlx-community/Qwen4-35B-A3B-4bit" ;;
  4bit-text) REPO="mlx-community/Qwen4-35B-A3B-4bit-text" ;;
  6bit) REPO="mlx-community/Qwen4-35B-A3B-6bit" ;;
  8bit) REPO="mlx-community/Qwen4-35B-A3B-8bit" ;;
  shiftedx) REPO="Shiftedx/Qwen4-35B-A3B-MLX-4bit" ;;
  shiftedx-quality) REPO="Shiftedx/Qwen4-35B-A3B-MLX-Quality" ;;
  *) echo "Unknown variant: ${SELECTED}"; exit 1 ;;
esac

SRC_DIR="${MODEL_DIR}/qwen4-35b-a3b-${SELECTED}-src"
DST_DIR="${MODEL_DIR}/qwen4-35b-a3b-${SELECTED}-ssd"
SYMLINK="${MODEL_DIR}/qwen4-35b-a3b-ssd"

echo "==> Preparing Qwen4 ${SELECTED} from ${REPO}"
echo "    Source: ${SRC_DIR}"
echo "    Destination: ${DST_DIR}"

# ---------------------------------------------------------------------------
# 0. Prerequisites
# ---------------------------------------------------------------------------
if ! command -v hf >/dev/null 2>&1; then
  echo "hf (huggingface_hub) not found. Installing..."
  pip install -U huggingface_hub
fi

if [[ ! -d "${VENV_DIR}" ]]; then
  echo "==> Creating virtual environment at ${VENV_DIR}"
  python3.11 -m venv "${VENV_DIR}"
fi
source "${VENV_DIR}/bin/activate"
pip install -U pip
pip install -U "mlx-vlm @ git+https://github.com/Neywa-Labs/mlx-vlm@main"

# ---------------------------------------------------------------------------
# 1. Download the selected checkpoint
# ---------------------------------------------------------------------------
echo "==> Downloading ${REPO} to ${SRC_DIR}"
mkdir -p "${SRC_DIR}"
hf download "${REPO}" --local-dir "${SRC_DIR}"

# ---------------------------------------------------------------------------
# 2. Run preparation script (externalize PLE for oQ, repack experts)
# ---------------------------------------------------------------------------
echo "==> Running preparation (this will take a while)..."

# Write Python preparation script to a temp file
PREP_SCRIPT=$(mktemp /tmp/qwen4_prep_XXXXXX.py)
cat > "${PREP_SCRIPT}" <<'PYEOF'
import sys
import shutil
from pathlib import Path

sys.path.insert(0, str(Path.home() / ".venvs/mlx-qwen4/lib/python3.11/site-packages"))

from mlx_vlm.models.qwen4_exp.ple_storage import prepare_external_ple_model
from mlx_vlm.moe_offload import repack
import json

src = Path(sys.argv[1])
dst = Path(sys.argv[2])
variant = sys.argv[3]

# 2a. Externalize PLE (only for variants with supported PLE quantization)
# Supported: oQ variants (group_size 32). Not supported: Shiftedx (group_size 64).
externalize_ple = variant.startswith("oq")
if externalize_ple:
    print("  -> Externalizing PLE...")
    ple_provenance = prepare_external_ple_model(
        src, dst, cache_rows=2048
    )
    print(f"     PLE manifest: {ple_provenance['external_ple_manifest']}")
    print(f"     Linked resident shards: {len(ple_provenance['linked_weight_files'])}")
else:
    print("  -> Skipping PLE externalization (unsupported quantization)")
    # Just copy the source to dst for repacking
    shutil.copytree(src, dst, dirs_exist_ok=True)

# 2b. Remove MTP entries from the externalized config (only for oQ variants)
config_path = dst / "config.json"
config = json.loads(config_path.read_text())
if variant.startswith("oq"):
    if "text_config" in config and "mtp" in config["text_config"]:
        print("  -> Removing MTP configuration...")
        del config["text_config"]["mtp"]
    if "mtp" in config:
        del config["mtp"]
    config_path.write_text(json.dumps(config, indent=2))

# 2c. Repack routed experts for SSD offload
print("  -> Repacking experts (streaming, resident_shard_gb=5.0)...")
repack(str(dst), str(dst) + "-repacked", resident_shard_gb=5.0)

# 2d. Move repacked output to final destination
repacked_dir = Path(str(dst) + "-repacked")
if repacked_dir.exists():
    shutil.rmtree(dst, ignore_errors=True)
    shutil.move(str(repacked_dir), str(dst))
    print(f"  -> Done. Output at {dst}")

print("  -> Verifying offload_index.json...")
idx = json.loads((dst / "offload_index.json").read_text())
print(f"     Layers: {len(idx['layers'])}, Experts per layer: {idx['num_experts']}")
PYEOF

python3 "${PREP_SCRIPT}" "${SRC_DIR}" "${DST_DIR}" "${SELECTED}"
rm -f "${PREP_SCRIPT}"

# ---------------------------------------------------------------------------
# 3. Update stable symlink
# ---------------------------------------------------------------------------
echo "==> Updating symlink ${SYMLINK} -> ${DST_DIR}"
ln -sfn "${DST_DIR}" "${SYMLINK}"

# ---------------------------------------------------------------------------
# 4. Quick smoke test
# ---------------------------------------------------------------------------
echo "==> Smoke test..."
source "${VENV_DIR}/bin/activate"

SMOKE_SCRIPT=$(mktemp /tmp/qwen4_smoke_XXXXXX.py)
cat > "${SMOKE_SCRIPT}" <<'PYEOF'
from mlx_vlm import load, generate
from mlx_vlm.prompt_utils import apply_chat_template
import sys

model_path = sys.argv[1]
print(f"Loading {model_path}...")
model, processor = load(model_path)
prompt = apply_chat_template(processor, model.config, "Say 'OK' if you can read this.", reasoning_effort="low")
out = generate(model, processor, prompt, max_tokens=32, temperature=0.0, verbose=False)
print(f"Response: {out.text.strip()}")
if "OK" in out.text.upper():
    print("SMOKE TEST PASSED")
else:
    print("SMOKE TEST FAILED")
    sys.exit(1)
PYEOF

python3 "${SMOKE_SCRIPT}" "${DST_DIR}"
rm -f "${SMOKE_SCRIPT}"

echo ""
echo "==> Qwen4 ${SELECTED} preparation complete."
echo "    Model directory: ${DST_DIR}"
echo "    Symlink: ${SYMLINK}"
echo ""
echo "To use with pi:"
echo "  pi --provider qwen4-local --model ${HOME}/models/qwen4-35b-a3b-ssd"
echo ""
echo "To start the server manually:"
echo "  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.mlx.qwen4.plist"
echo "  launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4"
echo ""
echo "To unload the model from the server:"
echo "  curl -X POST http://127.0.0.1:8081/unload"