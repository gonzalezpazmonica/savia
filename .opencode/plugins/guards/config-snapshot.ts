// config-snapshot.ts — SE-405 Slice 2
//
// OpenCode binding of `.claude/hooks/config-snapshot-hook.sh`. Runs BEFORE an
// edit/write on a watched configuration file and saves a copy through
// `scripts/config-snapshot.sh snapshot`. Never blocks: failures are swallowed.
//
// Reference: docs/specs/SE-405-harness-observability-increments.spec.md

import {
  extractToolName,
  extractFilePath,
  type ToolInput,
  type ToolOutput,
} from "../lib/hook-input.ts";
import { fileURLToPath } from "node:url";
import { bashExecutable } from "../lib/bash-runtime.ts";

export function isWatchedConfig(filePath: string, home: string): boolean {
  if (!filePath) return false;
  const p = filePath.replace(/\\/g, "/");
  return p.endsWith("/.claude/settings.json")
    || p.endsWith("/.claude/settings.local.json")
    || p.endsWith("/opencode.json")
    || p === `${home}/.savia/preferences.yaml`;
}

// Ruta de confianza: el script del propio repo instalado, no el del workspace activo
// (SAVIA_WORKSPACE_DIR o cwd los controla quien abre el proyecto).
export function snapshotScriptPath(): string {
  return fileURLToPath(new URL("../../../scripts/config-snapshot.sh", import.meta.url));
}

export async function configSnapshot(input: ToolInput, output: ToolOutput): Promise<void> {
  const tool = extractToolName(input);
  if (tool !== "edit" && tool !== "write") return;
  const filePath = extractFilePath(input, output);
  if (!isWatchedConfig(filePath, process.env.HOME ?? "")) return;
  try {
    const { existsSync } = await import("node:fs");
    if (!existsSync(filePath)) return;
    const { spawnSync } = await import("node:child_process");
    const r = spawnSync(bashExecutable(), [snapshotScriptPath(), "snapshot", filePath], {
      encoding: "utf8",
      timeout: 3000,
    });
    if (r.error || r.status !== 0) {
      console.error(`config-snapshot: snapshot no realizado (${r.error?.message ?? "status " + r.status})`);
    }
  } catch {
    // Non-blocking by design.
  }
}
