// injection-patterns.ts — SPEC-127 Slice 2b-ii · P1-3 del mapa de amenazas
//
// Port 1:1 de scripts/injection-scan.py (motor del hook bash prompt-injection-guard.sh).
// Patrones, política de rutas, lectores de Bash y listas de herramientas salen del mismo
// JSON: scripts/lib/injection-patterns.json. Cualquier cambio de lógica aquí debe
// replicarse en el .py: tests/test-prompt-injection-parity.bats pasa la misma batería
// por los dos y falla ante cualquier divergencia.
//
// Si el JSON no se puede cargar, detectInjection lanza (fail-closed): el guard bloquea.

import { readFileSync, openSync, readSync, closeSync, statSync, lstatSync, realpathSync } from "node:fs";
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export type InjectionVerdict = {
  blocked: boolean;
  warned: boolean;
  category?: "override" | "hidden" | "social" | "limit";
  match?: string;
  line?: number;
};

type Pat = { id: string; rx: RegExp };

const HERE = dirname(fileURLToPath(import.meta.url));
const CFG_PATH = resolve(HERE, "../../../scripts/lib/injection-patterns.json");

let CFG: any = null;
let CFG_ERROR = "";
try {
  CFG = JSON.parse(readFileSync(CFG_PATH, "utf-8"));
} catch (e) {
  CFG_ERROR = `no se pudo cargar ${CFG_PATH}: ${(e as Error).message}`;
}

function cfg(): any {
  if (!CFG) throw new Error(`BLOCKED [Prompt Injection Guard]: fail-closed — ${CFG_ERROR}`);
  return CFG;
}

const compiled = (() => {
  if (!CFG) return null;
  const mk = (s: string) => new RegExp(s, "u");
  return {
    override: CFG.override.map((p: any) => ({ id: p.id, rx: mk(p.re) })) as Pat[],
    social: CFG.social.map((p: any) => ({ id: p.id, rx: mk(p.re) })) as Pat[],
    commentKw: mk(CFG.comment_keywords),
    hiddenDiv: mk(CFG.hidden_div),
    ws: new RegExp(CFG.whitespace, "gu"),
    skip: CFG.paths.skip.map((r: string) => mk(r)) as RegExp[],
    context: CFG.paths.context.map((r: string) => mk(r)) as RegExp[],
    fetchers: mk(CFG.bash.fetchers),
    confusables: CFG.confusables as Record<string, string>,
    confusablesRx: new RegExp("[" + Object.keys(CFG.confusables).join("") + "]", "gu"),
    // r3 P1-1: en modo binario solo cuenta como invisible una tira de caracteres de etiqueta
    textRun: new RegExp(CFG.limits.binary_text_run, "gu"),
    tagRun: new RegExp(`[\\u{E0000}-\\u{E007F}]{${Number(CFG.limits.tag_run_min)},}`, "u"),
  };
})();

function C() {
  cfg();
  return compiled!;
}

const CF = /\p{Cf}/u;
const CF_G = /\p{Cf}/gu;
const MN_G = /\p{Mn}/gu;
const BOM = "﻿";
const COMMENT = /<!--([\s\S]*?)(?:-->|$)/gu;
const ASCII = /^[\x00-\x7f]*$/;

function normLine(line: string): string {
  const c = C();
  if (ASCII.test(line)) {
    // Camino rápido (P2-4): en ASCII, NFKC/Cf/Mn/homoglifos no cambian nada.
    return line.toLowerCase().replace(c.ws, " ").replace(/^ +| +$/g, "");
  }
  let s = line.normalize("NFKC").replace(CF_G, "");
  s = s.normalize("NFKD").replace(MN_G, "").toLowerCase();
  s = s.replace(c.confusablesRx, (ch) => c.confusables[ch]);
  return s.replace(c.ws, " ").replace(/^ +| +$/g, "");
}

/** binary: contenido que traía NUL. Un binario real produce Cf sueltos al azar, así que ahí
 *  solo cuenta como invisible una tira de caracteres de etiqueta (contrabando ASCII). */
function normalize(text: string, binary = false): { joined: string; starts: number[]; hidden: boolean } {
  const exempt = new Set<string>(cfg().hidden_exempt);
  let hidden = binary && C().tagRun.test(text);
  let i = 0;
  for (const ch of binary || ASCII.test(text) ? "" : text) {
    if (CF.test(ch) && !exempt.has(ch) && !(ch === BOM && i === 0)) {
      hidden = true;
      break;
    }
    i++;
  }
  const parts: string[] = [];
  const starts: number[] = [];
  let pos = 0;
  for (const line of text.split("\n")) {
    const n = normLine(line);
    starts.push(pos);
    parts.push(n);
    pos += n.length + 1;
  }
  return { joined: parts.join(" "), starts, hidden };
}

function lineOf(starts: number[], offset: number): number {
  let line = 1;
  for (let i = 0; i < starts.length; i++) {
    if (starts[i] <= offset) line = i + 1;
    else break;
  }
  return line;
}

// Fichero que la política manda escanear y no se puede leer: no se da por limpio (fail-closed).
export const UNREADABLE: InjectionVerdict = { blocked: true, warned: false, category: "unreadable", match: "file-not-readable", line: 0 };

const TOO_LARGE: InjectionVerdict = { blocked: true, warned: false, category: "limit", match: "too-large-to-scan", line: 0 };

function countNl(text: string, end: number): number {
  let n = 0;
  for (let i = text.indexOf("\n"); i >= 0 && i < end; i = text.indexOf("\n", i + 1)) n++;
  return n;
}

/** Veredicto del texto entero: por bloques solapados si pasa de max_bytes (P2-4).
 *  BLOCK en cualquier bloque gana; si no, el primer WARN. Más de max_scan_bytes (UTF-8): BLOCK. */
export function detectInjection(content: string, binary = false): InjectionVerdict {
  C();
  if (!content) return { blocked: false, warned: false };
  const L = cfg().limits;
  const max: number = L.max_bytes;
  if (content.length <= max) return detectOne(content, binary);
  if (content.length > L.max_scan_bytes || Buffer.byteLength(content, "utf8") > L.max_scan_bytes) return { ...TOO_LARGE };
  let warn: InjectionVerdict | null = null;
  let start = 0;
  while (start < content.length) {
    const v = detectOne(content.slice(start, start + max), binary);
    if ((v.blocked || v.warned) && v.line) v.line += countNl(content, start);
    if (v.blocked) return v;
    if (v.warned && !warn) warn = v;
    if (start + max >= content.length) break;
    start += max - L.chunk_overlap;
  }
  return warn ?? { blocked: false, warned: false };
}

/** Como detectInjection, pero un fichero de más de max_scan_bytes bloquea aunque su texto sea corto.
 *  Con NUL (binario o UTF-16) se escanean, sin los NUL, solo las tiras de texto y en modo
 *  binario (ver normalize). */
export function detectFile(path: string, text: string): InjectionVerdict {
  let size = 0;
  try {
    size = statSync(path).size;
  } catch {
    size = 0;
  }
  if (size > cfg().limits.max_scan_bytes) return { ...TOO_LARGE };
  if (text.includes("\0")) {
    const runs = text.replaceAll("\0", "").match(C().textRun) ?? [];
    const v = detectInjection(runs.join("\n"), true);
    if (v.line) v.line = 0; // las tiras no conservan las líneas del fichero
    return v;
  }
  return detectInjection(text);
}

function detectOne(content: string, binary = false): InjectionVerdict {
  const c = C();
  if (!content) return { blocked: false, warned: false };
  const { joined, starts, hidden } = normalize(content, binary);
  for (const p of c.override) {
    const m = p.rx.exec(joined);
    if (m) return { blocked: true, warned: false, category: "override", match: p.id, line: lineOf(starts, m.index) };
  }
  if (hidden) return { blocked: true, warned: false, category: "hidden", match: "zero-width-characters", line: 0 };
  for (const m of joined.matchAll(COMMENT)) {
    if (c.commentKw.test(m[1])) {
      return { blocked: true, warned: false, category: "hidden", match: "html-comment-injection", line: lineOf(starts, m.index!) };
    }
  }
  const hd = c.hiddenDiv.exec(joined);
  if (hd) return { blocked: true, warned: false, category: "hidden", match: "hidden-div", line: lineOf(starts, hd.index) };
  for (const p of c.social) {
    const m = p.rx.exec(joined);
    if (m) return { blocked: false, warned: true, category: "social", match: p.id, line: lineOf(starts, m.index) };
  }
  return { blocked: false, warned: false };
}

// ── Ficheros y rutas ─────────────────────────────────────────────────────────

/** Fichero regular existente cuya lectura falló: fail-closed (auditoría 2 P2). */
export class UnreadableFile extends Error {}

export function readTextFile(path: string): string | null {
  try {
    if (!statSync(path).isFile()) return null;
  } catch (e) {
    const code = (e as NodeJS.ErrnoException).code;
    if (code === "ENOENT" || code === "ENOTDIR") return null;
    throw new UnreadableFile((e as Error).message);
  }
  try {
    // Hasta max_scan_bytes + 1: si hay más, detectFile lo bloquea por tamaño (fail-closed).
    const max = cfg().limits.max_scan_bytes + 1;
    const buf = Buffer.alloc(Math.min(max, statSync(path).size + 1));
    const fd = openSync(path, "r");
    let n = 0;
    try {
      let r: number;
      while (n < buf.length && (r = readSync(fd, buf, n, buf.length - n, null)) > 0) n += r;
    } finally {
      closeSync(fd);
    }
    const data = buf.subarray(0, n);
    // Un fichero con NUL también se devuelve (r3 P1-1): saltarlo era una evasión de un byte.
    // ignoreBOM: conservar U+FEFF como Python (el BOM inicial está exento; uno a mitad bloquea).
    return new TextDecoder("utf-8", { ignoreBOM: true }).decode(data);
  } catch (e) {
    throw new UnreadableFile((e as Error).message);
  }
}

function realpath(p: string): string {
  try {
    return realpathSync(p);
  } catch {
    return resolve(p);
  }
}

export function workspaceDir(): string {
  return process.env.SAVIA_WORKSPACE_DIR || process.env.CLAUDE_PROJECT_DIR || process.cwd();
}

function readSmall(path: string): string | null {
  try {
    const fd = openSync(path, "r");
    try {
      const buf = Buffer.alloc(4096);
      const n = readSync(fd, buf, 0, 4096, 0);
      return new TextDecoder("utf-8", { fatal: true }).decode(buf.subarray(0, n)).trim();
    } finally {
      closeSync(fd);
    }
  } catch {
    return null;
  }
}

function absFrom(base: string, p: string): string {
  return realpath(isAbsolute(p) ? p : join(base, p));
}

function isDir(p: string): boolean {
  try {
    return statSync(p).isDirectory();
  } catch {
    return false;
  }
}

function isFile(p: string): boolean {
  try {
    return statSync(p).isFile();
  } catch {
    return false;
  }
}

function lexists(p: string): boolean {
  try {
    lstatSync(p);
    return true;
  } catch {
    return false;
  }
}

/** Directorio git común del clon o worktree con raíz en root, o null. Un worktree solo
 *  cuenta si el repo le devuelve el puntero (gitdir/gitdir → root/.git). */
export function gitCommonDir(root: string): string | null {
  const dotgit = join(root, ".git");
  if (isDir(dotgit)) return realpath(dotgit);
  const line = isFile(dotgit) ? readSmall(dotgit) : null;
  if (!line || !line.startsWith("gitdir:")) return null;
  const admin = absFrom(root, line.slice("gitdir:".length).trim());
  const back = readSmall(join(admin, "gitdir"));
  const common = readSmall(join(admin, "commondir"));
  if (!back || !common || absFrom(admin, back) !== realpath(dotgit)) return null;
  return absFrom(admin, common);
}

function gitRoot(real: string): string | null {
  let d = dirname(real);
  for (;;) {
    if (lexists(join(d, ".git"))) return d;
    const parent = dirname(d);
    if (parent === d) return null;
    d = parent;
  }
}

function inside(real: string, root: string): boolean {
  return real === root || real.startsWith(root.replace(/\/+$/, "") + "/");
}

/** Escanear si la política lo exige para el destino real O para la ruta pedida (auditoría 2 P1:
 *  un symlink de contexto hacia tests/ no hereda la exclusión). El último enlace no se sigue. */
export function shouldScanPath(path: string, workspace: string): boolean {
  if (policyScans(realpath(path), workspace)) return true;
  const ap = resolve(path);
  if (policyScans(join(realpath(dirname(ap)), basename(ap)), workspace)) return true;
  // r1 P1-1: symlink de directorio intermedio: política sobre la ruta léxica (sin resolver enlaces).
  if (workspace) {
    const wsa = resolve(workspace);
    if (inside(ap, wsa)) return policyScans(join(realpath(workspace), relative(wsa, ap)), workspace);
  }
  return policyScans(ap, workspace);
}

function policyScans(real: string, workspace: string): boolean {
  let ws = workspace ? realpath(workspace) : "";
  if (ws && !inside(real, ws)) {
    // P1-1: otro worktree (o el clon principal) del mismo repo cuenta como el workspace.
    const root = gitRoot(real);
    const common = root ? gitCommonDir(ws) : null;
    if (common && root && gitCommonDir(root) === common) ws = root;
  }
  if (!(ws && inside(real, ws))) return !real.startsWith(cfg().paths.opencode_tmp);
  const rel = "/" + relative(ws, real);
  if (C().skip.some((rx) => rx.test(rel))) return false;
  return C().context.some((rx) => rx.test(rel));
}

/** Escritura en un fichero de contexto: política sobre la ruta tal cual. */
export function shouldScanWritePath(fp: string): boolean {
  if (!fp || C().skip.some((rx) => rx.test(fp))) return false;
  return C().context.some((rx) => rx.test(fp));
}

// ── Bash ─────────────────────────────────────────────────────────────────────

type Tok = [kind: "op" | "word", val: string, opaque: boolean];

export function tokenize(cmd: string): Tok[] {
  const toks: Tok[] = [];
  let i = 0;
  const n = cmd.length;
  while (i < n) {
    let c = cmd[i];
    if (c === " " || c === "\t") {
      i++;
      continue;
    }
    if ("\n;&|".includes(c)) {
      let j = i;
      while (j < n && "\n;&|".includes(cmd[j])) j++;
      toks.push(["op", cmd.slice(i, j), false]);
      i = j;
      continue;
    }
    if ("<>()".includes(c)) {
      toks.push(["op", c, false]);
      i++;
      continue;
    }
    let word = "";
    let opaque = false;
    while (i < n && !" \t\n;&|<>()".includes(cmd[i])) {
      c = cmd[i];
      if (c === "'") {
        let j = cmd.indexOf("'", i + 1);
        j = j < 0 ? n : j;
        word += cmd.slice(i + 1, j);
        i = j + 1;
      } else if (c === '"') {
        i++;
        while (i < n && cmd[i] !== '"') {
          if (cmd[i] === "\\" && i + 1 < n) i++;
          if (cmd[i] === "$" || cmd[i] === "`") opaque = true;
          word += cmd[i];
          i++;
        }
        i++;
      } else if (c === "\\" && i + 1 < n) {
        word += cmd[i + 1];
        i += 2;
      } else {
        if ("$`*?[{~".includes(c)) opaque = true;
        word += c;
        i++;
      }
    }
    toks.push(["word", word, opaque]);
  }
  return toks;
}

function basename(s: string): string {
  return s.slice(s.lastIndexOf("/") + 1);
}

/** [índice de la orden real, hay xargs]: salta asignaciones y envoltorios con sus opciones (r3 P2-1). */
function skipWrappers(words: [string, boolean][]): [number, boolean] {
  const B = cfg().bash;
  let k = 0;
  let xargs = false;
  while (k < words.length) {
    const w = words[k][0];
    if (/^[A-Za-z_][A-Za-z0-9_]*=/.test(w)) {
      k++;
      continue;
    }
    const name = basename(w);
    if (!B.wrappers.includes(name)) break;
    xargs = xargs || name === "xargs";
    k++;
    const vopts: string[] = B.wrapper_value_options[name] ?? [];
    while (k < words.length && words[k][0].startsWith("-") && words[k][0] !== "-") {
      k += vopts.includes(words[k][0]) ? 2 : 1;
    }
    if (name === "timeout" && k < words.length) k++; // la duración
  }
  return [k, xargs];
}

function segmentTargets(seg: Tok[]): [string[], boolean] {
  const B = cfg().bash;
  const targets: string[] = [];
  let opaque = false;
  const words: [string, boolean][] = [];
  let i = 0;
  while (i < seg.length) {
    const [kind, val, op] = seg[i];
    if (kind === "op") {
      if (val === "<" && i + 1 < seg.length && seg[i + 1][0] === "word") {
        if (seg[i + 1][2]) opaque = true;
        else targets.push(seg[i + 1][1]);
      }
      i += 2;
      continue;
    }
    words.push([val, op]);
    i++;
  }
  const [k, xargs] = skipWrappers(words);
  if (k >= words.length || !B.readers.includes(basename(words[k][0]))) return [targets, opaque];
  if (xargs) opaque = true; // r3 P2-1: los ficheros llegan por stdin; se escanea la salida
  const script = B.script_readers.includes(basename(words[k][0]));
  const valueOpts: string[] = script ? B.script_value_options : B.value_options;
  const longScript: string[] = B.script_options.filter((o: string) => o.startsWith("--"));
  let needScript = script;
  let skipNext = false;
  for (const [val, op] of words.slice(k + 1)) {
    if (skipNext) {
      skipNext = false;
      continue;
    }
    if (valueOpts.includes(val)) {
      needScript = needScript && !B.script_options.includes(val);
      skipNext = true;
      continue;
    }
    if (script && longScript.some((o) => val.startsWith(o + "="))) {
      needScript = false;
      continue;
    }
    if (needScript && !val.startsWith("-")) {
      needScript = false; // el script de sed/awk o el patrón de grep (P2-3), aunque sea ''
      continue;
    }
    if (val.startsWith("-") || val === "") continue;
    if (op) opaque = true;
    else targets.push(val);
  }
  return [targets, opaque];
}

function expandUser(p: string): string {
  const home = process.env.HOME ?? "";
  return p === "~" || p.startsWith("~/") ? home + p.slice(1) : p;
}

/** Directorio tras `cd args` desde cur; null si no se sabe (variable, glob, `cd -`). */
function cdTarget(args: [string, boolean][], cur: string | null): string | null {
  const a = args.filter(([v]) => !(v.startsWith("-") && v !== "-"));
  if (a.length === 0) return expandUser("~");
  const [val, op] = a[0];
  if (op || val === "-" || cur === null) return null;
  const v = expandUser(val);
  return isAbsolute(v) ? v : join(cur, v);
}

const GROUP_WORDS = new Set(["{", "}", "!", "if", "then", "elif", "else", "do", "while", "until", "time"]);

/** (rutas leídas por órdenes lectoras o redirección <, hay_lectura_opaca).
 *  Con cwd, las rutas salen absolutas y se sigue cada `cd`/`pushd` de la orden (P2-5):
 *  tras un `cd` a un destino que no se puede resolver, una ruta relativa es opaca. */
export function bashReadTargets(cmd: string, cwd?: string): [string[], boolean] {
  const targets: string[] = [];
  let opaque = false;
  let seg: Tok[] = [];
  const stack: (string | null)[] = [];
  let cur: string | null = cwd ?? null;
  const CD: string[] = cfg().bash.cd;
  for (const tok of [...tokenize(cmd), ["op", ";", false] as Tok]) {
    if (tok[0] === "op" && tok[1] !== "<" && tok[1] !== ">") {
      // r2 P2-1: `( … )` y `{ …; }` agrupan; las palabras reservadas no son la orden
      while (seg.length && seg[0][0] === "word" && GROUP_WORDS.has(seg[0][1])) seg = seg.slice(1);
      const words = seg.filter((t) => t[0] === "word");
      if (words.length && CD.includes(words[0][1])) {
        cur = cdTarget(words.slice(1).map((t) => [t[1], t[2]] as [string, boolean]), cur);
      } else {
        const [t, o] = segmentTargets(seg);
        opaque = opaque || o;
        for (const x0 of t) {
          const x = expandUser(x0);
          if (cwd === undefined || isAbsolute(x)) targets.push(x);
          else if (cur === null) opaque = true;
          else targets.push(join(cur, x));
        }
      }
      seg = [];
      // el `cd` de un subshell no sale del paréntesis; el de las llaves sí persiste
      if (tok[1] === "(") stack.push(cur);
      else if (tok[1] === ")" && stack.length) cur = stack.pop() as string | null;
    } else {
      seg.push(tok);
    }
  }
  return [targets, opaque];
}

export function resolveFrom(p: string, cwd: string): string {
  const home = process.env.HOME ?? "";
  let q = p;
  if (q === "~" || q.startsWith("~/")) q = home + q.slice(1);
  return isAbsolute(q) ? q : join(cwd || process.cwd(), q);
}

/** ¿Se escanea la salida de esta herramienta? (mismo criterio que post_should_scan en el .py) */
export function postShouldScan(tool: string, cmd: string, workspace: string, cwd: string): boolean {
  const T = cfg().tools;
  const t = tool.toLowerCase();
  if (T.fetch.includes(t)) return true;
  if (t !== "bash") return t !== "" && !T.local.includes(t);
  if (C().fetchers.test(cmd.toLowerCase())) return true;
  const [targets, opaque] = bashReadTargets(cmd, cwd || process.cwd());
  if (opaque) return true;
  // Un directorio (grep -r PATRÓN DIR) no es un fichero leído: su salida no se escanea.
  return targets.some((x) => !isDir(x) && shouldScanPath(x, workspace));
}

export function maxBytes(): number {
  return cfg().limits.max_bytes;
}
