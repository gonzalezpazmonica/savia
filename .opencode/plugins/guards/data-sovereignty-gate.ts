// data-sovereignty-gate.ts — SPEC-OC-01
//
// Port of `.opencode/hooks/data-sovereignty-gate.sh` to OpenCode TS plugin.
// Capa 1 (Regex Gate) + Capa 8 (Base64 Decoder) of Savia Shield.
//
// Blocks Edit/Write operations that would leak credentials, connection
// strings, API keys, or internal IPs into public (N1) files.
//
// Architecture: inline regex + base64 only.
// Daemon path REMOVED 2026-05-06 — OpenCode-native migration.
// Shield daemons (8443/8444) no longer run; this guard relies solely
// on inline regex + base64 decode + cross-write detection.
//
// Block mechanism: throw Error → OpenCode surfaces as tool failure.
//
// Reference: SPEC-OC-01
// Reference: docs/savia-shield.md (Capas 1, 8)
// Reference: docs/rules/domain/data-sovereignty.md

import {
  extractToolName,
  extractFilePath,
  extractContent,
  type ToolInput,
  type ToolOutput,
} from "../lib/hook-input.ts";
import {
  detectSovereigntyLeak,
  detectCrossWrite,
  isPrivateDestination,
  isHookSelfRef,
  isShieldScript,
  isN1Destination,
} from "../lib/sovereignty-patterns.ts";
import { posix, dirname, isAbsolute, resolve, join } from "node:path";
import { existsSync, statSync } from "node:fs";
import { spawn, spawnSync } from "node:child_process";
import { bashExecutable } from "../lib/bash-runtime.ts";
import { trustedBin, trustedBinDirs } from "../lib/trusted-bin.ts";

// ── Daemon path REMOVED 2026-05-06 (OpenCode-native migration) ──────────
// Shield daemons no longer run. Guard relies on inline regex + base64
// + cross-write below.

// ── Fallback audit log ────────────────────────────────────────────────────

function auditLog(entry: Record<string, unknown>): void {
  try {
    const ts = new Date().toISOString();
    // console.warn for operator visibility — actual file write would need
    // Bun.write which is async and not appropriate in a sync guard.
    // The audit hook (data-sovereignty-audit.ts) handles persistent logging.
    const line = JSON.stringify({ ts, ...entry });
    // Stderr so it appears in OpenCode logs
    process.stderr.write(`[savia-shield:audit] ${line}\n`);
  } catch {
    // audit failure must not block the guard
  }
}

// ── Path normalization ────────────────────────────────────────────────────

function normalizePath(path: string): string {
  // Barras de Windows a «/» y «..» resueltos de verdad: «/r/projects/../docs/x» es «/r/docs/x»
  // (antes quedaba «/r/projects/docs/x», que contaba como privado y se saltaba el escaneo).
  return posix.normalize(path.replace(/\\/g, "/"));
}

// ── Helper: read existing file content for cross-write detection ──────────

async function readExistingFile(filePath: string): Promise<string> {
  try {
    const { readFile } = await import("node:fs/promises");
    // Fichero entero: con slice(0, 10000) la mitad escrita antes de ese punto no se cruzaba.
    return await readFile(filePath, "utf-8");
  } catch {
    return "";
  }
}

// ── Exención de destinos privados limitada a lo que git ignora (barrido-rutas 1) ──
//
// El nombre del directorio no basta: en el repo público hay más de 1600 ficheros versionados bajo
// projects/. Dentro de un repo git el destino solo es privado si git lo ignora (un fichero versionado
// nunca lo está); fuera de todo repo se conserva la exención por patrón. Sin git no se puede saber:
// se escanea. Mismo criterio que el gate bash.

// git solo de directorios de confianza (paridad con .claude/hooks/lib/safe-env.sh): un `git` plantado
// delante en el PATH que sale 128 se leía como «fuera de todo repo» y reabría la exención.
// Además, solo cuenta lo que ignora el propio repo: la configuración global/de sistema (excludesFile en
// ~/.gitconfig o ~/.config/git/ignore) y la inyectada por entorno (GIT_CONFIG_COUNT/PARAMETERS) la puede
// escribir el agente, y un `*` ahí hacía «ignorado» cualquier destino (revisión #1698 r1, P2-3).
const SAFE_GIT_ENV = (() => {
  const env: NodeJS.ProcessEnv = {};
  for (const [k, v] of Object.entries(process.env)) if (!k.startsWith("GIT_")) env[k] = v;
  return { ...env, PATH: trustedBinDirs().join(":"), LC_ALL: "C", GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };
})();
// excludesFile explícito vacío: sin él, git usa por defecto $XDG_CONFIG_HOME/git/ignore aunque no haya
// configuración global.
const NO_GLOBAL_EXCLUDES = ["-c", "core.excludesFile=/dev/null"];
const TRUSTED_GIT = trustedBin("git");

// Solo «not a git repository» significa fuera de todo repo; cualquier otro error (dubious ownership,
// índice roto…) no permite saberlo y se escanea.
const NOT_A_REPO_RX = /not a git repository/i;

export function isGitIgnoredDestination(path: string): boolean {
  if (!TRUSTED_GIT) return false; // sin git de confianza: escanear
  const abs = isAbsolute(path) ? path : resolve(process.cwd(), path);
  let dir = dirname(abs);
  while (dir !== dirname(dir)) {
    try {
      if (statSync(dir).isDirectory()) break;
    } catch {
      // no existe: subir
    }
    dir = dirname(dir);
  }
  const top = spawnSync(TRUSTED_GIT, [...NO_GLOBAL_EXCLUDES, "-C", dir, "rev-parse", "--show-toplevel"], { env: SAFE_GIT_ENV, encoding: "utf-8" });
  if (top.error) return false; // sin git: escanear
  if (top.status !== 0) return NOT_A_REPO_RX.test(top.stderr || ""); // fuera de todo repo; otro error: escanear
  const ign = spawnSync(TRUSTED_GIT, [...NO_GLOBAL_EXCLUDES, "-C", dir, "check-ignore", "-q", "--", abs], { env: SAFE_GIT_ENV });
  return !ign.error && ign.status === 0;
}

// Fixtures de tests (SPEC-032): directorio deliberadamente exento, contiene credenciales de mentira.
const TEST_FIXTURES_RX = /(^|\/)tests\/fixtures\//;
const PUBLIC_PROJECT_RX = /(^|\/)projects\//;

// ── Ejecución de los scripts del clasificador con stdin ──

interface RunResult { code: number | null; stdout: string; error?: Error; timedOut: boolean }

function runWithInput(args: string[], input: string, timeoutMs: number): Promise<RunResult> {
  return new Promise((done) => {
    let stdout = "";
    let timedOut = false;
    let settled = false;
    const finish = (r: RunResult) => { if (!settled) { settled = true; done(r); } };
    let child;
    try {
      child = spawn(bashExecutable(), args, { stdio: ["pipe", "pipe", "ignore"] });
    } catch (e) {
      finish({ code: null, stdout: "", error: e as Error, timedOut: false });
      return;
    }
    const timer = setTimeout(() => { timedOut = true; child.kill("SIGKILL"); }, timeoutMs);
    child.stdout.on("data", (d: Buffer) => { stdout += d.toString("utf-8"); });
    child.on("error", (e: Error) => { clearTimeout(timer); finish({ code: null, stdout, error: e, timedOut }); });
    child.on("close", (code: number | null) => { clearTimeout(timer); finish({ code, stdout: stdout.trim(), timedOut }); });
    child.stdin.on("error", () => { /* el script puede cerrar stdin sin leerlo todo */ });
    child.stdin.end(input);
  });
}

function parseObject(text: string): Record<string, unknown> | null {
  try {
    const v = JSON.parse(text);
    return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

function blockMalformed(normPath: string, what: string): never {
  auditLog({ layer: "fallback", verdict: "BLOCKED", reason: `classifier_malformed_${what}`, file: normPath });
  throw new Error(
    `BLOCKED [Savia Shield]: el clasificador no dio un veredicto válido (${what}) para ${normPath}; no se puede evaluar.`,
  );
}

// ── Main guard ────────────────────────────────────────────────────────────

export async function dataSovereigntyGate(
  input: ToolInput, output: ToolOutput,
): Promise<void> {
  const tool = extractToolName(input);
  if (tool !== "edit" && tool !== "write") return;

  const rawPath = extractFilePath(input, output);
  if (!rawPath) return;

  const normPath = normalizePath(rawPath);

  // ── Skip private destinations ──
  // N4/N4b files are never scanned. Writing TO private locations is always allowed.
  // Includes: projects/, tenants/, output/, .savia/, hooks/, tests/hooks/
  if (TEST_FIXTURES_RX.test(normPath)) return;
  if (isPrivateDestination(normPath) && isGitIgnoredDestination(normPath)) return;
  if (isHookSelfRef(normPath)) return; // hooks + tests/hooks self-references
  // Proyecto de producto público: sus tests y docs usan IPs de LAN como datos de ejemplo; ahí una IP
  // interna avisa en vez de bloquear. Las credenciales bloquean igual (paridad con el gate bash).
  const inPublicProject = PUBLIC_PROJECT_RX.test(normPath);

  const content = extractContent(input, output);
  if (!content) return;

  // ── Shield script self-references ──
  // Legitimate sovereignty/shield scripts contain credential patterns for detection
  if (isShieldScript(normPath)) return;

  // ── Daemon path REMOVED — go straight to inline regex + base64 ──
  // Cross-write: combine existing file content + new content
  const existingContent = await readExistingFile(normPath);
  if (existingContent) {
    const crossWrite = detectCrossWrite(existingContent, content);
    if (crossWrite) {
      auditLog({
        layer: "fallback",
        verdict: "BLOCKED",
        reason: "split_write",
        file: normPath,
      });
      throw new Error(
        `BLOCKED [Savia Shield fallback]: split connection string detected in ${normPath}.`,
      );
    }
  }

  // Inline regex sovereignty detection (including base64 decode)
  const scan = detectSovereigntyLeak(content);
  const detections = inPublicProject
    ? scan.detections.filter((d) => d.kind !== "internal_ip")
    : scan.detections;
  if (inPublicProject && detections.length < scan.detections.length) {
    console.warn(`WARNING [Savia Shield]: IP interna en ${normPath} (proyecto público; revisa que sea un dato de ejemplo)`);
  }
  if (detections.length > 0) {
    const reasons = detections.map((d) => d.message).join("; ");
    auditLog({
      layer: "fallback",
      verdict: "BLOCKED",
      reason: reasons,
      file: normPath,
    });
    throw new Error(
      `BLOCKED [Savia Shield fallback]: ${reasons} in ${normPath}. ` +
        `Use private destinations (projects/, .savia/).`,
    );
  }

  // ── Classification (SE-314 S5) ──
  // Para contenido que pasó regex, clasificar con sovereignty-classify.sh
  // (determinista + umbral). Paridad con el gate bash (AC-S5.1).
  // N1 destinations: WARN en ambiguous/confianza media, BLOCK solo con
  // confianza alta o hard-block determinista.
  // El clasificador lee solo los primeros 20 000 caracteres (su tope de contexto); el resto ya lo han
  // recorrido las regex deterministas. Antes no recibía el contenido por stdin (execFile sin entrada)
  // y cualquier error se leía como «permitido» (L10): ahora una salida vacía, no JSON o sin acción
  // reconocible bloquea, igual que en el gate bash.
  const root = process.env.CLAUDE_PROJECT_DIR || process.cwd();
  const classifyScript = join(root, "scripts/sovereignty-classify.sh");
  const decideScript = join(root, "scripts/sovereignty-decide.sh");
  if (content.length > 50 && existsSync(classifyScript) && existsSync(decideScript)) {
    const cls = await runWithInput([classifyScript, "--context-path", normPath], content.slice(0, 20000), 25000);
    if (cls.error || cls.timedOut) blockMalformed(normPath, cls.timedOut ? "timeout" : "error");
    const classObj = parseObject(cls.stdout);
    if (!classObj) blockMalformed(normPath, "output");
    const label = String(classObj.label ?? "");
    const conf = Number(classObj.confidence ?? 0);
    const dest = isN1Destination(normPath) ? "n1" : "n4";
    // El decisor sale con 1 en BLOCK: lo que cuenta es su salida, no el código.
    const dec = await runWithInput([decideScript, "--dest", dest], cls.stdout, 10000);
    if (dec.error || dec.timedOut) blockMalformed(normPath, dec.timedOut ? "timeout" : "error");
    const decObj = parseObject(dec.stdout);
    const action = decObj ? String(decObj.action ?? "") : "";
    const reason = decObj ? String(decObj.reason ?? "") : "";
    if (action !== "ALLOW" && action !== "WARN" && action !== "BLOCK") blockMalformed(normPath, "decision");

    if (action === "BLOCK") {
      process.stderr.write(
        `BLOCKED [Savia Shield]: ${label} (conf ${conf}) in ${normPath} (${reason})\n`,
      );
      throw new Error(
        `BLOCKED [Savia Shield]: ${label} content detected in ${normPath}.`,
      );
    }
    if (action === "WARN") {
      console.warn(
        `WARNING [Savia Shield]: ${label} (conf ${conf}) in ${normPath} (${dest} dest, allowed)`,
      );
    }
  }
}
