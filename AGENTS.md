# AGENTS.md — mlx-pi-local

This file documents the project structure and conventions for AI agents working on this repository.

---

## Project Overview

**mlx-pi-local** is a portable setup for running four local MLX models through [pi](https://github.com/earendil-works/pi-coding-agent) on a single port (8080) with automatic per-task model routing, plus an optional fifth model (Qwen4-35B-A3B) on port 8081, on Apple Silicon Macs.

- **Target platform**: Apple Silicon macOS (M1 Max / M2 Max / M3 Max / M4 Max)
- **Primary tool**: `pi` coding agent (TypeScript/Node.js)
- **Inference server (8080)**: `mlx_lm.server` (Python/MLX) via launchd on `127.0.0.1:8080`
- **Inference server (8081, optional)**: `mlx_vlm.server` (Python/MLX) via launchd on `127.0.0.1:8081` for Qwen4
- **Model routing**: Custom TypeScript extension (`pi/extensions/model-router.ts`) — routes only the four 8080 models

---

## Directory Structure

```
mlx-pi-local/
├── AGENTS.md                    # This file
├── README.md                    # Human-readable setup guide
├── setup-mlx-pi.sh              # One-shot install script (zsh)
├── setup-qwen4.sh               # Qwen4-35B-A3B preparation (SSD offload, PLE externalization)
├── merge_models.py              # Additive model merge for pi/models.json
├── pi/
│   ├── models.json.template     # Provider + model definitions (template with __HOME__)
│   ├── settings.json            # pi defaults (auto router, idle timeout)
│   └── extensions/
│       ├── model-router.ts.template  # Keyword/sticky router + slash commands (8080 models only)
│       ├── qwen4-manager.ts       # Qwen4 server control: /qwen4 on|off|restart|status|help
│       └── server-manager.ts      # Unified server switch: /server 8080|8081|off|status|help
├── launchd/
│   ├── local.mlx.server.plist.template      # launchd service for mlx_lm.server on :8080
│   └── local.mlx.qwen4.plist.template       # launchd service for mlx_vlm.server on :8081 (Qwen4)
└── ollama/
    └── ollama.env               # Ollama env: 32K context, 2m keep-alive
```

> **Important**: Source files in repo use `__HOME__` placeholders. The setup script substitutes `$HOME` at deploy time. No hardcoded usernames in repo files.

---

## Key Configuration Files

### `pi/models.json.template`
Defines three providers (after `$HOME` substitution):
- **mlx-local**: OpenAI-compatible endpoint at `http://127.0.0.1:8080/v1`
  - 4 models under `$HOME/models/`
- **ollama**: OpenAI-compatible endpoint at `http://127.0.0.1:11434/v1`
  - 1 model: `inkling-2-mini:latest`
- **qwen4-local**: OpenAI-compatible endpoint at `http://127.0.0.1:8081/v1`
  - 1 model: Qwen4-35B-A3B (SSD offload, 256K context)

> **Models are merged additively** — existing user models in `~/.pi/agent/models.json` are preserved. Only missing models are added.

### `pi/settings.json`
- `defaultProvider: "mlx-local"`
- `defaultModel: "auto"` (the virtual router model)
- `defaultThinkingLevel: "medium"`
- `httpIdleTimeoutMs: 900000` (15 min)

### `pi/extensions/model-router.ts.template`
The core routing logic for 8080 models. Exports a default function receiving `ExtensionAPI`.

**Virtual model**: `auto` (id: "auto", provider: "mlx-local")

**Routing rules** (in priority order):
1. **Continuation/retry** → stay on current model (sticky, preserves KV cache)
2. **`thinkingLevel === "high"`** → `deep` lane (Qwen3.8-27B)
3. **Security keywords** (exploit, CVE, reversing, malware, etc.) → `security` lane (Flint-40B)
4. **Deep-analysis keywords** (analyze, root-cause, architect, audit, etc.) → `deep` lane
5. **Default / no signal** → stay on current lane (sticky between tasks)
6. **Fallback** → `agentic` lane (Qwen3.6-35B)

**Slash commands registered**:
| Command | Action |
|---------|--------|
| `/agentic` | Pin to Qwen3.6-35B (low thinking) |
| `/fast` | Pin to SuperGemma4-26B (no thinking) |
| `/deep` | Pin to Qwen3.8-27B (high thinking) |
| `/security` | Pin to Flint-40B |
| `/auto` | Return to automatic router |
| `/models on\|off\|status` | Control `mlx_lm.server` launchd service |

### `pi/extensions/qwen4-manager.ts`
Controls Qwen4 server on port 8081 independently.
| Command | Action |
|---------|--------|
| `/qwen4 on` | Start Qwen4 server (loads model on first request) |
| `/qwen4 off` | Stop Qwen4 server, unload model from RAM |
| `/qwen4 restart` | Full restart |
| `/qwen4 status` | Check if server is running |
| `/qwen4 help` | Show help |

### `pi/extensions/server-manager.ts`
Unified server switch with mutual exclusion (prevents swap death).
| Command | Action |
|---------|--------|
| `/server 8080` | Switch to auto-router (stops 8081, unloads Qwen4) |
| `/server 8081` | Switch to Qwen4 (stops 8080, unloads 8080 model) |
| `/server off` | Stop BOTH servers, unload all models |
| `/server status` | Show active server (or "none") |
| `/server help` | Show detailed help |

### `launchd/local.mlx.server.plist.template`
- Runs `/opt/homebrew/bin/mlx_lm.server --host 127.0.0.1 --port 8080 --max-tokens 32768 --prompt-cache-size 4`
- `WorkingDirectory: $HOME/models`
- Logs to `~/Library/Logs/mlx-server.log`
- `RunAtLoad`, `KeepAlive`, `ProcessType: Interactive`

### `launchd/local.mlx.qwen4.plist.template`
- Runs `mlx_vlm.server --host 127.0.0.1 --port 8081 --model-dir $HOME/models --trust-remote-code --max-num-seqs 1 --prefill-step-size 4096 --max-kv-size 32768 --expert-cache-gb 20 --log-level INFO`
- `WorkingDirectory: $HOME/models`
- Logs to `~/Library/Logs/mlx-qwen4-server.log`
- `RunAtLoad`, `KeepAlive`, `ProcessType: Interactive`
- `EnvironmentVariables.MLX_VLM_TOKEN_QUEUE_TIMEOUT=3600`
- No `--model` arg: model is loaded on first request via `pi --provider qwen4-local`

### `ollama/ollama.env`
```
OLLAMA_CONTEXT_LENGTH=32768
OLLAMA_KEEP_ALIVE=2m
```
Deployed to `~/.homebrew/services/ollama.env` by setup script.

---

## The Four Models (auto-routed on port 8080)

| Lane | Model ID (path) | Name | Size | Context | Reasoning |
|------|-----------------|------|------|---------|-----------|
| `agentic` | `$HOME/models/qwen3.6-35b-abliterated` | Qwen3.6-35B-A3B Abliterated | ~20 GB | 131K | ✅ (low) |
| `fast` | `$HOME/models/supergemma4-26b` | SuperGemma4-26B Uncensored | ~14 GB | 131K | ❌ |
| `deep` | `$HOME/models/qwen3.8-27b-pi-adapted` | Qwen3.8-27B Pi-Adapted | ~16 GB | 98K | ✅ (high) |
| `security` | `$HOME/models/flint-40b-abliterated` | Flint-40B-A2.5B Abliterated | ~23 GB | 131K | ❌ |

Plus Ollama: `inkling-2-mini:latest` (~20 GB, 32K context).

## Qwen4-35B-A3B (manual, port 8081)

Not in the auto-router. Select with `pi --provider qwen4-local`.

| Property | Value |
|---|---|
| Model ID | `$HOME/models/qwen4-35b-a3b-ssd` (symlink to active build) |
| Name | Qwen4 35B-A3B — 256K, SSD experts |
| Resident weight size | ~13 GB + 20 GB expert cache |
| Context window | 262,144 tokens (32K practical with 32GB RAM) |
| Expert offload | 20 GB resident cache, rest streamed from SSD |
| Reasoning | ✅ (off / low / high / xhigh) |
| Provider | `qwen4-local` (`http://127.0.0.1:8081/v1`) |

---

## Development Workflow

### Prerequisites (on target Mac)
- Homebrew (`/opt/homebrew`)
- Python 3.11 (via Homebrew)
- Node.js / npm (via Homebrew)
- ~70 GB free disk space for model weights
- `sudo sysctl iogpu.wired_limit_mb=26624` (persists via `/etc/sysctl.conf` or re-run on boot)

### Making Changes

#### 1. Modify the router (`pi/extensions/model-router.ts.template`)
- Edit keyword regexes (`SECURITY_RE`, `DEEP_RE`)
- Add/remove lanes in `MODELS` object
- Adjust `thinkingLevelFor()` mapping
- After editing: re-run `setup-mlx-pi.sh` or manually copy to `~/.pi/agent/extensions/`

#### 2. Add/remove models (`pi/models.json.template`)
- Add entries under `providers.mlx-local.models[]`
- Use `$HOME/models/...` paths (template uses `__HOME__`)
- Update `contextWindow`, `maxTokens`, `reasoning` as appropriate

#### 3. Change server settings (`launchd/*.plist.template`)
- Modify `ProgramArguments` (port, cache size, log level)
- Update `WorkingDirectory` if model dir moves
- Re-deploy: run `setup-mlx-pi.sh` or manually substitute `$HOME` and copy to `~/Library/LaunchAgents/`

#### 4. Update setup script (`setup-mlx-pi.sh`)
- Bump `MLX_COMMIT` if mlx-lm needs update
- Bump `PI_VERSION` for pi-coding-agent updates
- Adjust paths if directory structure changes

### Testing Changes
```bash
# Quick config validation
pi --model auto --print-config

# Test router logic manually (in pi REPL)
/agentic
/fast
/deep
/security
/auto
/models status
/server status
/qwen4 status

# Check server health (8080)
curl http://127.0.0.1:8080/v1/models

# Check Qwen4 server health (8081)
curl http://127.0.0.1:8081/v1/models
```

### Qwen4 Preparation (one-time, run before first use)
```bash
# From repo root
zsh ~/git/mlx-pi-local/setup-qwen4.sh shiftedx   # or oq5e, oq6e, oq8e

# Then start Qwen4 server
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.mlx.qwen4.plist
launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4

# Verify
curl http://127.0.0.1:8081/v1/models
```

---

## Common Tasks for Agents

### "Add a new model lane"
1. Place model weights in `$HOME/models/<new-model-dir>/`
2. Add entry to `pi/models.json.template` under `mlx-local.models[]`
3. Add lane to `MODELS` object in `model-router.ts.template`
4. Add routing logic (keyword regex or explicit command)
5. Add slash command in `laneCommands` array
6. Run `setup-mlx-pi.sh` or copy configs manually

### "Change the default lane"
Edit `RouteState` initial value in `model-router.ts.template`:
```ts
const state = context.state ?? { lane: "agentic" as Lane };  // change "agentic"
```

### "Adjust security/deep keywords"
Modify `SECURITY_RE` or `DEEP_RE` regexes in `model-router.ts.template`. Use `\w*` stems for word-family matching.

### "Fix hardcoded username paths"
The setup script handles this automatically via `__HOME__` substitution. If manual fix needed, search/replace `__HOME__` → `$HOME` in templates.

### "Update mlx-lm commit"
1. Find new commit on https://github.com/ml-explore/mlx-lm
2. Update `MLX_COMMIT` in `setup-mlx-pi.sh`
3. Re-run setup script

---

## Important Notes for Agents

1. **Model weights are NOT in this repo** (~68 GB). They must be copied separately via rsync from a source Mac.

2. **`iogpu.wired_limit_mb` resets on reboot**. The setup script reminds users to re-run `sudo sysctl iogpu.wired_limit_mb=26624`. Consider adding a launchd daemon for persistence.

3. **mlx-lm is pinned to a specific commit** (`4cfc6478`) because Flint support was merged but not yet released. Do not upgrade to `latest` without verifying Flint works.

4. **Lane switches are expensive** (14–23 GB reload, ~30–60 s). The router is deliberately conservative:
   - Sticky on continuation/retry
   - Sticky between tasks unless explicit keyword match
   - Only switches on clear signals

5. **The `auto` virtual model has `contextWindow: 98304`** (min of all lanes). Individual models have larger windows (131K for most).

6. **Ollama runs separately** on port 11434. Its model (`inkling-2-mini`) is not part of the MLX router.

7. **All configs deploy to `~/.pi/agent/`** (models.json, settings.json, extensions/). The setup script copies from this repo.

8. **Qwen4 server must be stopped before using 8080 models** (and vice versa) due to RAM constraints on 32GB systems. Use `/server 8080` or `/server 8081` for automatic mutual exclusion.

9. **Decode speed on Qwen4 varies** (5–20 tok/s) based on expert cache locality. Prefill is fast (150+ tok/s). Best for prompts <10K tokens on 32GB.

---

## File Ownership & Permissions

- This repo: user-owned, git-tracked
- Deployed configs (`~/.pi/agent/`): user-owned, overwritten by setup script (models.json merged additively)
- Launchd plist (`~/Library/LaunchAgents/`): user-owned, loaded in user domain
- Model dir (`~/models/`): user-owned, must exist before server starts
- Logs (`~/Library/Logs/mlx-*.log`): user-owned, rotated by launchd

---

## Troubleshooting Quick Reference

| Symptom | Likely Cause | Fix |
|---------|--------------|-----|
| `Metal: out of memory` | `iogpu.wired_limit_mb` not set | `sudo sysctl iogpu.wired_limit_mb=26624` |
| Model not found error | Username mismatch in paths | Edit `models.json` & `model-router.ts` (or re-run setup) |
| Server won't start | Model dir missing / weights not copied | `ls ~/models/` — ensure subdirs exist |
| Router stays on wrong lane | Keyword regex not matching | Check `SECURITY_RE` / `DEEP_RE`; test with `/models status` |
| Port 8080 in use | Another mlx_lm.server running | `launchctl bootout gui/$(id -u) local.mlx.server` |
| Qwen4: `curl: (7) Failed to connect` | mlx_vlm.server not running | `launchctl kickstart -k gui/$(id -u)/local.mlx.qwen4` |
| Qwen4: model not loaded / 404 | Qwen4 server running but no model loaded | Use `pi --provider qwen4-local` to trigger load |
| Qwen4: OOM during generation | Expert cache too large / both servers loaded | `curl -X POST http://127.0.0.1:8081/unload` before using 8080 models |
| Qwen4: slow decode (< 10 tok/s) | Expert cache thrashing / SSD bottleneck | Increase `--expert-cache-gb`; ensure source/dest on same APFS volume |
| Swap death (system freeze) | Both servers + models loaded | Use `/server 8080` or `/server 8081` for mutual exclusion |

---

## Version References

- **pi-coding-agent**: `1.7.0` (see `PI_VERSION` in setup script)
- **mlx-lm**: commit `4cfc6478473b0668ede3eb0cc93f2a9181a15052`
- **mlx-vlm**: `Neywa-Labs/mlx-vlm@main` (for Qwen4 PLE externalization & expert offload)
- **Node**: whatever Homebrew provides (tested on 20+)
- **Python**: 3.11 (via Homebrew)

---

*Generated for AI agents working on mlx-pi-local. Keep this file updated as the project evolves.*