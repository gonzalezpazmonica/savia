// injection-patterns.ts — SPEC-127 Slice 2b-ii · P1-3 del mapa de amenazas
//
// Port 1:1 de scripts/injection-scan.py (motor del hook bash prompt-injection-guard.sh).
// Patrones, política de rutas, lectores de Bash y listas de herramientas salen del mismo
// JSON: scripts/lib/injection-patterns.json. Cualquier cambio de lógica aquí debe
// replicarse en el .py: tests/test-prompt-injection-parity.bats pasa la misma batería
// por los dos y falla ante cualquier divergencia.
//
// Si el JSON no se puede cargar, detectInjection lanza (fail-closed): el guard bloquea.

import { readFileSync, openSync, readSync, closeSync, statSync, realpathSync } from "node:fs";
import { dirname, isAbsolute, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export type InjectionVerdict = {
  blocked: boolean;
  warned: boolean;
  category?: "override" | "hidden" | "social";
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

function normLine(line: string): string {
  let s = line.normalize("NFKC").replace(CF_G, "");
  s = s.normalize("NFKD").replace(MN_G, "").toLowerCase();
  return s.replace(C().ws, " ").replace(/^ +| +$/g, "");
}

function normalize(text: string): { joined: string; starts: number[]; hidden: boolean } {
  const exempt = new Set<string>(cfg().hidden_exempt);
  let hidden = false;
  let i = 0;
  for (const ch of text) {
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

export function detectInjection(content: string): InjectionVerdict {
  const c = C();
  if (!content) return { blocked: false, warned: false };
  const { joined, starts, hidden } = normalize(content);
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

export function readTextFile(path: string): string | null {
  try {
    if (!statSync(path).isFile()) return null;
    const max = cfg().limits.max_bytes;
    const buf = Buffer.alloc(max);
    const fd = openSync(path, "r");
    let n = 0;
    try {
      let r: number;
      while (n < max && (r = readSync(fd, buf, n, max - n, null)) > 0) n += r;
    } finally {
      closeSync(fd);
    }
    const data = buf.subarray(0, n);
    if (data.subarray(0, cfg().limits.binary_probe_bytes).includes(0)) return null;
    // ignoreBOM: conservar U+FEFF como Python (el BOM inicial está exento; uno a mitad bloquea).
    return new TextDecoder("utf-8", { ignoreBOM: true }).decode(data);
  } catch {
    return null;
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

export function shouldScanPath(path: string, workspace: string): boolean {
  const real = realpath(path);
  const ws = workspace ? realpath(workspace) : "";
  const inside = !!ws && (real === ws || real.startsWith(ws.replace(/\/+$/, "") + "/"));
  if (!inside) return !real.startsWith(cfg().paths.opencode_tmp);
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
    if (c === "<" || c === ">") {
      toks.push(["op", c, false]);
      i++;
      continue;
    }
    let word = "";
    let opaque = false;
    while (i < n && !" \t\n;&|<>".includes(cmd[i])) {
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
  let k = 0;
  while (k < words.length && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(words[k][0]) || B.wrappers.includes(basename(words[k][0])))) k++;
  if (k >= words.length || !B.readers.includes(basename(words[k][0]))) return [targets, opaque];
  let skipNext = false;
  for (const [val, op] of words.slice(k + 1)) {
    if (skipNext) {
      skipNext = false;
      continue;
    }
    if (B.value_options.includes(val)) {
      skipNext = true;
      continue;
    }
    if (val.startsWith("-") || val === "") continue;
    if (op) opaque = true;
    else targets.push(val);
  }
  return [targets, opaque];
}

export function bashReadTargets(cmd: string): [string[], boolean] {
  let targets: string[] = [];
  let opaque = false;
  let seg: Tok[] = [];
  for (const tok of [...tokenize(cmd), ["op", ";", false] as Tok]) {
    if (tok[0] === "op" && tok[1] !== "<" && tok[1] !== ">") {
      const [t, o] = segmentTargets(seg);
      targets = targets.concat(t);
      opaque = opaque || o;
      seg = [];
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
  const [targets, opaque] = bashReadTargets(cmd);
  if (opaque) return true;
  return targets.some((x) => shouldScanPath(resolveFrom(x, cwd), workspace));
}

export function maxBytes(): number {
  return cfg().limits.max_bytes;
}
