import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const SERVICE_NAME = "local.mlx.qwen4";
const PLIST_PATH = `${process.env.HOME ?? "/Users/sbramel"}/Library/LaunchAgents/${SERVICE_NAME}.plist`;

const HELP_TEXT = `
╔══════════════════════════════════════════════════════════════════════════════╗
║                        Qwen4 Server Manager — /qwen4                        ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  Controls the mlx_vlm.server on port 8081 (Qwen4-35B-A3B MoE)              ║
║  Note: For mutual-exclusive switching with 8080, use /server instead       ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  COMMANDS                                                                   ║
║  ──────                                                                     ║
║  /qwen4 on         Start Qwen4 server (loads model on first request)       ║
║  /qwen4 off        Stop Qwen4 server, unload model from RAM                ║
║  /qwen4 restart    Full restart (stop → wait → start)                      ║
║  /qwen4 status     Check if server is running                              ║
║  /qwen4 help       Show this help                                           ║
╠══════════════════════════════════════════════════════════════════════════════╣
║  RELATED                                                                    ║
║  ──────                                                                     ║
║  /server 8081     → Switch to Qwen4 (auto-stops 8080)                     ║
║  /server 8080     → Switch to auto-router (auto-stops 8081)               ║
║  /models on|off   → Control 8080 server (mlx_lm.server)                   ║
╚══════════════════════════════════════════════════════════════════════════════╝
`;

function makeServerIsUp(pi: ExtensionAPI) {
  return async function serverIsUp(): Promise<boolean> {
    try {
      const result = await pi.exec(
        "curl",
        [
          "-s",
          "-o",
          "/dev/null",
          "-w",
          "%{http_code}",
          "--max-time",
          "3",
          "http://127.0.0.1:8081/v1/models",
        ],
        { timeout: 8000 },
      );
      return result.code === 0 && result.stdout.trim() === "200";
    } catch {
      return false;
    }
  };
}

function makeServerStart(pi: ExtensionAPI) {
  return async function serverStart(): Promise<boolean> {
    try {
      await pi.exec("sh", ["-c", `launchctl bootstrap gui/501 "${PLIST_PATH}"`], { timeout: 30000 });
      await pi.exec("sh", ["-c", `launchctl kickstart -k gui/501/${SERVICE_NAME}`], { timeout: 30000 });
      return true;
    } catch (err: any) {
      return false;
    }
  };
}

function makeServerStop(pi: ExtensionAPI) {
  return async function serverStop(): Promise<boolean> {
    try {
      await pi.exec("sh", ["-c", `launchctl bootout gui/501/${SERVICE_NAME}`], { timeout: 30000 });
      return true;
    } catch (err: any) {
      return false;
    }
  };
}

function makeServerRestart(pi: ExtensionAPI, serverStop: () => Promise<boolean>, serverStart: () => Promise<boolean>) {
  return async function serverRestart(): Promise<boolean> {
    await serverStop();
    await new Promise((r) => setTimeout(r, 2000));
    return serverStart();
  };
}

export default function (pi: ExtensionAPI) {
  const serverIsUp = makeServerIsUp(pi);
  const serverStart = makeServerStart(pi);
  const serverStop = makeServerStop(pi);
  const serverRestart = makeServerRestart(pi, serverStop, serverStart);

  pi.registerCommand("qwen4", {
    description: "Manage Qwen4 MLX-VLM server: on | off | restart | status | help",
    handler: async (args, ctx) => {
      const sub = (args || "").trim().toLowerCase();

      if (sub === "on") {
        const up = await serverIsUp();
        if (up) {
          ctx.ui.notify("Qwen4 server already running", "info");
          return;
        }
        ctx.ui.notify("Starting Qwen4 server...", "info");
        try {
          const ok = await serverStart();
          if (ok) {
            ctx.ui.notify("Qwen4 server started — model will load on first request", "info");
          } else {
            ctx.ui.notify("Failed to start Qwen4 server", "error");
          }
        } catch (err: any) {
          ctx.ui.notify(`Failed to start server: ${err?.message ?? String(err)}`, "error");
        }
        return;
      }

      if (sub === "off") {
        const up = await serverIsUp();
        if (!up) {
          ctx.ui.notify("Qwen4 server already stopped", "info");
          return;
        }
        try {
          await serverStop();
          ctx.ui.notify("Qwen4 server stopped — model unloaded from RAM", "info");
        } catch (err: any) {
          ctx.ui.notify(`Failed to stop server: ${err?.message ?? String(err)}`, "error");
        }
        return;
      }

      if (sub === "restart") {
        ctx.ui.notify("Restarting Qwen4 server...", "info");
        try {
          const ok = await serverRestart();
          if (ok) {
            ctx.ui.notify("Qwen4 server restarted", "info");
          } else {
            ctx.ui.notify("Failed to restart Qwen4 server", "error");
          }
        } catch (err: any) {
          ctx.ui.notify(`Failed to restart: ${err?.message ?? String(err)}`, "error");
        }
        return;
      }

      if (sub === "status") {
        const up = await serverIsUp();
        if (up) {
          ctx.ui.notify("Qwen4 server: running on port 8081", "info");
        } else {
          ctx.ui.notify("Qwen4 server: stopped", "info");
        }
        return;
      }

      if (sub === "help" || sub === "" || sub === "?") {
        ctx.ui.notify(HELP_TEXT, "info");
        return;
      }

      ctx.ui.notify("Usage: /qwen4 on | /qwen4 off | /qwen4 restart | /qwen4 status | /qwen4 help", "info");
    },
  });
}