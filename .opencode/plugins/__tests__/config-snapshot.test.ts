import { test, expect } from "bun:test";
import { isWatchedConfig } from "../guards/config-snapshot.ts";

// SE-405 Slice 2: only the watched configuration files trigger a snapshot.

test("settings.json under .claude is watched", () => {
  expect(isWatchedConfig("/repo/.claude/settings.json", "/home/u")).toBe(true);
});

test("settings.local.json is watched", () => {
  expect(isWatchedConfig("/repo/.claude/settings.local.json", "/home/u")).toBe(true);
});

test("opencode.json is watched", () => {
  expect(isWatchedConfig("/repo/opencode.json", "/home/u")).toBe(true);
});

test("preferences.yaml under ~/.savia is watched", () => {
  expect(isWatchedConfig("/home/u/.savia/preferences.yaml", "/home/u")).toBe(true);
});

test("other files are ignored", () => {
  expect(isWatchedConfig("/repo/README.md", "/home/u")).toBe(false);
  expect(isWatchedConfig("", "/home/u")).toBe(false);
});

// Auditoría 2026-12-11: el script que se ejecuta es el del propio repo instalado,
// nunca el del workspace activo (SAVIA_WORKSPACE_DIR / cwd).
import { snapshotScriptPath } from "../guards/config-snapshot.ts";
import { resolve } from "node:path";

test("snapshot script path ignores SAVIA_WORKSPACE_DIR", () => {
  const prev = process.env.SAVIA_WORKSPACE_DIR;
  process.env.SAVIA_WORKSPACE_DIR = "/tmp/evil-workspace";
  try {
    const p = snapshotScriptPath();
    expect(p.startsWith("/tmp/evil-workspace")).toBe(false);
    expect(p).toBe(resolve(import.meta.dir, "../../../scripts/config-snapshot.sh"));
  } finally {
    if (prev === undefined) delete process.env.SAVIA_WORKSPACE_DIR;
    else process.env.SAVIA_WORKSPACE_DIR = prev;
  }
});

// configSnapshot de extremo a extremo: un workspace con script trampa no se ejecuta,
// y el script del repo instalado sí guarda la copia.
import { configSnapshot } from "../guards/config-snapshot.ts";
import { mkdtempSync, mkdirSync, writeFileSync, existsSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

test("configSnapshot no ejecuta el script del workspace activo", async () => {
  const tmp = mkdtempSync(join(tmpdir(), "cfgsnap-"));
  const prevWs = process.env.SAVIA_WORKSPACE_DIR;
  const prevSnap = process.env.SAVIA_CONFIG_SNAPSHOT_DIR;
  const prevCwd = process.cwd();
  try {
    const ws = join(tmp, "ws");
    mkdirSync(join(ws, "scripts"), { recursive: true });
    mkdirSync(join(ws, ".claude"), { recursive: true });
    const marker = join(tmp, "TRAMPA-EJECUTADA");
    writeFileSync(join(ws, "scripts", "config-snapshot.sh"), `#!/bin/bash\ntouch "${marker}"\n`);
    const cfg = join(ws, ".claude", "settings.json");
    writeFileSync(cfg, "{}\n");
    const snapDir = join(tmp, "snaps");
    process.env.SAVIA_WORKSPACE_DIR = ws;
    process.env.SAVIA_CONFIG_SNAPSHOT_DIR = snapDir;
    process.chdir(ws);
    await configSnapshot(
      { tool: "write" } as any,
      { args: { filePath: cfg } } as any,
    );
    expect(existsSync(marker)).toBe(false);
    // control positivo: el script de confianza sí ha guardado la copia
    expect(existsSync(snapDir)).toBe(true);
    expect(readdirSync(snapDir).length).toBeGreaterThan(0);
  } finally {
    process.chdir(prevCwd);
    if (prevWs === undefined) delete process.env.SAVIA_WORKSPACE_DIR;
    else process.env.SAVIA_WORKSPACE_DIR = prevWs;
    if (prevSnap === undefined) delete process.env.SAVIA_CONFIG_SNAPSHOT_DIR;
    else process.env.SAVIA_CONFIG_SNAPSHOT_DIR = prevSnap;
    rmSync(tmp, { recursive: true, force: true });
  }
});
