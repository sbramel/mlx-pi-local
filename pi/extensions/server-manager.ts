import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const SERVICE_8080 = "local.mlx.server";
const SERVICE_8081 = "local.mlx.qwen4";
const HOME_DIR = process.env.HOME ?? "/Users/sbramel";
const UID = process.env.UID ?? "501";
const PLIST_8080 = `${HOME_DIR}/Library/LaunchAgents/${SERVICE_8080}.plist`;
const PLIST_8081 = `${HOME_DIR}/Library/LaunchAgents/${SERVICE_8081}.plist`;
const GUI_DOMAIN = `gui/${UID}`;

const HELP_TEXT = `
╔══════════════════════════════════════════════════════════════════════════════╗
║                        MLX Server Manager — /server                         ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  TWO SERVERS — MUTUALLY EXCLUSIVE (prevents swap death on 32GB)            ║
║  ─────────────────────────────────────────────────────────────────────────  ║
║  Port 8080  →  mlx_lm.server  →  Auto-router (4 models)                    ║
║    • Qwen3.6-35B (agentic)     • SuperGemma4-26B (fast)                    ║
║    • Qwen3.8-27B (deep)        • Flint-40B (security)                      ║
║  Port 8081  →  mlx_vlm.server  →  Qwen4-35B-A3B MoE                        ║
║    • 256K context, SSD expert offload, 16GB resident cache                 ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  COMMANDS                                                                   ║
║  ──────                                                                     ║
║  /server 8080      Switch to auto-router (stops 8081, unloads Qwen4)       ║
║  /server 8081      Switch to Qwen4 (stops 8080, unloads 8080 model)        ║
║  /server off       Stop BOTH servers, unload all models                    ║
║  /server status    Show which server is active (or "none")                 ║
║  /server help      Show this help                                           ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  WHAT HAPPENS ON SWITCH                                                     ║
║  ─────────────────────                                                      ║
║  1. POST /unload          → releases weights, KV cache, expert cache       ║
║  2. launchctl disable     → prevents KeepAlive restart                     ║
║  3. launchctl bootout     → stops the service                              ║
║  4. kill -9 on port       → ensures no zombie processes                    ║
║  5. Starts target server  → fresh label for 8081 (bypasses launchd cache)  ║
║  6. Waits for /v1/models  → confirms server ready                          ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  WHY THIS MATTERS                                                           ║
║  ───────────────                                                              ║
║  Before: both servers + models = ~35GB resident → heavy swap on 32GB       ║
║  After:  mutually exclusive — only ONE server + model in RAM at a time     ║
╚══════════════════════════════════════════════════════════════════════════════╝
`;

async function checkServer(pi: ExtensionAPI, port: number): Promise<boolean> {
  try {
    const result = await pi.exec("curl", [
      "-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "3",
      `http://127.0.0.1:${port}/v1/models`,
    ], { timeout: 8000 });
    return result.code === 0 && result.stdout.trim() === "200";
  } catch {
    return false;
  }
}

async function unloadModel(pi: ExtensionAPI, port: number): Promise<boolean> {
  try {
    await pi.exec("curl", ["-s", "-X", "POST", `http://127.0.0.1:${port}/unload`], { timeout: 30000 });
    await new Promise(r => setTimeout(r, 2000));
    return true;
  } catch {
    return false;
  }
}

async function stop8080(pi: ExtensionAPI): Promise<boolean> {
  await pi.exec("sh", ["-c", `launchctl disable ${GUI_DOMAIN}/local.mlx.server`], { timeout: 10000 });
  await pi.exec("sh", ["-c", `launchctl bootout ${GUI_DOMAIN}/local.mlx.server`], { timeout: 15000 });
  await pi.exec("sh", ["-c", "lsof -ti:8080 | xargs -r kill -9"], { timeout: 5000 });
  await new Promise(r => setTimeout(r, 3000));
  return true;
}

async function stop8081(pi: ExtensionAPI): Promise<boolean> {
  for (const v of ["local.mlx.qwen4", "local.mlx.qwen4.v2", "local.mlx.qwen4.v3", "local.mlx.qwen4.v4", "local.mlx.qwen4.v5", "local.mlx.qwen4.v6"]) {
    await pi.exec("sh", ["-c", `launchctl disable ${GUI_DOMAIN}/${v}`], { timeout: 10000 });
    await pi.exec("sh", ["-c", `launchctl bootout ${GUI_DOMAIN}/${v}`], { timeout: 15000 });
  }
  await pi.exec("sh", ["-c", "lsof -ti:8081 | xargs -r kill -9"], { timeout: 5000 });
  await new Promise(r => setTimeout(r, 3000));
  return true;
}

async function start8080(pi: ExtensionAPI): Promise<boolean> {
  await pi.exec("sh", ["-c", `launchctl enable ${GUI_DOMAIN}/local.mlx.server`], { timeout: 10000 });
  await pi.exec("sh", ["-c", `launchctl bootstrap ${GUI_DOMAIN} "${PLIST_8080}"`], { timeout: 30000 });
  await pi.exec("sh", ["-c", `launchctl kickstart -k ${GUI_DOMAIN}/local.mlx.server`], { timeout: 30000 });
  return true;
}

async function start8081(pi: ExtensionAPI): Promise<boolean> {
  await pi.exec("sh", ["-c", `launchctl enable ${GUI_DOMAIN}/local.mlx.qwen4`], { timeout: 10000 });
  await pi.exec("sh", ["-c", `launchctl bootstrap ${GUI_DOMAIN} "${PLIST_8081}"`], { timeout: 30000 });
  await pi.exec("sh", ["-c", `launchctl kickstart -k ${GUI_DOMAIN}/local.mlx.qwen4`], { timeout: 30000 });
  return true;
}

async function waitForServer(pi: ExtensionAPI, port: number, timeoutMs = 60000): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await checkServer(pi, port)) return true;
    await new Promise(r => setTimeout(r, 1000));
  }
  return false;
}

type ServerSide = "8080" | "8081" | "none";

async function getCurrentSide(pi: ExtensionAPI): Promise<ServerSide> {
  const [up8080, up8081] = await Promise.all([checkServer(pi, 8080), checkServer(pi, 8081)]);
  if (up8080 && up8081) return "8080";
  if (up8080) return "8080";
  if (up8081) return "8081";
  return "none";
}

async function switchTo(pi: ExtensionAPI, ctx: any, target: ServerSide): Promise<boolean> {
  const current = await getCurrentSide(pi);

  if (current === target) {
    ctx.ui.notify(`${target === "none" ? "No servers" : `Server ${target}`} already active`, "info");
    return true;
  }

  if (current !== "none") {
    ctx.ui.notify(`Unloading model from ${current}...`, "info");
    await unloadModel(pi, current === "8080" ? 8080 : 8081);
    ctx.ui.notify(`Stopping ${current} server...`, "info");
    await (current === "8080" ? stop8080(pi) : stop8081(pi));
  }

  if (target === "none") {
    ctx.ui.notify("All servers stopped", "info");
    return true;
  }

  ctx.ui.notify(`Starting ${target} server...`, "info");
  const started = target === "8080" ? await start8080(pi) : await start8081(pi);
  if (!started) {
    ctx.ui.notify(`Failed to bootstrap ${target}`, "error");
    return false;
  }

  ctx.ui.notify(`Waiting for ${target} to be ready...`, "info");
  const ready = await waitForServer(pi, target === "8080" ? 8080 : 8081);
  if (!ready) {
    ctx.ui.notify(`${target} server failed to start`, "error");
    return false;
  }

  ctx.ui.notify(`Server ${target} ready — model loads on first request`, "info");
  return true;
}

export default function (pi: ExtensionAPI) {
  pi.registerCommand("server", {
    description: "Switch between MLX servers: 8080 | 8081 | off | status | help",
    handler: async (args, ctx) => {
      const sub = (args || "").trim().toLowerCase();

      if (sub === "8080" || sub === "mlx") {
        await switchTo(pi, ctx, "8080");
        return;
      }

      if (sub === "8081" || sub === "qwen4" || sub === "vlm") {
        await switchTo(pi, ctx, "8081");
        return;
      }

      if (sub === "off" || sub === "stop") {
        await switchTo(pi, ctx, "none");
        return;
      }

      if (sub === "status") {
        const current = await getCurrentSide(pi);
        const msg = current === "none"
          ? "No servers running"
          : `Active: ${current} (port ${current})`;
        ctx.ui.notify(msg, "info");
        return;
      }

      if (sub === "help" || sub === "" || sub === "?") {
        ctx.ui.notify(HELP_TEXT, "info");
        return;
      }

      ctx.ui.notify("Usage: /server 8080 | 8081 | off | status | help", "info");
    },
  });
}