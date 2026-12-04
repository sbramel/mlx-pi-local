# mlx-pi-local

Portable setup for running four local MLX models through [pi](https://github.com/earendil-works/pi-coding-agent) on a single port (8080) with automatic per-task model routing, on Apple Silicon Macs.

## What's in this repo

| Path | What it is |
|---|---|
| `setup-mlx-pi.sh` | One-shot install script for a new Mac (uses `$HOME` substitution) |
| `setup-qwen4.sh` | Optional Qwen4-35B-A3B preparation (SSD expert offload, PLE externalization) |
| `merge_models.py` | Additive model merge for `pi/models.json` (preserves existing models) |
| `pi/models.json.template` | Provider/model definitions template (with `__HOME__` placeholders) |
| `pi/settings.json` | pi defaults: auto router, 15-minute idle timeout |
| `pi/extensions/model-router.ts.template` | Keyword + sticky router with `/models on/off/status` commands |
| `pi/extensions/qwen4-manager.ts` | Qwen4 server control: `/qwen4 on|off|restart|status|help` |
| `pi/extensions/server-manager.ts` | Unified server switch: `/server 8080|8081|off|status|help` |
| `launchd/local.mlx.server.plist.template` | `mlx_lm.server` launchd service on `127.0.0.1:8080` |
| `launchd/local.mlx.qwen4.plist.template` | `mlx_vlm.server` launchd service on `127.0.0.1:8081` (Qwen4) |
| `ollama/ollama.env` | Ollama context length (32768) and 2-minute keep-alive |

> **No hardcoded usernames** — all configs use `__HOME__` placeholders substituted at deploy time.

## The four models (auto-routed on port 8080)

| Lane | Model | Size | Context |
|---|---|---|---|
| Agentic (coding) | Qwen3.6-35B-A3B Abliterated | ~20 GB | 131K |
| Fast (iterations) | SuperGemma4-26B Uncensored | ~14 GB | 131K |
| Deep (analysis) | Qwen3.8-27B Pi-Adapted | ~16 GB | 98K |
| Security | Flint-40B-A2.5B Abliterated | ~23 GB | 131K |

Plus Ollama's `inkling-2-mini:latest` (~20 GB, 32K context).

---

## Qwen4-35B-A3B (manual, port 8081)

A fifth model available on demand, **not** in the auto-router. Runs on a separate `mlx_vlm.server` instance (port 8081) with SSD expert offloading and externalized PLE table, enabling 256K context on 32 GB RAM.

| Property | Value |
|---|---|
| Model | Qwen4-35B-A3B (Shiftedx 4-bit, oQ5e/oQ6e available) |
| Resident weight size | ~13 GB + 20 GB expert cache |
| Context window | 262,144 tokens (32K practical with 32GB RAM) |
| Expert offload | 20 GB resident cache, rest streamed from SSD |
| Reasoning | Yes (off / low / high / xhigh) |
| Provider ID | `qwen4-local` |

> **Note**: Qwen4 is not added to the auto-router because it requires a different server stack (`mlx-vlm` vs `mlx-lm`), its own launchd service, and explicit unload before returning to the 8080 models. Select it manually with `pi --provider qwen4-local` or use `/server 8081` for automatic switching.

### Preparing Qwen4 (one-time)

The preparation script downloads the selected checkpoint, externalizes the PLE table (oQ variants only), removes MTP tensors, and repacks routed experts for SSD streaming.

```fish
# From the repo root
zsh ~/git/mlx-pi-local/setup-qwen4.sh shiftedx   # or oq5e, oq6e, oq8e
```

This creates:
- `~/models/qwen4-35b-a3b-shiftedx-src/` — original downloaded checkpoint
- `~/models/qwen4-35b-a3b-shiftedx-ssd/` — repacked offload directory
- `~/models/qwen4-35b-a3b-ssd` — symlink to the active build

Requirements:
- ~70 GB free disk space during preparation (source + repacked output)
- Same APFS volume for source and destination (uses hardlinks)
- Python 3.11 virtual environment (created automatically at `~/.venvs/mlx-qwen4`)

### Starting the Qwen4 server

```fish
# Load launchd service
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.mlx.qwen4.plist
launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4

# Verify
curl http://127.0.0.1:8081/v1/models
```

### Using Qwen4 with pi

```fish
# One-off
pi --provider qwen4-local --model ~/models/qwen4-35b-a3b-ssd -p '...'

# Or use slash commands in interactive pi:
pi --model auto
> /server 8081       # Switch to Qwen4 (auto-stops 8080)
> /server 8080       # Switch back to auto-router (auto-stops 8081)
> /qwen4 on|off|restart|status
```

---

## Quick Start (New Machine)

```fish
# 1. Clone repo
git clone <this-repo> ~/git/mlx-pi-local

# 2. Copy model weights from source Mac (70 GB)
rsync -av <source-mac>:~/models/ ~/models/
rsync -av <source-mac>:~/.ollama/models/ ~/.ollama/models/   # optional, for Inkling

# 3. Run setup (substitutes $HOME, merges models additively)
cd ~/git/mlx-pi-local
zsh setup-mlx-pi.sh

# 4. Apply GPU memory limit (required on boot)
sudo sysctl iogpu.wired_limit_mb=26624

# 5. Use pi
pi --model auto
```

---

## Slash Commands (in interactive pi TUI)

### Server Control (mutual exclusion — prevents swap death)
| Command | Action |
|---|---|
| `/server 8080` | Switch to auto-router on 8080 (stops 8081, unloads Qwen4) |
| `/server 8081` | Switch to Qwen4 on 8081 (stops 8080, unloads 8080 model) |
| `/server off` | Stop both servers, unload all models |
| `/server status` | Show which server is active |
| `/server help` | Full help with architecture diagram |

### Qwen4 Direct Control
| Command | Action |
|---|---|
| `/qwen4 on` | Start Qwen4 server |
| `/qwen4 off` | Stop Qwen4 server, unload model |
| `/qwen4 restart` | Full restart |
| `/qwen4 status` | Check server status |
| `/qwen4 help` | Help |

### 8080 Server Control
| Command | Action |
|---|---|
| `/models on` | Start mlx_lm.server |
| `/models off` | Stop mlx_lm.server |
| `/models status` | Check server status |

### Lane Pinning (8080 auto-router)
| Command | Model | Thinking |
|---|---|---|
| `/agentic` | Qwen3.6-35B | Low |
| `/fast` | SuperGemma4-26B | Off |
| `/deep` | Qwen3.8-27B | High |
| `/security` | Flint-40B | Off |
| `/auto` | Return to auto-router | — |

---

## Performance Tuning (Qwen4 on 32GB M1 Max)

The optimized launchd config (`local.mlx.qwen4.plist.template`):

```xml
--expert-cache-gb 20          # Max that fits in 26GB GPU limit
--max-kv-size 32768           # 32K context (use 16384 for headroom)
--prefill-step-size 4096      # Larger chunks = faster long prefill
EnvironmentVariables:
  MLX_VLM_TOKEN_QUEUE_TIMEOUT: 3600  # 1hr timeout for long prefills
```

| Metric | Value |
|---|---|
| Prefill | 150–180 tok/s |
| Decode | 5–20 tok/s (varies by expert locality) |
| Peak Memory | 23–27 GB |
| Swap | Minimal (~1.5 GB) |

---

## Development

### Add a new model lane
1. Place weights in `~/models/<new-model-dir>/`
2. Add to `pi/models.json.template` (use `__HOME__/models/...`)
3. Add lane to `MODELS` in `model-router.ts.template`
4. Add routing logic / slash command
5. Run `setup-mlx-pi.sh` or manually deploy

### Update mlx-lm commit
1. Find commit on https://github.com/ml-explore/mlx-lm
2. Update `MLX_COMMIT` in `setup-mlx-pi.sh`
3. Re-run setup

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Metal: out of memory` | `sudo sysctl iogpu.wired_limit_mb=26624` |
| Model not found | Re-run `setup-mlx-pi.sh` (substitutes `$HOME`) |
| Server won't start | `ls ~/models/` — ensure subdirs exist |
| Swap death / system freeze | Use `/server 8080` or `/server 8081` (mutual exclusion) |
| Qwen4 slow decode | Increase `--expert-cache-gb`; keep prompts <10K tokens |
| Port 8080/8081 in use | `launchctl bootout gui/$(id -u) local.mlx.server` (or qwen4) |
| Qwen4 model not loaded | Use `pi --provider qwen4-local` to trigger load |

---

## License

MIT — use freely, adapt to your hardware.