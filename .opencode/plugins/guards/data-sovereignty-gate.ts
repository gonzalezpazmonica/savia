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
  extractOldString,
  extractReplaceAll,
  type ToolInput,
  type ToolOutput,
} from "../lib/hook-input.ts";
import {
  detectSovereigntyLeak,
  detectCrossWrite,
  isPrivateDestination,
  isHookSelfRefRel,
  isShieldScriptRel,
  isTestFixtureRel,
  isN1Destination,
} from "../lib/sovereignty-patterns.ts";
import { posix, dirname, isAbsolute, resolve, join } from "node:path";
import { existsSync, statSync, lstatSync, readlinkSync } from "node:fs";
import { spawn, spawnSync } from "node:child_process";
import { bashExecutable } from "../lib/bash-runtime.ts";
import { trustedBin, trustedBinDirs, trustedDirs } from "../lib/trusted-bin.ts";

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

// ── Exención de destinos privados limitada a lo que git ignora ──
//
// El nombre del directorio no basta: en el repo público hay más de 1600 ficheros versionados bajo
// projects/. Dentro de un repo git el destino solo es privado si git lo ignora (un fichero versionado
// nunca lo está); fuera de todo repo se conserva la exención por patrón. Mismo criterio que el gate bash.
// git sale de un directorio de confianza (uno plantado delante en PATH que sale con 128 dejaba exento
// todo projects/), sin configuración global ni del sistema (un ~/.gitconfig roto hacía lo mismo) y en
// inglés: solo «not a git repository» cuenta como fuera de repo; cualquier otro error, o no tener git
// de confianza, escanea.

function gitEnv(): NodeJS.ProcessEnv {
  // Se construye en cada llamada: los cambios de entorno posteriores a la carga del módulo cuentan.
  const env: NodeJS.ProcessEnv = {};
  for (const [k, v] of Object.entries(process.env)) if (!k.startsWith("GIT_")) env[k] = v;
  delete env.LANGUAGE;
  const out: NodeJS.ProcessEnv = { ...env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", LC_ALL: "C" };
  // PATH de confianza para el git que decide la exención (revisión #1698 r1, P2-3).
  if (process.platform !== "win32") out.PATH = trustedBinDirs().join(":");
  return out;
}

// excludesFile explícito vacío: sin él, git usa $XDG_CONFIG_HOME/git/ignore aunque no haya configuración
// global, y esa ruta la puede escribir el agente.
const NO_GLOBAL_EXCLUDES = ["-c", "core.excludesFile=/dev/null"];

function gitExecutable(): string | null {
  return process.platform === "win32" ? "git" : trustedBin("git");
}

// Destino real: resuelve symlinks componente a componente, también en rutas que aún no existen y en
// enlaces colgantes (la escritura sigue el enlace). Un enlace ignorado hacia un fichero versionado no
// puede dejar exento el destino: git check-ignore juzga la ruta léxica. Exceso de enlaces → null.
export function resolveRealDestination(path: string): string | null {
  const pending = (isAbsolute(path) ? path : resolve(process.cwd(), path)).split("/").filter(Boolean).reverse();
  let cur = "/";
  let hops = 0;
  while (pending.length) {
    const part = pending.pop() as string;
    if (part === ".") continue;
    if (part === "..") { cur = dirname(cur); continue; }
    const next = join(cur, part);
    let target: string | null = null;
    try {
      if (lstatSync(next).isSymbolicLink()) target = readlinkSync(next);
    } catch {
      // no existe: componente nuevo, se conserva
    }
    if (target === null) { cur = next; continue; }
    if (++hops > 40) return null;
    if (isAbsolute(target)) cur = "/";
    pending.push(...target.split("/").filter(Boolean).reverse());
  }
  return cur;
}

export function isGitIgnoredDestination(path: string): boolean {
  const abs = resolveRealDestination(path);
  if (abs === null) return false; // cadena de enlaces sin fin: escanear
  let dir = dirname(abs);
  while (dir !== dirname(dir)) {
    try {
      if (statSync(dir).isDirectory()) break;
    } catch {
      // no existe: subir
    }
    dir = dirname(dir);
  }
  const git = gitExecutable();
  if (!git) return false; // sin git de confianza: escanear
  const env = gitEnv();
  const top = spawnSync(git, [...NO_GLOBAL_EXCLUDES, "-C", dir, "rev-parse", "--show-toplevel"], { env, encoding: "utf-8" });
  if (top.error) return false;
  if (top.status !== 0) return /not a git repository/i.test(String(top.stderr ?? ""));
  const ign = spawnSync(git, [...NO_GLOBAL_EXCLUDES, "-C", dir, "check-ignore", "-q", "--", abs], { env });
  return !ign.error && ign.status === 0;
}

// bash del clasificador: SAVIA_BASH si la operadora lo fija, el de Git for Windows en Windows y, en el
// resto, solo uno de confianza (uno plantado delante en PATH podía inventarse el veredicto).
function classifierBash(): string | null {
  if (process.env.SAVIA_BASH) return process.env.SAVIA_BASH;
  if (process.platform === "win32") return bashExecutable();
  return trustedBin("bash");
}

// Entorno de los scripts del clasificador (paridad con savia_safe_path de .claude/hooks/lib/safe-env.sh):
// los hijos resuelven jq, python3 y curl por PATH, así que heredar el PATH del agente dejaba que un jq
// plantado en ~/.local/bin se inventara el ALLOW del decisor; BASH_ENV/ENV cargaban código antes del
// script y PYTHON* redirigían los módulos de python3. En Windows no hay lista de confianza: PATH intacto.
const CLASSIFIER_ENV_DROP = [
  "BASH_ENV", "ENV", "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_EXEC_PATH", "GIT_CEILING_DIRECTORIES",
  "PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP",
];

export function classifierEnv(src: NodeJS.ProcessEnv = process.env, platform: string = process.platform): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = { ...src };
  for (const k of CLASSIFIER_ENV_DROP) delete env[k];
  if (platform !== "win32") {
    const dirs = trustedDirs(src);
    env.PATH = dirs.length ? dirs.join(":") : "/usr/bin:/bin";
  }
  return env;
}

// Ruta del destino relativa a la raíz del repo: la raíz del workspace (CLAUDE_PROJECT_DIR o cwd) y, si el
// destino no cuelga de ella, la raíz git del destino. Las exenciones de hooks, fixtures y scripts del
// shield valen solo desde esa raíz; con subcadenas, docs/tests/hooks/x.md saltaba todo el escaneo.
// Sin raíz conocida: null, y ninguna exención.
export function repoRelativePath(realPath: string): string | null {
  const roots: string[] = [];
  const ws = resolveRealDestination(process.env.CLAUDE_PROJECT_DIR || process.cwd());
  if (ws) roots.push(ws);
  for (const root of roots) {
    const top = root.replace(/\/$/, "") + "/";
    if (root !== "/" && realPath.startsWith(top)) return realPath.slice(top.length);
  }
  const git = gitExecutable();
  if (git) {
    let dir = dirname(realPath);
    while (dir !== dirname(dir)) {
      try {
        if (statSync(dir).isDirectory()) break;
      } catch {
        // no existe: subir
      }
      dir = dirname(dir);
    }
    const top = spawnSync(git, [...NO_GLOBAL_EXCLUDES, "-C", dir, "rev-parse", "--show-toplevel"], { env: gitEnv(), encoding: "utf-8" });
    if (!top.error && top.status === 0) {
      const root = resolveRealDestination(String(top.stdout).trim());
      if (root && root !== "/" && realPath.startsWith(root.replace(/\/$/, "") + "/")) {
        return realPath.slice(root.replace(/\/$/, "").length + 1);
      }
    }
  }
  return null;
}
// Proyecto de producto del workspace: solo $CLAUDE_PROJECT_DIR/projects/ (ruta relativa resuelta desde
// cwd). Cualquier otro segmento «projects/» (docs/projects/, otro repo) no rebaja nada.
function inWorkspaceProject(normPath: string): boolean {
  const root = normalizePath(resolve(process.env.CLAUDE_PROJECT_DIR || process.cwd()));
  const abs = normalizePath(isAbsolute(normPath) ? normPath : resolve(process.cwd(), normPath));
  return abs.startsWith(`${root.replace(/\/$/, "")}/projects/`);
}

// ── Ejecución de los scripts del clasificador con stdin ──

interface RunResult { code: number | null; stdout: string; error?: Error; timedOut: boolean }

function runWithInput(
  bash: string, args: string[], input: string, timeoutMs: number, extraEnv: NodeJS.ProcessEnv = {},
): Promise<RunResult> {
  return new Promise((done) => {
    let stdout = "";
    let timedOut = false;
    let settled = false;
    const finish = (r: RunResult) => { if (!settled) { settled = true; done(r); } };
    let child;
    try {
      child = spawn(bash, args, { stdio: ["pipe", "pipe", "ignore"], env: { ...classifierEnv(), ...extraEnv } });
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

function decisionSchemaOk(o: Record<string, unknown> | null): boolean {
  if (!o) return false;
  const keys = Object.keys(o).sort().join(",");
  if (keys !== "action,confidence,hard_block,label,reason") return false;
  const { action, reason, label, confidence, hard_block } = o;
  return (
    (action === "ALLOW" || action === "WARN" || action === "BLOCK") &&
    typeof reason === "string" &&
    (label === "public" || label === "confidential" || label === "ambiguous") &&
    typeof confidence === "number" && confidence >= 0 && confidence <= 1 &&
    typeof hard_block === "boolean" &&
    (hard_block === false || action === "BLOCK")
  );
}

function blockMalformed(normPath: string, what: string): never {
  auditLog({ layer: "fallback", verdict: "BLOCKED", reason: `classifier_malformed_${what}`, file: normPath });
  throw new Error(
    `BLOCKED [Savia Shield]: el clasificador no dio un veredicto válido (${what}) para ${normPath}; no se puede evaluar.`,
  );
}

// ── Base64 fragmentado (auditoría Codex 2026-12-11, P1) ───────────────────
//
// Un secreto partido en varias escrituras de base64 corto (<40 caracteres, por debajo del umbral de
// bloque) se recompone solo al unir lo ya escrito con lo nuevo; y su texto decodificado nunca llegaba
// al clasificador porque el contenido en bruto no pasaba de 50 caracteres. Aquí se decodifica todo
// bloque de 24+ caracteres (del contenido nuevo y de la unión existente+nuevo) y el texto legible
// resultante se pone DELANTE del contenido que ve el clasificador (si fuera detrás, el relleno en
// bruto quedaría fuera del primer tramo del clasificador). No se recorta nada.
//
// El contenido a juzgar es el RESULTADO de la escritura (revisión r1): en Write, el contenido nuevo
// (reemplaza el fichero); en Edit, el fichero existente con oldString→newString (todas las apariciones
// con replaceAll). Unir «existente + nuevo» no modela ninguna de las dos: un Edit al principio o en medio
// evadía el gate y un Write que reemplazaba daba falsos positivos.
const FRAG_B64_RX = /[A-Za-z0-9+/]{24,}={0,2}/g;
// Plazo total del clasificador (s): recorre el contenido entero por tramos y, si no le cabe, sale con 4.
const CLASSIFY_DEADLINE_S = 22;

// Contenido del fichero tras la escritura: el resultado literal y, por cada costura de la edición, tres
// variantes con los espacios en blanco de esa costura quitados (por la izquierda, por la derecha y por
// los dos lados): un fragmento al final de una línea y el siguiente al principio de otra se recomponen
// igual, sin pegar el resto del texto que rodea a otras costuras. null si no se puede calcular: Edit cuyo
// oldString no está en el fichero, o replaceAll con más de MAX_SEAMS apariciones.
export const MAX_SEAMS = 200;
const SEAM_WINDOW = 4096;

export function resultingContent(
  isEdit: boolean, existing: string, content: string, oldString: string | null, replaceAll: boolean,
): string[] | null {
  if (!isEdit || oldString === null || oldString === "" || existing === "") return [content];
  // Saltos normalizados en los tres textos antes de comparar (como el modo texto del gate bash): un
  // fichero CRLF con un oldString en LF no es un Edit imposible de calcular.
  const lf = (s: string) => s.replace(/\r\n?/g, "\n");
  existing = lf(existing);
  content = lf(content);
  oldString = lf(oldString);
  const first = existing.indexOf(oldString);
  if (first < 0) return null;
  const pieces = replaceAll
    ? existing.split(oldString)
    : [existing.slice(0, first), existing.slice(first + oldString.length)];
  if (pieces.length - 1 > MAX_SEAMS) return null;
  const out = [pieces.join(content)];
  // Las variantes por costura solo miran una ventana alrededor de la costura (un bloque de base64 no
  // cruza espacios en blanco): copiar el fichero entero por costura costaba O(tamaño × costuras) y con
  // varios MB agotaba el tiempo del hook (revisión r2). El resultado literal completo va arriba.
  for (let k = 0; k < pieces.length - 1; k++) {
    let prefix = pieces[k];
    for (let j = k - 1; j >= 0 && prefix.length < SEAM_WINDOW; j--) prefix = pieces[j] + content + prefix;
    prefix = prefix.slice(-SEAM_WINDOW);
    let suffix = pieces[k + 1];
    for (let j = k + 2; j < pieces.length && suffix.length < SEAM_WINDOW; j++) suffix = suffix + content + pieces[j];
    suffix = suffix.slice(0, SEAM_WINDOW);
    out.splice(out.length, 0,
      prefix.trimEnd() + content.trimStart() + suffix,
      prefix + content.trimEnd() + suffix.trimStart(),
      prefix.trimEnd() + content.trim() + suffix.trimStart(),
    );
  }
  return out;
}

export function decodedBase64Fragments(sources: string[]): { text: string } {
  const found = new Set<string>();
  for (const src of sources) {
    for (const m of src.match(FRAG_B64_RX) ?? []) found.add(m);
  }
  const blobs = [...found].sort(); // mismo orden que el gate bash: los dos truncan los mismos bloques
  const dec = new TextDecoder("utf-8", { fatal: true });
  const out: string[] = [];
  for (const blob of blobs) {
    let txt: string;
    try {
      txt = dec.decode(Buffer.from(blob.replace(/=+$/, ""), "base64"));
    } catch {
      continue; // no es UTF-8: no es texto, el clasificador no tiene nada que leer
    }
    if (txt.length < 8) continue;
    const printable = [...txt].filter((c) => c >= " " || c === "\n" || c === "\t").length;
    if (printable / txt.length < 0.9) continue;
    out.splice(out.length, 0, txt);
  }
  return { text: out.join("\n") };
}

// ── Main guard ────────────────────────────────────────────────────────────

export async function dataSovereigntyGate(
  input: ToolInput, output: ToolOutput,
): Promise<void> {
  const tool = extractToolName(input);
  if (tool !== "edit" && tool !== "write") return;

  const rawPath = extractFilePath(input, output);
  if (!rawPath) return;

  // Todas las exenciones por ruta (fixtures, hooks, tests/hooks, shield, privados) se juzgan sobre el
  // destino real: un symlink bajo una ruta exenta hacia un fichero público no hereda la exención.
  // Cadena de enlaces sin fin: ruta que no casa con ninguna exención.
  const resolved = resolveRealDestination(rawPath);
  const normPath = resolved === null ? "/__enlaces_sin_fin__/destino" : normalizePath(resolved);

  // ── Skip private destinations ──
  // N4/N4b files are never scanned. Writing TO private locations is always allowed.
  // Includes: projects/, tenants/, output/, .savia/, hooks/, tests/hooks/
  const rel = repoRelativePath(normPath);
  if (rel !== null && isTestFixtureRel(rel)) return;
  if (isPrivateDestination(normPath) && isGitIgnoredDestination(normPath)) return;
  if (rel !== null && isHookSelfRefRel(rel)) return; // hooks + tests/hooks self-references
  // Proyecto de producto público: sus tests y docs usan IPs de LAN como datos de ejemplo; ahí una IP
  // interna avisa en vez de bloquear. Las credenciales bloquean igual (paridad con el gate bash).
  const inPublicProject = inWorkspaceProject(normPath);

  const content = extractContent(input, output);
  // Un Edit que borra texto (newString vacío) también cambia lo que queda en el fichero: juntar lo que
  // había a los dos lados del texto borrado puede recomponer un secreto (revisión r2).
  const editDeletes = tool === "edit" && !content && !!extractOldString(input, output);
  if (!content && !editDeletes) return;

  // ── Shield script self-references ──
  // Legitimate sovereignty/shield scripts contain credential patterns for detection
  if (rel !== null && isShieldScriptRel(rel)) return;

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
  // El clasificador recibe el contenido entero y lo recorre por tramos. Antes no recibía el contenido por stdin (execFile sin entrada)
  // y cualquier error se leía como «permitido»: ahora una salida vacía, no JSON o sin acción
  // reconocible bloquea, igual que en el gate bash.
  const root = process.env.CLAUDE_PROJECT_DIR || process.cwd();
  const result = resultingContent(
    tool === "edit", existingContent, content, extractOldString(input, output), extractReplaceAll(input, output),
  );
  if (result === null) {
    // Fallo cerrado: un Edit cuyo oldString no está en el fichero no permite calcular lo que quedaría.
    blockMalformed(normPath, "edit_unresolvable");
  }
  const frag = decodedBase64Fragments([content, ...result]);
  const classifyInput = frag.text ? `${frag.text}\n${content}` : content;
  const classifyScript = join(root, "scripts/sovereignty-classify.sh");
  const decideScript = join(root, "scripts/sovereignty-decide.sh");
  // Texto decodificado de base64 ⇒ se clasifica siempre: con un contenido nuevo corto (o vacío) la suma
  // no pasaba de 50 y un secreto de 49 caracteres recompuesto no llegaba al clasificador (revisión r2).
  if (classifyInput.length > 50 || frag.text !== "") {
    // Fallo cerrado: sin los dos scripts no hay clasificación y no se puede dar por bueno.
    if (!existsSync(classifyScript) || !existsSync(decideScript)) blockMalformed(normPath, "classifier_unavailable");
    const bash = classifierBash();
    if (!bash) blockMalformed(normPath, "bash");
    const cls = await runWithInput(bash, [classifyScript, "--context-path", normPath], classifyInput, 25000,
      { SOVEREIGNTY_DEADLINE: String(CLASSIFY_DEADLINE_S) });
    if (cls.code === 4 || cls.timedOut) {
      auditLog({ layer: "fallback", verdict: "BLOCKED", reason: "classifier_deadline", file: normPath });
      throw new Error(
        `BLOCKED [Savia Shield]: el contenido entero de ${normPath} no se pudo clasificar en el tiempo del control; ` +
          `no se deja pasar a medias. Parte la escritura en trozos más pequeños.`,
      );
    }
    if (cls.error) blockMalformed(normPath, "error");
    if (cls.code !== 0) blockMalformed(normPath, "output");
    const classObj = parseObject(cls.stdout);
    if (!classObj) blockMalformed(normPath, "output");
    const label = String(classObj.label ?? "");
    const conf = Number(classObj.confidence ?? 0);
    const dest = isN1Destination(normPath) ? "n1" : "n4";
    // El decisor sale con 1 en BLOCK: lo que cuenta es su salida, no el código.
    const dec = await runWithInput(bash, [decideScript, "--dest", dest], cls.stdout, 10000);
    if (dec.error || dec.timedOut) blockMalformed(normPath, dec.timedOut ? "timeout" : "error");
    const decObj = parseObject(dec.stdout);
    const action = decObj ? String(decObj.action ?? "") : "";
    const reason = decObj ? String(decObj.reason ?? "") : "";
    if (action !== "ALLOW" && action !== "WARN" && action !== "BLOCK") blockMalformed(normPath, "decision");
    // Paridad con el hook bash (auditoría Codex 2026-12-09): la respuesta se valida entera antes de
    // aceptar ningún campo: exactamente action, reason, label, confidence y hard_block, con tipos y
    // rangos, y hard_block=false salvo en BLOCK.
    if (!decisionSchemaOk(decObj)) blockMalformed(normPath, "decision_schema");
    // ALLOW/WARN con código de salida distinto de 0 (o cualquier código > 1) es una salida incoherente.
    if ((action !== "BLOCK" && dec.code !== 0) || dec.code === null || dec.code > 1) blockMalformed(normPath, "decision");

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
