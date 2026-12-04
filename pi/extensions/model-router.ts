import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/**
 * Lane router for the local MLX models on port 8080.
 *
 * One model lives in RAM at a time, and every switch reloads 14-20 GB
 * (~30-60 s). The router is therefore conservative:
 *   - Tool follow-ups, continuations, and retries stay on the current model.
 *   - A new user message only switches lane on a clear keyword match or
 *     when the user picked the "high" thinking level.
 *   - Explicit /agentic /fast /deep /security commands pin a model directly.
 */

const PROVIDER = "mlx-local";

const MODELS = {
  agentic: "{{HOME}}/models/qwen3.6-35b-abliterated",
  fast: "{{HOME}}/models/supergemma4-26b",
  deep: "{{HOME}}/models/qwen3.8-27b-pi-adapted",
  security: "{{HOME}}/models/flint-40b-abliterated",
} as const;

type Lane = keyof typeof MODELS;

// Stems carry \w* so word forms match: "exploitation", "vulnerability",
// "obfuscation", "escalation", "analyze", "investigation", and so on.
const SECURITY_RE =
  /\b(exploit\w*|explot\w*|payloads?|pentest\w*|pen[ -]?test\w*|vulnerab\w*|cves?|reverse[ -]?engineer\w*|reversing|malware|shellcodes?|priv\w* ?esc\w*|privesc|escalat\w* (priv\w*|root|access\w*|permission\w*)|red[ -]?team\w*|brute[ -]?forc\w*|fuzz\w*|obfuscat\w*|crack\w*|hashcat|metasploit|rootkits?|sploits?|ssti|xss|sql[ -]?inject\w*|ssrf|csrf|overflows?|bypass\w* (auth\w*|login|filter\w*|sandbox)|jailbreak\w*|ransomware|zero[ -]?days?|0day|backdoor|keylogger|phish\w*|recon\w*)\b/i;

const DEEP_RE =
  /\b(analy[zs]\w*|deep[ -]?dive|root[ -]?cause|why does|architect\w*|audits?|trade[ -]?offs?|investigat\w*|thorough\w*|comprehensiv\w*|debug this thoroughly|step by step analysis|compare\w* (the )?(approaches|options)|design reviews?)\b/i;

type RouteState = { lane: Lane };

function lastUserText(messages: unknown[]): string {
  for (let i = messages.length - 1; i >= 0; i--) {
    const m = messages[i] as { role?: string; content?: unknown } | undefined;
    if (m?.role !== "user") continue;
    const c = m.content;
    if (typeof c === "string") return c;
    if (Array.isArray(c)) {
      const parts = c
        .map((p) =>
          typeof p === "object" && p !== null && "text" in (p as object)
            ? String((p as { text: unknown }).text)
            : "",
        )
        .filter(Boolean);
      return parts.join(" ");
    }
    return "";
  }
  return "";
}

function laneForText(text: string): Lane | null {
  if (SECURITY_RE.test(text)) return "security";
  if (DEEP_RE.test(text)) return "deep";
  return null;
}

function thinkingLevelFor(lane: Lane, selected: string | undefined): string {
  if (selected === "high") return "high";
  if (selected === "off" || selected === undefined) return "off";
  switch (lane) {
    case "deep":
      return "high";
    case "agentic":
      return "low";
    default:
      return "off";
  }
}

export default function (pi: ExtensionAPI) {
  pi.registerVirtualModel<RouteState>({
    provider: PROVIDER,
    id: "auto",
    name: "Auto (local router)",
    thinkingLevels: ["off", "low", "medium", "high"],
    contextWindow: 98304,
    maxTokens: 32768,
    route(request, ctx) {
      // Continuations and retries: stay sticky to keep the prompt cache and
      // avoid pointless multi-GB reloads mid-task.
      if (request.reason === "continuation" && request.previous) {
        return {
          model: request.previous.model,
          thinkingLevel: request.previous.thinkingLevel ?? "off",
        };
      }
      if (request.reason === "retry") {
        if (request.failed) {
          return {
            model: request.failed.model,
            thinkingLevel: request.failed.thinkingLevel ?? "off",
          };
        }
        if (request.previous) {
          return {
            model: request.previous.model,
            thinkingLevel: request.previous.thinkingLevel ?? "off",
          };
        }
      }

      const state = request.state ?? { lane: "agentic" as Lane };
      const text = lastUserText(request.messages as unknown[]);

      // High thinking level is an explicit deep-analysis signal.
      let lane: Lane | null =
        request.thinkingLevel === "high" ? "deep" : laneForText(text);
      // Without a clear signal, keep the current lane (sticky between tasks).
      lane = lane ?? state.lane;

      const model = ctx.modelRegistry.find(PROVIDER, MODELS[lane]);
      if (!model) {
        throw new Error(`Router: model not found for lane "${lane}"`);
      }
      const thinkingLevel = thinkingLevelFor(
        lane,
        request.thinkingLevel as string | undefined,
      );
      return lane === state.lane
        ? { model, thinkingLevel }
        : { model, thinkingLevel, state: { lane } };
    },
  });

  // Explicit lane commands: pin a physical model until the user switches back.
  const laneCommands: Array<{ name: string; lane: Lane; label: string }> = [
    { name: "agentic", lane: "agentic", label: "Agentic coder (Qwen3.6-35B)" },
    { name: "fast", lane: "fast", label: "Fast iterations (SuperGemma4-26B)" },
    { name: "deep", lane: "deep", label: "Deep analysis (Qwen3.8-27B)" },
    { name: "security", lane: "security", label: "Security research (Flint-40B)" },
  ];

  for (const { name, lane, label } of laneCommands) {
    pi.registerCommand(name, {
      description: `Switch to ${label}`,
      handler: async (_args, ctx) => {
        const model = ctx.modelRegistry.find(PROVIDER, MODELS[lane]);
        if (!model) {
          ctx.ui.notify(`Model not found: ${MODELS[lane]}`, "error");
          return;
        }
        const ok = await pi.setModel(model);
        ctx.ui.notify(ok ? `Pinned: ${label}` : "Failed to switch model", ok ? "info" : "error");
      },
    });
  }

  pi.registerCommand("auto", {
    description: "Back to the automatic lane router",
    handler: async (_args, ctx) => {
      const model = ctx.modelRegistry.find(PROVIDER, "auto");
      if (!model) {
        ctx.ui.notify("Virtual model not found", "error");
        return;
      }
      const ok = await pi.setModel(model);
      ctx.ui.notify(ok ? "Back on Auto router" : "Failed to switch model", ok ? "info" : "error");
    },
  });

  // Server lifecycle: stop/start mlx_lm.server to free or restore model memory.
  const SERVICE_NAME = "local.mlx.server";
  const PLIST_PATH = `${process.env.HOME}/Library/LaunchAgents/${SERVICE_NAME}.plist`;

  const LAUNCHCTL_TARGET = `gui/$(id -u)/${SERVICE_NAME}`;

  async function sh(cmd: string) {
    return pi.exec("sh", ["-c", cmd], { timeout: 30000 });
  }

  // True if launchd has the job loaded (even if it is crash-looping).
  async function serverLoaded(): Promise<boolean> {
    const r = await sh(`launchctl print ${LAUNCHCTL_TARGET} >/dev/null 2>&1`);
    return r.code === 0;
  }

  // Unload the job so launchd forgets any stale definition. No-op if not loaded.
  async function serverStop() {
    if (!(await serverLoaded())) return;
    const r = await sh(`launchctl bootout ${LAUNCHCTL_TARGET}`);
    if (r.code !== 0) {
      throw new Error(r.stderr.trim() || `launchctl bootout exited ${r.code}`);
    }
  }

  // Always unload first so the current plist on disk is re-read, then load it.
  // RunAtLoad starts the server.
  async function serverStart() {
    await serverStop();
    const r = await sh(`launchctl bootstrap gui/$(id -u) "${PLIST_PATH}"`);
    if (r.code !== 0) {
      throw new Error(r.stderr.trim() || `launchctl bootstrap exited ${r.code}`);
    }
  }

  async function serverIsUp(): Promise<boolean> {
    try {
      const result = await pi.exec(
        "curl",
        ["-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "5", "http://127.0.0.1:8080/v1/models"],
        { timeout: 10000 },
      );
      return result.code === 0 && result.stdout.trim() === "200";
    } catch {
      return false;
    }
  }

  async function waitForServer(timeoutMs: number): Promise<boolean> {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (await serverIsUp()) return true;
      await new Promise((resolve) => setTimeout(resolve, 1000));
    }
    return false;
  }

  pi.registerCommand("models", {
    description: "Manage local MLX server: on / off / status",
    handler: async (args, ctx) => {
      const sub = (args || "").trim().toLowerCase();

      if (sub === "off") {
        const loaded = await serverLoaded();
        const up = await serverIsUp();
        if (!loaded && !up) {
          ctx.ui.notify("Server already stopped", "info");
          return;
        }
        try {
          await serverStop();
          ctx.ui.notify("mlx_lm.server stopped — models unloaded from RAM", "info");
        } catch (err: any) {
          ctx.ui.notify(`Failed to stop server: ${err?.message ?? String(err)}`, "error");
        }
        return;
      }

      if (sub === "on") {
        if (await serverIsUp()) {
          ctx.ui.notify("Server already running", "info");
          return;
        }
        try {
          await serverStart();
        } catch (err: any) {
          ctx.ui.notify(`Failed to start server: ${err?.message ?? String(err)}`, "error");
          return;
        }
        const ok = await waitForServer(30000);
        if (ok) {
          ctx.ui.notify("mlx_lm.server running on port 8080 — no model loaded yet", "info");
        } else {
          ctx.ui.notify("mlx_lm.server loaded but not responding. Check ~/Library/Logs/mlx-server.log", "error");
        }
        return;
      }

      if (sub === "status") {
        const up = await serverIsUp();
        if (up) {
          ctx.ui.notify("mlx_lm.server: running on port 8080", "info");
        } else if (await serverLoaded()) {
          ctx.ui.notify("mlx_lm.server: loaded by launchd but not responding (check ~/Library/Logs/mlx-server.log)", "error");
        } else {
          ctx.ui.notify("mlx_lm.server: stopped", "info");
        }
        return;
      }

      ctx.ui.notify("Usage: /models on | /models off | /models status", "info");
    },
  });
}
