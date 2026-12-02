# mlx-pi-local

Portable setup for running four local MLX models through [pi](https://github.com/earendil-works/pi-coding-agent) on a single port (8080) with automatic per-task model routing, on Apple Silicon Macs.

## What's in this repo

| Path | What it is |
|---|---|
| `setup-mlx-pi.sh` | One-shot install script for a new Mac |
| `pi/models.json` | Provider/model definitions (4 MLX models + Ollama) |
| `pi/settings.json` | pi defaults: auto router, 15-minute idle timeout |
| `pi/extensions/model-router.ts` | Keyword + sticky router with `/models on/off/status` commands |
| `launchd/local.mlx.server.plist` | `mlx_lm.server` launchd service on `127.0.0.1:8080` |
| `ollama/ollama.env` | Ollama context length (32768) and 2-minute keep-alive |

## The four models

| Lane | Model | Size | Context |
|---|---|---|---|
| Agentic (coding) | Qwen3.6-35B-A3B Abliterated | ~20 GB | 131K |
| Fast (iterations) | SuperGemma4-26B Uncensored | ~14 GB | 131K |
| Deep (analysis) | Qwen3.8-27B Pi-Adapted | ~16 GB | 98K |
| Security | Flint-40B-A2.5B Abliterated | ~23 GB | 131K |

Plus Ollama's `inkling-2-mini:latest` (~20 GB, 32K context).

## Prerequisites on the target Mac

- Homebrew (`/opt/homebrew`)
- Python 3.11 (via Homebrew)
- Node.js / npm (via Homebrew)
- ~70 GB free disk space for model weights
- `sudo sysctl iogpu.wired_limit_mb=26624` (needed for 131K context on big models; resets on reboot)

## Setup on a new Mac

1. **Clone this repo**

   ```fish
   git clone <your-fork-url> ~/git/mlx-pi-local
   ```

2. **Copy the model weights** (~68 GB) from your source Mac:

   ```fish
   rsync -av <source-mac>:~/models/ ~/models/
   ```

   Or copy individually — you only need the lanes you plan to use.

3. **Copy Ollama model** (optional, for Inkling-2-Mini):

   ```fish
   rsync -av <source-mac>:~/.ollama/models/ ~/.ollama/models/
   ```

   Or re-download: `ollama pull inkling-2-mini:latest`

4. **Run the setup script**

   ```fish
   zsh ~/git/mlx-pi-local/setup-mlx-pi.sh
   ```

   This installs Homebrew packages, mlx-lm (from the Flint-support commit), pi, writes all config files, and starts `mlx_lm.server` on port 8080.

5. **Apply the wired memory limit** (needed after every reboot):

   ```fish
   sudo sysctl iogpu.wired_limit_mb=26624
   ```

6. **Use pi**

   ```fish
   pi --model auto
   ```

## Daily commands

| Command | Effect |
|---|---|
| `pi --model auto` | Start pi on the automatic router |
| `/agentic` | Pin to Qwen3.6-35B (low thinking) |
| `/fast` | Pin to SuperGemma4-26B |
| `/deep` | Pin to Qwen3.8-27B (high thinking) |
| `/security` | Pin to Flint-40B |
| `/models off` | Stop the server, unload all models from RAM |
| `/models on` | Restart the server, no model loaded |
| `/models status` | Check if the server is running |

## How routing works

The `auto` virtual model picks a physical model per request:

- **Tool follow-ups / retries**: stay on the current model (sticky)
- **`/thinking high`**: routes to Qwen3.8-27B (deep lane)
- **Security keywords** (exploit, CVE, reversing, malware, etc.): routes to Flint-40B
- **Everything else**: routes to Qwen3.6-35B (agentic lane, low thinking)

Lane switches reload 14–23 GB (~30–60 s each), so the router is conservative about switching.

## Important notes

- **`iogpu.wired_limit_mb` resets on reboot.** Re-run `sudo sysctl iogpu.wired_limit_mb=26624` after every restart, or big models will crash with Metal out-of-memory errors.
- **mlx-lm is installed from a specific git commit** (`4cfc6478`) because Flint support was merged but not yet in a release.
- **The model paths in `pi/models.json` and `pi/extensions/model-router.ts` are hardcoded to `/Users/sbramel/models/...`.** If your username differs on the target Mac, edit those paths before running setup.
- **Model weights are not in this repo.** They're too large (~68 GB). Copy them separately via rsync.
