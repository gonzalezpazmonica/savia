// dome-guard.ts — Guard de cúpulas en el motor (SE-436 S5, D30-4): regla nativa de savia-gates.
//
// Gemelo del hook de Claude Code `.claude/hooks/dome-guard.sh` (núcleo `.claude/hooks/lib/dome_guard.py`),
// ambos portados de `crates/space-orchestrator/src/dome_guard.rs` de Savia Space @ 9137d4f (ronda 5), más
// dos reglas propias: un cwd de sesión dentro de una cúpula la toca siempre y el registro no lo escribe el
// motor. Misma entrada, misma decisión y mismo motivo: tests/hooks/test-dome-guard-parity.bats. Cualquier cambio aquí va también allí.
//
// - Escritura (edit, write, patch, multiedit o un bash que escriba) dentro de una cúpula → ask.
// - Lectura de una cúpula N2+ no adjunta con proveedor de nube → ask; N3+ → deny.
// - Fuera de las cúpulas → pass. Registro ilegible → ask en todo lo que mira (falla cerrado).
//
// Principio (causa común de las variantes de las revisiones r1-r3): el guard no enumera formas peligrosas,
// enumera las seguras. Solo un lector conocido (READ_ONLY) con rutas literales se analiza con precisión;
// cualquier otra orden, con cualquier programa (también envoltorios, `sh -c`, `eval`, `$(...)`, comodines,
// llaves, `clave=valor`), alcanza una cúpula o el registro si alguna palabra cae en ellos o en un ancestro.
// Cualquier error que no sea un ENOENT real, cualquier tope que corte un análisis y cualquier herramienta
// desconocida con una ruta que los toque preguntan.
// El mismo principio aplica al directorio de trabajo (rondas 7-9 de Space): bash se analiza con su directorio
// si se sabe dónde corre (entrada objeto con las claves del esquema de bash de los dos motores y `workdir`
// ausente o texto no vacío; en Claude Code, `cwd` del payload de texto). Si no, veredicto cerrado y de coste
// constante: deny si la sesión es de nube y hay alguna cúpula N3 o superior, ask en el resto; nunca pass ni
// rebaja. Con el directorio conocido, una N3 en nube que la orden nombra o cuya ruta toca se deniega aunque el
// programa no sea un lector conocido (`base64`, `cp`, `curl -F file=@`). Una llamada sin herramienta se evalúa
// como cada herramienta y gana la más estricta.
// Falsos positivos aceptados (preguntan sin tocar una cúpula): un programa desconocido con `.` o una variable
// (`prettier --write .`), `rm -rf $X`, `mv a ..` y un literal entre comillas de un guion `-c`/`-e` que nombra
// un ancestro de una cúpula o del registro. Cualquier orden que mencione `dome-grant.sh` o `dome-grants` y no sea un
// lector conocido (`cat`, `grep`, `ls`, `head`, `tail`, `wc`, `stat`, `du`, `diff`, `nl`; `git` con `log`, `diff`, `show`,
// `status`, `blame`, `ls-files`, `ls-tree`, `grep`, `rev-parse`, `shortlog`, `cat-file`) ni un test (`bats`, `pytest`, `python -m unittest|pytest`) pregunta, aunque no lo
// escriba ni lo ejecute (p. ej. `echo scripts/dome-grant.sh`); esos lectores y tests pasan. En una rama `agent/*` o en modo autónomo el `ask` pasa a `deny` (r1 P2-2).
//
// Límite conocido: es un guard léxico. Una ruta montada en tiempo de ejecución dentro de un guion
// (`python3 -c "open('gall'+'inero/a','w')"`, variables calculadas) no se ve. La defensa en profundidad es el
// sandbox del motor o el modo mediado de Savia Space (SE-434).
//
// Límite de la concesión diaria (decisión de la operadora, 2026-12-03, «Límite declarado»): el guard es léxico y la
// concesión no es infalsificable. Un agente con el mismo usuario puede fabricar un fichero válido con formas que no
// reconoce (una ruta troceada en `python3 -c`, una variable calculada o cualquier comodín, p. ej.
// `cd ~/.sav* && cd dome-gr* && touch g.json`: no hay regla de comodín porque bloqueaba órdenes normales). Lo que protege de
// verdad son las reglas deny de la operadora (`Edit(//**/.savia/dome-grants/**)`, `Write(//**/.savia/dome-grants/**)`,
// `Bash(*/.savia/dome-grants*)`); el guard solo impide lo evidente. El entorno del proceso
// también es raíz de confianza: `SAVIA_DOME_GRANTS_DIR=/ruta claude -p …` hace que el hook hijo acepte una concesión
// fabricada fuera de `~/.savia`, donde las reglas deny no llegan (r1 P2-3). Impacto acotado: solo lectura de cúpulas N2, N3+
// sigue en deny y la concesión caduca a medianoche.

import {
  chmodSync, closeSync, fstatSync, futimesSync, lstatSync, mkdirSync, opendirSync, openSync, readdirSync,readFileSync, readlinkSync, readSync, realpathSync,
  statSync, unlinkSync, writeSync, fchmodSync, constants as fsc,
} from "node:fs"
import { createHash } from "node:crypto"
import { execFileSync } from "node:child_process"
import { homedir } from "node:os"
import { join as pathJoin } from "node:path"

export type DomeDecision = "pass" | "ask" | "deny"
export interface DomeVerdict {
  decision: DomeDecision
  reason: string
}
export interface DomeContext {
  cloud?: unknown
  attached?: unknown
  granted?: unknown
}
export interface DomeRequest {
  /** Raíz del workspace: de ella sale el registro por defecto. */
  root: string
  /** Directorio de la sesión: las rutas relativas de la herramienta se resuelven aquí. */
  project: string
  tool: string
  input: unknown
  /** `dome_context` de quien llama; sin él, nube y sin adjuntos. */
  context?: unknown
  /** El directorio de la llamada se conoce; si no, bash pregunta siempre. Por defecto, sí (el plugin lo sabe). */
  cwdKnown?: boolean
  /** Sesión (SE-462 S1): `session_id` del payload o `sessionID` de OpenCode; sin uno válido, una lectura N2+ pregunta. */
  sessionId?: unknown
  env: Record<string, string | undefined>
}

export const WRITE_NOTICE =
  "Usa una propuesta: Guardar como nota. El motor no escribe en una cúpula; la propuesta la revisa la persona"
export const UNKNOWN_NOTICE =
  "la orden toca una cúpula y no es una lectura conocida; si escribe, usa una propuesta: Guardar como nota"
export const CLOUD_DENIED =
  "contenido N3 o superior no sale a la nube: esta cúpula no se lee con el motor. " +
  "Pide a la persona una tarea del carril local; el resultado lo ve ella y no vuelve a ti"
export const GRANT_NOTICE =
  "la concesión diaria de una cúpula no la crea el motor: la crea la persona con scripts/dome-grant.sh y confirmando este aviso"
const GRANT_MENTIONS = ["dome-grant.sh", "dome-grants"]
/** Subcomandos de git que solo leen (sin `-c`, que puede fijar un programa, ni `--output`, que escribe, ni `-O`/`--open-files-in-pager`, que ejecuta una orden).
 * `--ext-diff`/`--textconv` dependen de la configuración, no de la orden, y se aceptan. */
const GIT_READ = new Set(["log", "diff", "show", "status", "blame", "ls-files", "ls-tree", "grep", "rev-parse", "shortlog", "cat-file"])

/**
 * La orden que menciona `dome-grant.sh` o `dome-grants` solo lee o corre sus tests (r1 P2-2): lectores conocidos
 * (`cat`, `grep`, `ls`…), `git log|diff|show|…` sin `-c` ni `--output`, y `bats`/`pytest`/`python -m unittest|pytest`
 * cuando lo que mencionan es un fichero de prueba. Sin redirección de salida, sin asignaciones y con cada orden
 * anidada (`$(…)`) también segura; cualquier otra cosa pregunta, aunque no escriba ni ejecute el guion (conservador).
 */
function grantMentionIsRead(cmds: Cmd[]): boolean {
  const mention = (w: string) => GRANT_MENTIONS.some((m) => w.toLowerCase().includes(m))
  return cmds.length > 0 && cmds.every((c) => {
    if (c.control || c.assigns.length > 0 || outputs(c) || c.words.length === 0) return false
    const args = c.words.map(literal)
    if (args.some((a) => a === null)) {
      // Una palabra dinámica (`~`, `$HOME`) solo vale en un lector conocido.
      return READ_ONLY.has(baseName(args[0] ?? ""))
    }
    const w = args as string[]
    const prog = baseName(w[0])
    if (READ_ONLY.has(prog)) return true
    if (prog === "git") {
      let i = 1
      while (i < w.length && w[i].startsWith("-")) {
        if (w[i] !== "-C" || i + 1 >= w.length) return false
        i += 2
      }
      // `-O<orden>` (también agrupado: `-nO`), `--open-files-in-pager=<orden>` y sus abreviaturas únicas (`--op…`) ejecutan
      // la orden por la shell; `--output` y sus abreviaturas (`--ou…`) escriben (r1 P1-1, ronda 2).
      return i < w.length && GIT_READ.has(w[i]) && !w.slice(i).some((a) => /^(--ou|--op|-[A-Za-z0-9]*O)/.test(a))
    }
    const testFile = (a: string) => !mention(a) || a.endsWith(".bats") || a.endsWith(".py")
    if (prog === "bats" || prog === "pytest") return w.slice(1).every(testFile)
    if (/^python[0-9.]*$/.test(prog)) return w[1] === "-m" && ["unittest", "pytest"].includes(w[2]) && w.slice(3).every(testFile)
    return false
  })
}

/** Aviso del fichero protegido que se toca: la concesión diaria tiene el suyo; el resto es el registro. */
let protectedGrantsDir = ""
let protectedMarksDir = ""
function fileNotice(f: string): string {
  if (protectedMarksDir !== "" && f === protectedMarksDir) return MARKS_NOTICE
  return protectedGrantsDir !== "" && f === protectedGrantsDir ? GRANT_NOTICE : REGISTRY_NOTICE
}

export const REGISTRY_NOTICE =
  "el registro de cúpulas no lo cambia el motor: lo cambia la persona desde Savia Space o con savia-vaults dome create"
export const PAYLOAD_NOTICE = "la llamada no se puede leer; no se sabe si toca una cúpula"
export const UNKNOWN_TOOL_NOTICE =
  "el guard no conoce esta herramienta y una de sus rutas toca una cúpula; si escribe, usa una propuesta: Guardar como nota"
/** Hooks bash de settings.json con gemelo nativo aquí: el puente no los vuelve a ejecutar. */
export const NATIVE_TWIN_HOOKS = ["dome-guard.sh"]
export const UNKNOWN_CWD_NOTICE =
  "no se sabe en qué directorio corre la orden, así que podría leer o escribir una cúpula: confirmar a mano"
export const GUARD_FAILED = "el guard falló; no se puede comprobar si la orden toca una cúpula"

const WRITERS = new Set(["cp", "mv", "rm", "touch", "tee", "sed", "dd", "install", "ln", "truncate", "chmod", "chown",
  "mkdir", "rmdir", "tar", "unzip", "rsync", "git", "python3", "python", "node", "bash", "sh", "perl", "ruby", "patch",
  "cpio", "zip", "7z", "scp", "curl", "wget", "eval", "rename", "unlink", "shred", "chgrp", "chattr", "setfacl"])
const WRITE_TOOLS = new Set(["edit", "write", "patch", "multiedit", "notebookedit", "apply_patch"])
const FILE_TOOLS = new Set(["read", "grep", "glob", "list"])
const READ_ONLY = new Set(["cat", "ls", "head", "tail", "grep", "wc", "stat", "du", "diff", "nl"])
const TRAVERSERS = new Set(["grep", "rg", "find", "tree", "du", "ls", "tar", "cp", "rsync", "zip", "cpio", "7z", "scp"])
const WRITE_PATH_KEYS = ["filePath", "file_path", "path", "notebook_path"]
// Esquema de la herramienta bash de los dos motores: OpenCode (command, workdir, timeout, description) y
// Claude Code (además run_in_background, dangerouslyDisableSandbox). Otra clave podría fijar el directorio.
const BASH_KEYS = new Set(["command", "workdir", "timeout", "description", "run_in_background", "dangerouslyDisableSandbox"])
// Profundidad con la que una búsqueda recursiva mira enlaces que entran en una cúpula.
const LINK_DEPTH = 3
// Tope de entradas por directorio al buscar enlaces; un directorio mayor cuenta como que tiene uno.
const MAX_ENTRIES = 5000
const MAX_LISTED = 100_000
// Programas que mueven, borran o quitan permisos a lo que nombran (más `git mv/rm/clean/stash -u` y
// `find -delete/-exec`, ver `destroys`): sobre un ancestro de una cúpula o del registro, se los llevan.
const DESTROYERS = new Set(["mv", "rm", "rmdir", "unlink", "shred", "rename", "chmod", "chown", "chgrp", "chattr", "setfacl"])
// Programas que ejecutan otro programa con sus argumentos: lo que hagan no se ve, cuentan como destructivos.
const WRAPPERS = new Set(["env", "command", "builtin", "exec", "nice", "nohup", "timeout", "stdbuf", "time", "ionice",
  "setsid", "sudo", "doas", "xargs", "chronic", "unbuffer", "flock", "watch", "parallel", "strace", "ltrace", "nsenter",
  "unshare", "chroot", "fakeroot", "systemd-run", "busybox"])
// Sandboxes cuyo comando va tras `--` (las opciones de antes son monturas).
const SANDBOXES = new Set(["bwrap"])
// Intérpretes de shell cuyo `-c` es otra orden que se analiza como tal.
const SHELLS = new Set(["bash", "sh", "zsh", "dash", "ksh", "mksh"])
// Claves de una herramienta desconocida que pueden llevar una ruta.
const PATH_KEY = /path|file|dir|dest|target|source|^(src|from|to|old|new)$/i
// Profundidad máxima de órdenes anidadas (`sh -c`, `$(...)`, `eval`): más allá, no se analiza y pregunta.
const MAX_NESTING = 4
const DURATION = /^[0-9]+(\.[0-9]+)?[smhd]?$/
const GIT_VALUE_FLAGS = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace"])
const FIND_ACTIONS = new Set(["-delete", "-exec", "-execdir", "-ok", "-okdir"])
// Programas que el guard conoce: tras un envoltorio, uno que no esté aquí cuenta como que recorre lo que nombra.
// Linters y filtros habituales: no escriben salvo por redirección, así que `.` en ellos no es destructivo.
const KNOWN_PROGRAMS = new Set([...WRITERS, ...DESTROYERS, ...READ_ONLY, ...TRAVERSERS, "echo", "printf", "true", "false",
  "test", "cd", "pwd", "cargo", "npm", "make", "go", "pytest", "jq", "yq", "ruff", "eslint", "shellcheck", "sort", "uniq",
  "cut", "tr", "awk", "mypy", "tsc"])
// Intérpretes cuyo guion `-c`/`-e` se mira por las rutas literales entre comillas que nombra.
const INTERPRETERS = new Set(["python", "python3", "node", "perl", "ruby"])
const QUOTED = /'([^'\\]*)'|"([^"\\]*)"/g
const LEVELS: Record<string, number> = { N1: 1, N2: 2, "": 2, N3: 3, N4: 4, N4B: 4 }
// Espacio en blanco ASCII explícito, el mismo que el núcleo Python (los `\s` de JS y Python difieren).
const WS = " \t\n\r\x0b\x0c"
const WS_CLASS = "[ \\t\\n\\r\\x0b\\x0c"

const isStr = (v: unknown): v is string => typeof v === "string"
const levelName = (n: number) => `N${n}`

function stripWs(s: string): string {
  let a = 0
  let b = s.length
  while (a < b && WS.includes(s[a])) a++
  while (b > a && WS.includes(s[b - 1])) b--
  return s.slice(a, b)
}

export function parseLevel(s: string): number | null {
  return LEVELS[stripWs(s).toUpperCase()] ?? null
}

function toolPermission(tool: string): string {
  const t = (tool || "").toLowerCase()
  return t === "ls" ? "list" : t
}

// ── Rutas ─────────────────────────────────────────────────────────────────────

type Split = [boolean, string[]]

function splitPath(p: string): Split {
  return [p.startsWith("/"), p.split("/").filter((c) => c !== "" && c !== ".")]
}

function joinParts(absolute: boolean, parts: string[]): string {
  return (absolute ? "/" : "") + parts.join("/")
}

function join(base: string, raw: string): string {
  if (raw.startsWith("/")) return raw
  return base ? base.replace(/\/+$/, "") + "/" + raw : raw
}

function prefixOf(a: string[], b: string[]): boolean {
  return a.length >= b.length && b.every((x, i) => a[i] === x)
}

function under(path: string, root: string): boolean {
  const [pa, pp] = splitPath(path)
  const [ra, rp] = splitPath(root)
  return pa === ra && prefixOf(pp, rp)
}

function isLink(p: string): boolean {
  try {
    return p !== "" && lstatSync(p).isSymbolicLink()
  } catch {
    return false
  }
}

function realPath(p: string, depth = 40): string | null {
  if (depth === 0) return null
  const [absolute, parts] = splitPath(p)
  let curAbs = absolute
  let cur: string[] = []
  for (const c of parts) {
    if (c === "..") {
      cur.pop()
      continue
    }
    cur.push(c)
    const here = joinParts(curAbs, cur)
    if (isLink(here)) {
      let target: string
      try {
        target = readlinkSync(here, "utf-8")
      } catch {
        return null
      }
      const joined = target.startsWith("/") ? target : join(joinParts(curAbs, cur.slice(0, -1)), target)
      const resolved = realPath(joined, depth - 1)
      if (resolved === null) return null
      ;[curAbs, cur] = splitPath(resolved)
    }
  }
  return joinParts(curAbs, cur)
}

function touches(root: string, project: string, raw: string, recursive: boolean): boolean {
  let a = realPath(join(project, raw))
  let r = realPath(root)
  if (a === null || r === null) return true
  a = a.toLowerCase()
  r = r.toLowerCase()
  return under(a, r) || (recursive && under(r, a))
}

function lexical(p: string): string {
  const [absolute, parts] = splitPath(p)
  const out: string[] = []
  for (const c of parts) {
    if (c === "..") out.pop()
    else out.push(c)
  }
  return joinParts(absolute, out)
}

function canonical(p: string): string | null {
  if (!p) return null
  try {
    return realpathSync(p)
  } catch {
    return null
  }
}

function resolvePath(p: string): string {
  p = lexical(p)
  const [absolute, parts] = splitPath(p)
  for (let i = parts.length; i >= 0; i--) {
    const c = canonical(joinParts(absolute, parts.slice(0, i)))
    if (c !== null) {
      const rest = parts.slice(i)
      return rest.length === 0 ? c : c.replace(/\/+$/, "") + "/" + rest.join("/")
    }
  }
  return p
}

function fileName(p: string): string {
  const parts = splitPath(p)[1]
  return parts.length > 0 && parts[parts.length - 1] !== ".." ? parts[parts.length - 1] : ""
}

function stripPrefix(p: string, base: string): string | null {
  const [pa, pp] = splitPath(p)
  const [ba, bp] = splitPath(base)
  if (pa !== ba || !prefixOf(pp, bp)) return null
  return pp.slice(bp.length).join("/")
}

function wildcard(pattern: string, text: string): boolean {
  let pi = 0
  let ti = 0
  let mark = 0
  let star: number | null = null
  while (ti < text.length) {
    if (pi < pattern.length && (pattern[pi] === "?" || pattern[pi] === text[ti])) {
      pi++
      ti++
    } else if (pi < pattern.length && pattern[pi] === "*") {
      star = pi
      mark = ti
      pi++
    } else if (star !== null) {
      pi = star + 1
      mark++
      ti = mark
    } else {
      return false
    }
  }
  return [...pattern.slice(pi)].every((c) => c === "*")
}

function listDir(d: string): string[] {
  try {
    return readdirSync(d).sort()
  } catch {
    return []
  }
}

/** Expansión de un comodín con tope; `null` si el tope la corta (quien llama lo trata como que alcanza). */
function expandGlob(project: string, pattern: string): string[] | null {
  let cur: string[]
  let rest: string
  if (pattern.startsWith("/")) {
    cur = ["/"]
    rest = pattern.slice(1)
  } else {
    cur = [project]
    rest = pattern
  }
  let budget = MAX_ENTRIES
  let listed = MAX_LISTED
  for (const seg of rest.split("/").filter((s) => s !== "" && s !== ".")) {
    const next: string[] = []
    for (const base of cur) {
      if (!seg.includes("*") && !seg.includes("?")) {
        next.push(join(base, seg))
        continue
      }
      const found = typedEntries(base, listed)
      if (found === null) return null
      for (const [name, regular] of found) {
        listed -= 1
        if (!regular) budget -= 1
        if ((!name.startsWith(".") || seg.startsWith(".")) && wildcard(seg, name)) next.push(join(base, name))
        if (budget <= 0 || listed <= 0) return null
      }
    }
    cur = next
  }
  return cur
}

function isDir(p: string): boolean {
  try {
    return lstatSync(p).isDirectory()
  } catch {
    return false
  }
}

/** `[nombre, es fichero normal]` de `d`, ordenado; `null` si tiene más de `limit` entradas o el listado se corta;
 * `[]` si no se puede abrir. */
function typedEntries(d: string, limit: number): [string, boolean][] | null {
  let dir
  try {
    dir = opendirSync(d)
  } catch {
    return []
  }
  const out: [string, boolean][] = []
  try {
    for (let e = dir.readSync(); e !== null; e = dir.readSync()) {
      if (out.length >= limit) return null
      out.push([e.name, e.isFile()])
    }
  } catch {
    return null
  } finally {
    dir.closeSync()
  }
  return out.sort((a, b) => (a[0] < b[0] ? -1 : 1))
}

/** Nombres de `d` que no son ficheros normales; `null` si se supera un tope o el listado se corta. */
function nonFiles(d: string): string[] | null {
  const found = typedEntries(d, MAX_LISTED)
  if (found === null) return null
  const out = found.filter(([, regular]) => !regular).map(([name]) => name)
  return out.length > MAX_ENTRIES ? null : out
}

/** Enlaces bajo `root` cuyo destino cae en `target`; `null` si un directorio supera los topes (cuenta como que hay). */
function symlinksInto(root: string, target: string, depth: number): string[] | null {
  const out: string[] = []
  const names = nonFiles(root)
  if (names === null) return null
  for (const name of names) {
    const p = join(root, name)
    if (isLink(p)) {
      const c = canonical(p)
      if (c !== null && under(c, target)) out.push(p)
    } else if (isDir(p) && depth > 1 && !name.startsWith(".")) {
      const inner = symlinksInto(p, target, depth - 1)
      if (inner === null) return null
      out.push(...inner)
    }
  }
  return out
}

const TOKEN_SPLIT = new RegExp(WS_CLASS + "'\"`;&|()<>=]+")
const COMPONENT_SPLIT = new RegExp(WS_CLASS + "/'\"`;&|()<>=:]+")
const LOWER_SPLIT = new RegExp(WS_CLASS + "/{},=@:]")

/** La orden menciona la cúpula: ruta, nombre como componente, enlace del workspace o comodín que la alcanza. */
function mentionsDome(root: string, project: string, command: string): boolean {
  const ws = resolvePath(project)
  const rd = resolvePath(root)
  const rel = stripPrefix(root, project) || null
  const tokens = command.split(TOKEN_SPLIT).filter((t) => t)
  const components = command.split(COMPONENT_SPLIT).filter((t) => t)
  const name = fileName(rd)
  if (command.includes(root) || command.includes(rd) || (name && components.includes(name))) return true
  if (rel !== null && command.includes(rel)) return true
  const links = symlinksInto(ws, rd, 2)
  if (links === null) return true
  for (const link of links) {
    const r = stripPrefix(link, ws)
    if (r !== null && command.includes(r)) return true
  }
  for (const t of tokens) {
    if (t.includes("*") || t.includes("?")) {
      const matches = expandGlob(project, t)
      if (matches === null || matches.some((m) => under(resolvePath(m), rd))) return true
    }
  }
  return false
}

// ── Análisis léxico de la orden (subconjunto de bash, como shell.rs) ─────────

type Part = [kind: "lit" | "var" | "sub" | "proc" | "dyn", text: string, quoted: boolean]
type Word = Part[]
interface Redir {
  kind: string
  target: Word
  body: string | null
  subs: string[]
}
export interface Cmd {
  assigns: [string, Word][]
  words: Word[]
  redirs: Redir[]
  control: boolean
}
type Tok = ["word", Word] | ["redir", Redir] | ["break"] | ["pipe"]

const MAX_LEN = 32 * 1024
const MAX_CMDS = 2000
const RESERVED = new Set(["if", "then", "else", "elif", "fi", "while", "until", "do", "done", "esac", "{", "}", "!", "function"])
const CONTROL = new Set(["for", "case", "select"])

export class ShellParseError extends Error {}

const validName = (s: string) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(s)
const isDigit = (ch: string | null) => ch !== null && ch >= "0" && ch <= "9"
const isAsciiAlpha = (ch: string) => /^[A-Za-z]$/.test(ch)
const isAsciiAlnum = (ch: string) => /^[A-Za-z0-9]$/.test(ch)

function literal(word: Word): string | null {
  let out = ""
  for (const [kind, text] of word) {
    if (kind !== "lit") return null
    out += text
  }
  return out
}

function pushLit(parts: Word, ch: string, quoted: boolean): void {
  const last = parts[parts.length - 1]
  if (last && last[0] === "lit" && last[2] === quoted) last[1] += ch
  else parts.push(["lit", ch, quoted])
}

function ensureQuoted(parts: Word): void {
  const last = parts[parts.length - 1]
  if (!(last && last[0] === "lit" && last[2])) parts.push(["lit", "", true])
}

function readBalanced(c: string, i: number, op: string, cl: string): [string, number] | null {
  const start = i
  let depth = 1
  while (i < c.length) {
    const ch = c[i]
    if (ch === "\\") {
      i++
    } else if (ch === "'") {
      i++
      while (i < c.length && c[i] !== "'") i++
    } else if (ch === '"') {
      i++
      while (i < c.length && c[i] !== '"') {
        if (c[i] === "\\") i++
        i++
      }
    } else if (ch === op) {
      depth++
    } else if (ch === cl) {
      depth--
      if (depth === 0) return [c.slice(start, i), i + 1]
    }
    i++
  }
  return null
}

function extractSubs(text: string): string[] {
  const out: string[] = []
  let i = 0
  while (i < text.length) {
    if (text[i] === "\\") {
      i += 2
      continue
    }
    if (text[i] === "$" && text[i + 1] === "(") {
      i += 2
      const r = readBalanced(text, i, "(", ")")
      if (r !== null) {
        out.push(r[0])
        i = r[1]
        continue
      }
    } else if (text[i] === "`") {
      let j = i + 1
      while (j < text.length && text[j] !== "`") j++
      if (j < text.length) {
        out.push(text.slice(i + 1, j))
        i = j
      }
    }
    i++
  }
  return out
}

interface PendingDoc {
  tok: number
  delim: string
  strip: boolean
  quoted: boolean
}

class Lexer {
  i = 0
  readonly c: string
  constructor(c: string) {
    this.c = c
  }

  peek(n = 0): string | null {
    const j = this.i + n
    return j < this.c.length ? this.c[j] : null
  }

  tokens(): Tok[] {
    const out: Tok[] = []
    const pending: PendingDoc[] = []
    let ch: string | null
    while ((ch = this.peek()) !== null) {
      if (ch === " " || ch === "\t") {
        this.i++
      } else if (ch === "\\" && this.peek(1) === "\n") {
        this.i += 2
      } else if (ch === "\n") {
        this.i++
        out.push(["break"])
        this.readHeredocs(pending, out)
      } else if (ch === "#") {
        while (this.peek() !== null && this.peek() !== "\n") this.i++
      } else if (";()".includes(ch)) {
        this.i++
        out.push(["break"])
      } else if (ch === "&") {
        if (this.peek(1) === ">") {
          this.i++
          this.redirect(out, pending, true)
        } else if (this.peek(1) === "&") {
          this.i += 2
          out.push(["break"])
        } else {
          this.i++
          out.push(["break"])
        }
      } else if (ch === "|") {
        this.i++
        if (this.peek() === "|") {
          this.i++
          out.push(["break"])
        } else if (this.peek() === "&") {
          this.i++
          out.push(["pipe"])
        } else {
          out.push(["pipe"])
        }
      } else if ((ch === "<" || ch === ">") && this.peek(1) !== "(") {
        this.redirect(out, pending, false)
      } else if (isDigit(ch) && this.digitsThenRedirect()) {
        while (isDigit(this.peek())) this.i++
        this.redirect(out, pending, false)
      } else {
        out.push(["word", this.word()])
      }
    }
    for (const p of pending) (out[p.tok] as ["redir", Redir])[1].body = ""
    return out
  }

  digitsThenRedirect(): boolean {
    let j = this.i
    while (j < this.c.length && isDigit(this.c[j])) j++
    return j < this.c.length && (this.c[j] === "<" || this.c[j] === ">") && this.c[j + 1] !== "("
  }

  redirect(out: Tok[], pending: PendingDoc[], amp: boolean): void {
    const op = this.peek() ?? ">"
    this.i++
    let kind = op === "<" ? "in" : "out"
    let heredoc: boolean | null = null
    let maybeDup = false
    const nxt = this.peek()
    if (op === "<") {
      if (nxt === "<") {
        this.i++
        if (this.peek() === "<") {
          this.i++
          kind = "herestring"
        } else {
          kind = "heredoc"
          const strip = this.peek() === "-"
          if (strip) this.i++
          heredoc = strip
        }
      } else if (nxt === "&") {
        this.i++
        maybeDup = true
      } else if (nxt === ">") {
        this.i++
      }
    } else if (nxt === ">") {
      this.i++
      kind = "append"
    } else if (nxt === "&" && !amp) {
      this.i++
      maybeDup = true
    } else if (nxt === "|") {
      this.i++
    }
    while (this.peek() === " " || this.peek() === "\t") this.i++
    const at = this.peek()
    const target: Word = at === null || "\n;&|()".includes(at) ? [] : this.word()
    if (maybeDup) {
      const t = literal(target) ?? ""
      if (t === "-" || (t !== "" && [...t].every((c) => isDigit(c)))) kind = "dup"
    }
    const redir: Redir = { kind, target, body: null, subs: [] }
    if (heredoc !== null) {
      const quoted = target.some(([k, , q]) => k === "lit" && q)
      const delim = target.filter(([k]) => k === "lit").map(([, t]) => t).join("")
      pending.push({ tok: out.length, delim, strip: heredoc, quoted })
    }
    out.push(["redir", redir])
  }

  readHeredocs(pending: PendingDoc[], out: Tok[]): void {
    for (const p of pending) {
      let body = ""
      while (this.i < this.c.length) {
        const start = this.i
        while (this.peek() !== null && this.peek() !== "\n") this.i++
        const line = this.c.slice(start, this.i)
        if (this.peek() === "\n") this.i++
        const cmp = p.strip ? line.replace(/^\t+/, "") : line
        if (cmp === p.delim) break
        body += (p.strip ? cmp : line) + "\n"
      }
      const r = (out[p.tok] as ["redir", Redir])[1]
      r.subs = p.quoted ? [] : extractSubs(body)
      r.body = body
    }
    pending.length = 0
  }

  word(): Word {
    const parts: Word = []
    const start = this.i
    let ch: string | null
    while ((ch = this.peek()) !== null) {
      if (" \t\n;&|()".includes(ch)) break
      if (ch === "<" || ch === ">") {
        if (this.peek(1) !== "(") break
        this.i += 2
        const r = readBalanced(this.c, this.i, "(", ")")
        if (r === null) throw new ShellParseError("sustitución de proceso sin cerrar")
        parts.push(["proc", r[0], false])
        this.i = r[1]
      } else if (ch === "\\") {
        this.i++
        const nxt = this.peek()
        if (nxt === null) {
          pushLit(parts, "\\", true)
        } else if (nxt === "\n") {
          this.i++
        } else {
          this.i++
          pushLit(parts, nxt, true)
        }
      } else if (ch === "'") {
        this.i++
        ensureQuoted(parts)
        for (;;) {
          const nxt = this.peek()
          if (nxt === null) throw new ShellParseError("comilla simple sin cerrar")
          this.i++
          if (nxt === "'") break
          pushLit(parts, nxt, true)
        }
      } else if (ch === '"') {
        this.i++
        this.doubleQuoted(parts)
      } else if (ch === "$") {
        this.dollar(parts, false)
      } else if (ch === "`") {
        this.backtick(parts, false)
      } else if (ch === "~" && (this.i === start || assignmentPrefix(parts))) {
        this.i++
        const nxt = this.peek()
        if (nxt === null || "/ \t\n;&|)".includes(nxt)) parts.push(["var", "HOME", false])
        else pushLit(parts, "~", false)
      } else {
        this.i++
        pushLit(parts, ch, false)
      }
    }
    return parts
  }

  doubleQuoted(parts: Word): void {
    ensureQuoted(parts)
    for (;;) {
      const ch = this.peek()
      if (ch === null) throw new ShellParseError("comilla doble sin cerrar")
      if (ch === '"') {
        this.i++
        return
      }
      if (ch === "\\") {
        this.i++
        const nxt = this.peek()
        if (nxt === null) throw new ShellParseError("comilla doble sin cerrar")
        this.i++
        if (nxt === "\n") continue
        if ("$`\"\\".includes(nxt)) {
          pushLit(parts, nxt, true)
        } else {
          pushLit(parts, "\\", true)
          pushLit(parts, nxt, true)
        }
      } else if (ch === "$") {
        this.dollar(parts, true)
      } else if (ch === "`") {
        this.backtick(parts, true)
      } else {
        this.i++
        pushLit(parts, ch, true)
      }
    }
  }

  backtick(parts: Word, quoted: boolean): void {
    this.i++
    let script = ""
    for (;;) {
      const ch = this.peek()
      if (ch === null) throw new ShellParseError("comillas invertidas sin cerrar")
      if (ch === "`") {
        this.i++
        break
      }
      const nxt = this.peek(1)
      if (ch === "\\" && nxt !== null && "`\\$".includes(nxt)) {
        script += nxt
        this.i += 2
      } else {
        script += ch
        this.i++
      }
    }
    parts.push(["sub", script, quoted])
  }

  dollar(parts: Word, quoted: boolean): void {
    const nxt = this.peek(1)
    if (nxt === "(") {
      const arithmetic = this.peek(2) === "("
      this.i += 2
      const r = readBalanced(this.c, this.i, "(", ")")
      if (r === null) throw new ShellParseError("sustitución sin cerrar")
      const inner = r[0]
      this.i = r[1]
      if (arithmetic) {
        parts.push(["dyn", "", quoted])
        for (const s of extractSubs(inner)) parts.push(["sub", s, quoted])
      } else {
        parts.push(["sub", inner, quoted])
      }
    } else if (nxt === "{") {
      this.i += 2
      const r = readBalanced(this.c, this.i, "{", "}")
      if (r === null) throw new ShellParseError("expansión ${ sin cerrar")
      const inner = r[0]
      this.i = r[1]
      if (validName(inner)) {
        parts.push(["var", inner, quoted])
      } else {
        parts.push(["dyn", "", quoted])
        for (const s of extractSubs(inner)) parts.push(["sub", s, quoted])
      }
    } else if (nxt !== null && (nxt === "_" || isAsciiAlpha(nxt))) {
      this.i++
      let name = ""
      let ch: string | null
      while ((ch = this.peek()) !== null && (ch === "_" || isAsciiAlnum(ch))) {
        name += ch
        this.i++
      }
      parts.push(["var", name, quoted])
    } else if (nxt !== null && (isDigit(nxt) || "@*#?$!-".includes(nxt))) {
      this.i += 2
      parts.push(["dyn", "", quoted])
    } else if (nxt === "'" && !quoted) {
      this.i += 2
      ensureQuoted(parts)
      this.ansiC(parts)
    } else if (nxt === '"' && !quoted) {
      this.i += 2
      this.doubleQuoted(parts)
    } else {
      this.i++
      pushLit(parts, "$", quoted)
    }
  }

  ansiC(parts: Word): void {
    const simple: Record<string, string> = { n: "\n", t: "\t", r: "\r", a: "\x07", b: "\x08", e: "\x1b", E: "\x1b", f: "\x0c", v: "\x0b" }
    const widths: Record<string, number> = { x: 2, u: 4, U: 8 }
    for (;;) {
      const ch = this.peek()
      if (ch === null) throw new ShellParseError("comilla $' sin cerrar")
      this.i++
      if (ch === "'") return
      if (ch !== "\\") {
        pushLit(parts, ch, true)
        continue
      }
      const e = this.peek()
      if (e === null) throw new ShellParseError("comilla $' sin cerrar")
      this.i++
      let out: string
      if (e in simple) {
        out = simple[e]
      } else if (e in widths) {
        out = this.numeric(16, widths[e]) ?? e
      } else if ("01234567".includes(e)) {
        this.i--
        out = this.numeric(8, 3) ?? "0"
      } else {
        out = e
      }
      pushLit(parts, out, true)
    }
  }

  numeric(radix: number, maximum: number): string | null {
    const digits = "0123456789abcdef".slice(0, radix)
    let v = 0
    let n = 0
    while (n < maximum) {
      const ch = this.peek()
      if (ch === null || !/^[\x00-\x7f]$/.test(ch) || !digits.includes(ch.toLowerCase())) break
      v = v * radix + digits.indexOf(ch.toLowerCase())
      this.i++
      n++
    }
    if (n === 0 || v > 0x10ffff || (v >= 0xd800 && v <= 0xdfff)) return null
    return String.fromCodePoint(v)
  }
}

function assignmentPrefix(parts: Word): boolean {
  return parts.length === 1 && parts[0][0] === "lit" && !parts[0][2] && parts[0][1].endsWith("=") &&
    validName(parts[0][1].slice(0, -1))
}

function splitAssignment(word: Word): [string, Word] | null {
  if (word.length === 0 || word[0][0] !== "lit" || word[0][2]) return null
  const text = word[0][1]
  const eq = text.indexOf("=")
  if (eq < 0) return null
  let name = text.slice(0, eq)
  if (name.endsWith("+")) name = name.slice(0, -1)
  if (!validName(name)) return null
  const parts: Word = eq + 1 < text.length ? [["lit", text.slice(eq + 1), false]] : []
  return [name, [...parts, ...word.slice(1)]]
}

const newCmd = (): Cmd => ({ assigns: [], words: [], redirs: [], control: false })

export function parseShell(src: string): Cmd[] {
  if (Buffer.byteLength(src, "utf8") > MAX_LEN) {
    throw new ShellParseError("orden demasiado larga")
  }
  const cmds: Cmd[] = []
  let cur = newCmd()
  let started = false
  for (const tok of new Lexer(src).tokens()) {
    if (tok[0] === "word") {
      const w = tok[1]
      const unq = w.length === 1 && w[0][0] === "lit" && !w[0][2] ? w[0][1] : null
      if (cur.control) {
        cur.words.push(w)
      } else if (cur.words.length === 0) {
        if (cur.assigns.length === 0 && unq !== null && RESERVED.has(unq)) continue
        if (cur.assigns.length === 0 && unq !== null && CONTROL.has(unq)) {
          cur.control = started = true
          continue
        }
        const a = splitAssignment(w)
        if (a !== null) cur.assigns.push(a)
        else cur.words.push(w)
      } else {
        cur.words.push(w)
      }
      started = true
    } else if (tok[0] === "redir") {
      cur.redirs.push(tok[1])
      started = true
    } else if (started) {
      cmds.push(cur)
      cur = newCmd()
      started = false
      if (cmds.length > MAX_CMDS) throw new ShellParseError("demasiados comandos")
    }
  }
  if (started) cmds.push(cur)
  return cmds
}

// ── Decisión ──────────────────────────────────────────────────────────────────

interface Dome {
  id: string
  root: string
  level: number
}
type Registry = { domes: Dome[]; files: string[]; default?: string } | { error: string }
interface Ctx {
  cloud: boolean
  /** SE-436 §5: el servidor de cúpulas está declarado local (`SAVIA_VAULTS_CLIENT=local`). */
  serverLocal?: boolean
  attached: string[]
  granted: string[]
  /** SE-462 S1: cúpulas N2+ que las lecturas de la llamada tocan. */
  marks?: Dome[]
}

function wordText(word: Word): string {
  return word.map(([kind, text]) => (kind === "lit" || kind === "sub" || kind === "proc" ? text : kind === "var" ? "$" + text : "$")).join("")
}

function unquoted(script: Cmd[]): string {
  return script.map((c) => [...c.words.map(wordText), ...c.redirs.map((r) => wordText(r.target))].join(" ")).join(" ; ")
}

const litOrDollar = (w: Word) => literal(w) ?? "$"
const baseName = (prog: string) => prog.slice(prog.lastIndexOf("/") + 1)
const outputs = (c: Cmd) => c.redirs.some((r) => (r.kind === "out" || r.kind === "append") && literal(r.target) !== "/dev/null")

function writes(script: Cmd[]): boolean {
  return script.some((c) => {
    const prog = c.words.length > 0 ? literal(c.words[0]) : null
    const dynamic = c.words.some((w) => literal(w) === null)
    return outputs(c) || dynamic || prog === null || WRITERS.has(baseName(prog)) || WRAPPERS.has(baseName(prog))
  })
}

export function bashReadsOnly(script: Cmd[]): boolean {
  if (script.length === 0) return false
  return script.every((c) => {
    const isLiteral = c.words.every((w) => literal(w) !== null)
    const prog = (c.words.length > 0 ? literal(c.words[0]) : null) || ""
    return !c.control && c.assigns.length === 0 && isLiteral && !outputs(c) && READ_ONLY.has(baseName(prog))
  })
}

function isRecursive(prog: string, flags: string[]): boolean {
  const short = (ch: string) => flags.some((f) => !f.startsWith("--") && f.includes(ch))
  if (["rg", "find", "tree", "du", "tar", "rsync", "cpio", "7z"].includes(prog)) return true
  if (prog === "grep") return short("r") || short("R") || flags.some((f) => f.startsWith("--recursive"))
  if (prog === "zip" || prog === "scp") return short("r") || short("R")
  if (prog === "ls") return short("R")
  if (prog === "cp") {
    return short("R") || short("r") || short("a") || flags.some((f) => f === "--archive" || f.startsWith("--recursive"))
  }
  return false
}

/**
 * El programa que ejecuta un envoltorio (`timeout 5 grep`, `env LANG=C cat`, `nice -n 5 mv`): se quitan el
 * envoltorio, sus opciones, asignaciones y duraciones. Lo que quede puede no ser un programa (el valor de una
 * opción con argumento): entonces cuenta como desconocido.
 */
function unwrap(words: string[]): string[] {
  while (words.length > 0 && WRAPPERS.has(baseName(words[0]))) {
    words = words.slice(1)
    while (words.length > 0 && (words[0].startsWith("-") || words[0].includes("=") || DURATION.test(words[0]))) words = words.slice(1)
  }
  return words
}

function traversalReaches(script: Cmd[], project: string, root: string): boolean {
  for (const c of script) {
    const words = unwrap(c.words.map(litOrDollar))
    if (words.length === 0) continue
    const prog = baseName(words[0])
    // Un programa que no se conoce (o que queda tras un envoltorio que no se sabe leer) recorre lo que nombre
    // cualquiera de sus palabras; uno conocido que no recorre, no.
    const wrapped = !KNOWN_PROGRAMS.has(prog)
    if (!wrapped && !TRAVERSERS.has(prog)) continue
    if (!wrapped && !isRecursive(prog, words.slice(1).filter((w) => w.startsWith("-") && [...w].length > 1))) continue
    const args = words.slice(1).filter((w) => !w.startsWith("-"))
    if ((prog === "grep" || prog === "rg") && args.length > 0) args.shift()
    if (wrapped) {
      // `.`, `..` o `/` como argumento de un desconocido (las monturas de un sandbox) no cuentan: si no, toda
      // orden envuelta por bwrap «recorrería» el disco entero.
      if (args.some((a) => a !== "$" && touches(root, project, a, true) && !containsBase(project, a))) return true
      continue
    }
    if (args.length === 0) {
      if (touches(root, project, ".", true)) return true
    } else if (args.some((a) => a === "$" || touches(root, project, a, true))) {
      return true
    }
  }
  return false
}

function readVerdict(ctx: Ctx, touched: Dome[]): DomeVerdict {
  if (!ctx.cloud) return { decision: "pass", reason: "" }
  for (const d of touched) {
    if (d.level >= 3) return { decision: "deny", reason: `la cúpula «${d.id}» es ${levelName(d.level)}: ${CLOUD_DENIED}` }
  }
  for (const d of touched) {
    if (d.level >= 2 && !ctx.attached.includes(d.id) && !ctx.granted.includes(d.id)) {
      return {
        decision: "ask",
        reason: `la cúpula «${d.id}» es ${levelName(d.level)} y no está adjunta: su contenido saldría al proveedor de nube`,
      }
    }
  }
  return { decision: "pass", reason: "" }
}

/**
 * Directorio de trabajo efectivo de una orden de bash y si difiere del proyecto (ronda 7 de dome_guard.rs).
 * `null` = no se sabe dónde corre: la llamada no es un objeto, lleva una clave fuera del esquema de bash de los
 * dos motores (podría fijar el directorio) o un `workdir` que no es texto.
 */
function effectiveCwd(project: string, input: unknown): [string, boolean] | null {
  if (!input || typeof input !== "object" || Array.isArray(input)) return null
  const obj = input as Record<string, unknown>
  if (Object.keys(obj).some((k) => !BASH_KEYS.has(k))) return null
  const v = obj.workdir
  if (v === undefined || v === null) return [project, false]
  if (!isStr(v) || !v) return null
  const base = join(project, v)
  return [base, realPath(base) !== realPath(project)]
}

/** Subcomando de git y sus argumentos, saltando las opciones globales (`git -C dir rm`). */
function gitSubcommand(words: string[]): [string, string[]] {
  let rest = words.slice(1)
  while (rest.length > 0 && rest[0].startsWith("-")) rest = rest.slice(GIT_VALUE_FLAGS.has(rest[0]) ? 2 : 1)
  return rest.length > 0 ? [rest[0], rest.slice(1)] : ["", []]
}

/** `git clean` (sin -n) y `git stash -u/--all` borran lo no versionado del árbol, registro local incluido. */
function wipesTree(c: Cmd): boolean {
  const words = c.words.map(litOrDollar)
  if (words.length === 0 || baseName(words[0]) !== "git") return false
  const [sub, args] = gitSubcommand(words)
  if (sub === "clean") {
    return !args.some((a) => a === "-n" || a === "--dry-run" || (a.startsWith("-") && !a.startsWith("--") && a.includes("n")))
  }
  return sub === "stash" && args.some((a) => ["-u", "-a", "--all", "--include-untracked"].includes(a))
}

/** El comando mueve, borra o cambia permisos de lo que nombra, o ejecuta otro programa que podría hacerlo. */
function destroys(c: Cmd): boolean {
  const words = c.words.map(litOrDollar)
  if (words.length === 0) return false
  const prog = baseName(words[0])
  if (DESTROYERS.has(prog) || WRAPPERS.has(prog) || !KNOWN_PROGRAMS.has(prog)) return true
  if (prog === "git") return ["rm", "mv"].includes(gitSubcommand(words)[0]) || wipesTree(c)
  return prog === "find" && words.slice(1).some((w) => FIND_ACTIONS.has(w))
}

/**
 * Los comandos de la orden más los de sus órdenes anidadas: `$(...)`, `<(...)`, here-documents sin comillas,
 * el `-c` de un shell y `eval`. Una anidada que no se puede analizar es un ShellParseError.
 */
function flatten(script: Cmd[], depth = 0): Cmd[] {
  if (depth > MAX_NESTING) throw new ShellParseError("demasiado anidada")
  const out: Cmd[] = []
  for (const c of script) {
    const allWords = c.words.map(litOrDollar)
    if (allWords.length > 0 && SANDBOXES.has(baseName(allWords[0])) && allWords.includes("--")) {
      // Las opciones de un sandbox son monturas, no rutas que toque: cuenta lo que ejecuta tras `--`.
      const i = allWords.indexOf("--")
      out.push(...flatten([{ assigns: [], words: c.words.slice(i + 1), redirs: c.redirs, control: false }], depth + 1))
      continue
    }
    out.push(c)
    const inner: string[] = []
    for (const w of [...c.words, ...c.redirs.map((r) => r.target), ...c.assigns.map((a) => a[1])]) {
      for (const [kind, text] of w) if (kind === "sub" || kind === "proc") inner.push(text)
    }
    for (const r of c.redirs) inner.push(...r.subs)
    const words = unwrap(allWords)
    const prog = words.length > 0 ? baseName(words[0]) : ""
    if (SHELLS.has(prog)) {
      for (let i = 1; i < words.length - 1; i++) {
        const w = words[i]
        if (w.startsWith("-") && !w.startsWith("--") && w.includes("c")) {
          inner.push(words[i + 1])
          break
        }
      }
    }
    if (prog === "eval") inner.push(words.slice(1).join(" "))
    for (const text of inner) out.push(...flatten(parseShell(text), depth + 1))
  }
  return out
}

/** Un nivel de llaves con comas (`{vaults,src}`), como haría el shell. */
function expandBraces(word: string): string[] {
  const m = /\{([^{}]*,[^{}]*)\}/.exec(word)
  if (!m) return [word]
  return m[1].split(",").map((alt) => word.slice(0, m.index) + alt + word.slice(m.index + m[0].length))
}

/** Rutas que puede nombrar una palabra: ella, lo que va tras `=` o `@`, y sus llaves expandidas. */
function candidates(word: string): string[] {
  const out = [word]
  if (word.includes("=")) out.push(word.slice(word.indexOf("=") + 1))
  if (word.includes("@")) out.push(word.slice(word.indexOf("@") + 1))
  return out.flatMap(expandBraces).filter((x) => x && !x.startsWith("-"))
}

/** La palabra es el directorio de trabajo o un ancestro suyo (`.`, `..`, `/`). */
function containsBase(base: string, cand: string): boolean {
  const a = realPath(join(base, cand))
  const b = realPath(base)
  return a === null || b === null || under(b.toLowerCase(), a.toLowerCase())
}

/** Componentes (en minúsculas) de la ruta de la cúpula desde el directorio de trabajo. */
function chainOf(target: string, base: string): string[] {
  const rt = resolvePath(target)
  const rel = stripPrefix(rt, resolvePath(base))
  return (rel ? rel.split("/") : splitPath(rt)[1]).filter((c) => c).map((c) => c.toLowerCase())
}

/** Alguna parte de la orden cambia de directorio, así que las rutas relativas no se resuelven bien. */
function changesDir(cmds: Cmd[]): boolean {
  return cmds.some((c) => c.words.map(litOrDollar).some((w) =>
    w === "cd" || w === "pushd" || w === "popd" || w === "-C" || w.startsWith("--chdir") || w.startsWith("--directory")))
}

/** Literales entre comillas del guion `-c`/`-e` de un intérprete (tras un envoltorio, también). */
function scriptLiterals(c: Cmd): string[] {
  const words = unwrap(c.words.map(litOrDollar))
  if (words.length === 0 || !INTERPRETERS.has(baseName(words[0]))) return []
  for (let i = 1; i < words.length - 1; i++) {
    const w = words[i]
    if (w === "-c" || w === "-e" || w === "-E" || (w.startsWith("-") && !w.startsWith("--") && "ce".includes(w[w.length - 1]))) {
      return [...words[i + 1].matchAll(QUOTED)].map((m) => m[1] || m[2]).filter((q) => q)
    }
  }
  return []
}

/**
 * Un comando que no es de solo lectura alcanza la cúpula (o el registro) o un ancestro suyo con cualquiera de
 * sus palabras. Falla cerrado: no depende de qué programa sea, salvo para aflojar `.`/`..` en los que no
 * destruyen (`git add .`). Una palabra dinámica o un comodín en uno que destruye, pregunta.
 */
function writesReach(cmds: Cmd[], base: string, target: string): boolean {
  const moved = changesDir(cmds)
  const chain = moved ? chainOf(target, base) : []
  const pipedAny = cmds.some((c) => c.words.length > 0 && baseName(litOrDollar(c.words[0])) === "xargs")
  for (const c of cmds) {
    const first = c.words.length > 0 ? litOrDollar(c.words[0]) : ""
    if (bashReadsOnly([c]) || first === "cd" || first === "pushd" || first === "popd") continue
    const destructive = destroys(c) || pipedAny
    if (wipesTree(c) && touches(target, base, ".", true)) return true
    // El guion de un intérprete (`python3 -c "shutil.move('vaults', x)"`): sus literales entre comillas cuentan
    // como palabras del comando (con la regla de los que no destruyen: `.` no cuenta).
    const words = [...c.words.slice(1), ...c.redirs.filter((r) => r.kind === "out" || r.kind === "append").map((r) => r.target),
      ...c.assigns.map((a) => a[1]), ...scriptLiterals(c).map((q): Word => [["lit", q, true]])]
    for (const w of words) {
      const lit = literal(w)
      if (lit === null) {
        if (destructive) return true
        continue
      }
      for (const cand of candidates(lit)) {
        if ([..."*?["].some((ch) => cand.includes(ch))) {
          const matches = expandGlob(base, cand)
          if (matches === null || matches.some((m) => touches(target, base, m, true))) return true
          continue
        }
        if (touches(target, base, cand, true) && (destructive || !containsBase(base, cand))) return true
        if (moved && chain.includes(fileName(cand).toLowerCase())) return true
      }
    }
  }
  return false
}

function decideBash(domes: Dome[], files: string[], project: string, ctx: Ctx, rawInput: unknown, cwdKnown = true): DomeVerdict {
  // El directorio de trabajo decide contra qué se resuelven las rutas de la orden.
  const cwd = cwdKnown ? effectiveCwd(project, rawInput) : null
  if (cwd !== null) return analyseBash(domes, files, project, ctx, rawInput as Record<string, unknown>, cwd[0], cwd[1])
  // Sin saber dónde corre no se sabe qué lee ni qué escribe, y cualquier cúpula podría ser su directorio de
  // trabajo (ronda 9 de dome_guard.rs). Veredicto cerrado y de coste constante: deny si la sesión es de nube y
  // hay alguna cúpula N3 o superior (la política de N3 en nube no se rebaja por una clave que el modelo
  // controla); ask en el resto. Nunca pass.
  const v = readVerdict(ctx, domes.filter((d) => d.level >= 3))
  if (v.decision === "deny") return v
  // Puede leer cualquiera: constancia conservadora de todas las N2+ (revisión de la PR #1611).
  markReads(ctx, domes)
  return { decision: "ask", reason: UNKNOWN_CWD_NOTICE }
}

/** Análisis de la orden con `base` como directorio de trabajo (`shifted`: distinto del proyecto). */
function analyseBash(domes: Dome[], files: string[], project: string, ctx: Ctx, input: Record<string, unknown>, base: string,
  shifted: boolean): DomeVerdict {
  if (input.command !== undefined && input.command !== null && !isStr(input.command)) return { decision: "ask", reason: PAYLOAD_NOTICE }
  const command = isStr(input.command) ? input.command : ""
  let script: Cmd[]
  try {
    script = parseShell(command)
  } catch (e) {
    if (e instanceof ShellParseError) return { decision: "ask", reason: `la orden de shell no se puede analizar: ${WRITE_NOTICE}` }
    throw e
  }
  let cmds: Cmd[]
  try {
    cmds = flatten(script)
  } catch (e) {
    if (e instanceof ShellParseError) return { decision: "ask", reason: `la orden de shell no se puede analizar: ${WRITE_NOTICE}` }
    throw e
  }
  const plain = unquoted(script)
  // Una concesión baja un `ask` a `pass`: el guion y su directorio se mencionen como se mencionen, preguntan.
  // Cualquier mención que no sea un lector o un test conocido pregunta, aunque no escriba ni ejecute (conservador, r1 P2-2).
  if ([command.toLowerCase(), plain.toLowerCase()].some((t) => GRANT_MENTIONS.some((m) => t.includes(m))) && !grantMentionIsRead(cmds)) {
    return { decision: "ask", reason: GRANT_NOTICE }
  }
  const lowerTokens = plain.toLowerCase().split(LOWER_SPLIT)
  const words = script.flatMap((c) => [...c.words, ...c.redirs.map((r) => r.target)]).map(litOrDollar)
  const pathlike = words.filter((w) => w.includes("/") && ![..."*?$"].some((ch) => w.includes(ch)))
  const readsOnly = bashReadsOnly(script)
  // Solo un lector conocido con rutas literales y limpias puede aflojar el nombre (ronda 4 de dome_guard.rs).
  const nameOnlyOk = shifted || pathlike.length === 0 || !readsOnly ||
    words.some((w) => [..."*?=@{}" + WS].some((ch) => w.includes(ch)))
  /** La orden nombra la cúpula o una ruta suya (el `direct` de dome_guard.rs). */
  const readsIt = (d: { root: string }) => {
    const name = fileName(d.root).toLowerCase()
    const named = (name !== "" && lowerTokens.includes(name)) || [command, plain].some((c) => mentionsDome(d.root, project, c))
    // Una ruta que cae en la cúpula la nombra, y un directorio de trabajo dentro de ella (el efectivo o el de
    // la sesión) hace que toda orden la toque.
    const byPath = pathlike.some((w) => touches(d.root, base, w, false)) || touches(d.root, base, ".", false)
    return (named && nameOnlyOk) || byPath
  }
  // Mover o borrar un ancestro se lleva la cúpula o el registro (y con él, todo el guard).
  const direct = (d: { root: string }) => readsIt(d) || (!readsOnly && writesReach(cmds, base, d.root))
  const directHit = domes.filter(direct)
  if (directHit.length > 0 && !readsOnly) {
    // Un programa que no es lector conocido (`base64`, `awk`, `cp`, `curl -F file=@`) puede leer igual: una N3
    // tocada en nube se rechaza como con un lector, no se rebaja a una pregunta (ronda 9 de dome_guard.rs).
    // Solo lo que la nombra o cae en ella: alcanzarla por un ancestro o una variable pregunta, como en Space.
    const readHit = directHit.filter(readsIt)
    const v = readVerdict(ctx, readHit)
    if (v.decision === "deny") return v
    // Una orden que además recorre una N3 hacia la nube se deniega: la pregunta de escritura no la afloja.
    const reached = domes.filter((d) => traversalReaches(cmds, base, d.root))
    if (reached.length > 0 && readVerdict(ctx, reached).decision === "deny") return readVerdict(ctx, reached)
    // Lo que nombra o cae en la cúpula puede leerla aunque el programa no sea un lector conocido (`cp`,
    // `base64`, `awk`): si la persona aprueba, el contenido sale; deja constancia (revisión de la PR #1611).
    markReads(ctx, readHit)
    return { decision: "ask", reason: writes(cmds) ? WRITE_NOTICE : UNKNOWN_NOTICE }
  }
  // Leer o listar el directorio de concesiones (`ls ~/.savia/dome-grants/`) no lo modifica: pasa (r1 P2-2).
  const grantRead = grantMentionIsRead(cmds)
  const fileHit = readsOnly ? undefined : files.find((f) => direct({ root: f }) && !(grantRead && f === protectedGrantsDir))
  if (fileHit !== undefined) return { decision: "ask", reason: fileNotice(fileHit) }
  const touched = [...directHit]
  for (const d of domes) {
    if (!touched.some((t) => t.id === d.id) && traversalReaches(cmds, base, d.root)) touched.push(d)
  }
  if (touched.length === 0) return { decision: "pass", reason: "" }
  markReads(ctx, touched)
  return readVerdict(ctx, touched)
}

export function patchPathsOf(text: string): string[] {
  return [...text.matchAll(/^\*\*\* (?:(?:Add|Update|Delete) File|Move to): (.+)$/gm)].map((m) => m[1].trim())
}

function searchRoot(project: string, permission: string, input: Record<string, unknown>): string | null {
  const keys = permission === "read" ? ["filePath", "file_path"] : ["path"]
  for (const k of keys) {
    const v = input[k]
    if (isStr(v) && v) return v
  }
  if (permission === "read") return null
  const pattern = input.pattern
  if (permission === "glob" && isStr(pattern) && !pattern.startsWith("/")) {
    const segs: string[] = []
    for (const s of pattern.split("/")) {
      if (!s || [..."*?[{"].some((ch) => s.includes(ch))) break
      segs.push(s)
    }
    if (segs.length > 0) return join(project, segs.join("/"))
  }
  return project
}

/** Una búsqueda recursiva desde `root` entra en la cúpula por un enlace que hay debajo. */
function reachesByLink(project: string, root: string, domeRoot: string): boolean {
  const links = symlinksInto(resolvePath(join(project, root)), resolvePath(domeRoot), LINK_DEPTH)
  return links === null || links.length > 0
}

/** Cadenas bajo claves de ruta, también anidadas en objetos y listas (hasta 8 niveles). */
function pathValues(value: unknown, depth = 0): string[] {
  const out: string[] = []
  if (depth > 8) return out
  if (Array.isArray(value)) {
    for (const v of value) out.push(...pathValues(v, depth + 1))
  } else if (value && typeof value === "object") {
    for (const [k, v] of Object.entries(value)) {
      if (isStr(v) && v && PATH_KEY.test(k)) out.push(v)
      else if (v && typeof v === "object") out.push(...pathValues(v, depth + 1))
    }
  }
  return out
}

/**
 * Herramienta que el guard no conoce (MCP, otras de edición): si alguna clave de ruta toca una cúpula, el
 * registro o un ancestro suyo, pregunta. Sin claves de ruta no decide nada.
 */
function decideUnknown(registry: Registry, project: string, input: Record<string, unknown>): DomeVerdict {
  const paths = pathValues(input)
  if (paths.length === 0) return { decision: "pass", reason: "" }
  if ("error" in registry) return { decision: "ask", reason: `registro de cúpulas ilegible (${registry.error}): ${WRITE_NOTICE}` }
  // Sin cúpulas solo queda la comprobación de `files` (registro y directorio de concesiones), como en Write (r9).
  if (paths.some((p) => registry.domes.some((d) => touches(d.root, project, p, true)))) return { decision: "ask", reason: UNKNOWN_TOOL_NOTICE }
  const fileHit = registry.files.find((f) => paths.some((p) => touches(f, project, p, true)))
  if (fileHit !== undefined) return { decision: "ask", reason: fileNotice(fileHit) }
  return { decision: "pass", reason: "" }
}

// ── Tools MCP de SaviaVaults (SE-436 §5) ─────────────────────────────────────
// «La regla vale igual para las lecturas por las tools MCP `vault_*`»: N3+ con proveedor de nube → deny. Nombres de
// Claude Code (`mcp__savia-vaults__vault_read`) y de OpenCode (`savia-vaults_vault_read`). La N2 por MCP no cambia
// aquí (pregunta con recibo: pendiente de decisión). `vault_rag` con «*» la resuelve el servidor, que con un cliente
// de nube excluye N3+ (`SAVIA_VAULTS_CLIENT`, projects/savia-vaults/src/security/egress.ts). Gemelo: dome_guard.py.
const VAULTS_TOOL = /^(?:mcp__)?savia[-_]vaults(?:__|_)(vault_[a-z0-9_]+)$/
// No devuelven contenido de notas: escrituras (las gobierna el permiso del servidor) y metadatos.
const VAULTS_NO_CONTENT = new Set(["vault_write", "vault_index", "vault_rag_sync", "vault_domes", "vault_rag_status"])
const VAULTS_DOME_KEYS = new Set(["vault", "dome", "domes"])
// Lecturas que, sin `vault`, leen la cúpula por defecto. Una tool `vault_*` que no esté aquí sin cúpula nombrada
// cuenta como todas.
const VAULTS_DEFAULT_READS = new Set(["vault_read", "vault_search", "vault_list", "vault_stats", "vault_diff", "vault_log",
  "vault_tags", "vault_introspect", "vault_graph", "vault_query", "vault_health", "vault_wikilink_health"])

function vaultsTool(permission: string): string | null {
  const m = VAULTS_TOOL.exec(permission)
  return m ? m[1] : null
}

/** Valores bajo las claves `vault`, `dome` o `domes`, también anidados (hasta 8 niveles). */
function domeValues(value: unknown, depth = 0): unknown[] {
  const out: unknown[] = []
  if (depth > 8) return out
  if (Array.isArray(value)) {
    for (const v of value) out.push(...domeValues(v, depth + 1))
  } else if (value && typeof value === "object") {
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (VAULTS_DOME_KEYS.has(k)) out.push(v)
      else if (v && typeof v === "object") out.push(...domeValues(v, depth + 1))
    }
  }
  return out
}

const isStrList = (v: unknown): v is string[] => Array.isArray(v) && v.every(isStr)

/** Cúpulas que lee la llamada. `null` = «*» de `vault_rag` (lo resuelve el servidor). Lo que no se entiende cuenta
 * como todas las cúpulas (falla cerrado). */
function vaultsTargets(registry: { domes: Dome[]; default?: string }, tool: string, rawInput: unknown): Dome[] | null {
  const domes = registry.domes
  if (!rawInput || typeof rawInput !== "object" || Array.isArray(rawInput)) return domes
  const input = rawInput as Record<string, unknown>
  const byId = new Map(domes.map((d) => [d.id, d] as [string, Dome]))
  const pick = (names: string[]) => names.filter((n) => byId.has(n)).map((n) => byId.get(n) as Dome)
  if (tool === "vault_rag") {
    const v = input.domes
    if (v === undefined || v === null || v === "*") return null
    return isStrList(v) ? pick(v) : domes
  }
  const values = domeValues(input)
  if (values.length === 0) {
    const def = registry.default
    return VAULTS_DEFAULT_READS.has(tool) && def !== undefined && byId.has(def) ? [byId.get(def) as Dome] : domes
  }
  const out: Dome[] = []
  for (const v of values) {
    const names = isStr(v) ? [v] : v
    if (!isStrList(names)) return domes
    out.push(...pick(names))
  }
  return out
}

function decideVaults(registry: Registry, tool: string, rawInput: unknown, ctx: Ctx): DomeVerdict {
  if ("error" in registry) return { decision: "ask", reason: `registro de cúpulas ilegible (${registry.error}): ${WRITE_NOTICE}` }
  if (registry.domes.length === 0 || !ctx.cloud) return { decision: "pass", reason: "" }
  const targets = vaultsTargets(registry, tool, rawInput)
  if (targets === null) {
    // El servidor actual nunca incluye N3+ en «*», pero el guard no ve qué versión corre: con el servidor declarado
    // local y una N3+ en el registro, deniega por si acaso (defensa en profundidad), sin afirmar lo que no sabe.
    if (ctx.serverLocal) {
      for (const d of registry.domes) {
        if (d.level >= 3) {
          return {
            decision: "deny",
            reason: `el servidor de cúpulas está declarado local (SAVIA_VAULTS_CLIENT=local) y la sesión es de nube: ` +
              `con «*» el guard no puede comprobar qué cúpulas lee el servidor, y la cúpula «${d.id}» es ` +
              `${levelName(d.level)}. Nombra las cúpulas que quieres leer`,
          }
        }
      }
    }
    return { decision: "pass", reason: "" }
  }
  for (const d of targets) {
    if (d.level >= 3) return { decision: "deny", reason: `la cúpula «${d.id}» es ${levelName(d.level)}: ${CLOUD_DENIED}` }
  }
  return { decision: "pass", reason: "" }
}

/** La orden menciona el guion de concesión o su directorio y no solo lo lee (gemela de `grant_mention_blocked`, Python).
 *  Una orden que no se puede analizar y lo menciona, pregunta. */
function grantMentionBlocked(command: string): boolean {
  let script: Cmd[]
  let cmds: Cmd[]
  try {
    script = parseShell(command)
    cmds = flatten(script)
  } catch (e) {
    if (e instanceof ShellParseError) return GRANT_MENTIONS.some((m) => command.toLowerCase().includes(m))
    throw e
  }
  const plain = unquoted(script)
  return [command.toLowerCase(), plain.toLowerCase()].some((t) => GRANT_MENTIONS.some((m) => t.includes(m))) && !grantMentionIsRead(cmds)
}

/** `cwdKnown`: el directorio de la llamada se conoce (en Claude Code, el `cwd` del payload es texto). */
// Una llamada sin herramienta se evalúa como cada una de ellas y gana la más estricta: quitar la herramienta
// nunca da un veredicto menos estricto (monotonía). La desconocida va primero: su motivo es el que vale.
const ANY_TOOL = ["", "edit", "bash", "read", "grep", "glob", "list"]

function decide(registry: Registry, project: string, tool: string, rawInput: unknown, ctx: Ctx, cwdKnown = true): DomeVerdict {
  if (!tool) return strictest(ANY_TOOL.map((t) => decideTool(registry, project, t, rawInput, ctx, cwdKnown)))
  return decideTool(registry, project, tool, rawInput, ctx, cwdKnown)
}

function decideTool(registry: Registry, project: string, tool: string, rawInput: unknown, ctx: Ctx, cwdKnown: boolean): DomeVerdict {
  const input = rawInput && typeof rawInput === "object" && !Array.isArray(rawInput) ? (rawInput as Record<string, unknown>) : {}
  const permission = toolPermission(tool)
  const vaults = vaultsTool(permission)
  if (vaults !== null && !VAULTS_NO_CONTENT.has(vaults)) return decideVaults(registry, vaults, rawInput, ctx)
  if (!(permission === "bash" || FILE_TOOLS.has(permission) || WRITE_TOOLS.has(permission))) return decideUnknown(registry, project, input)
  if ("error" in registry) return { decision: "ask", reason: `registro de cúpulas ilegible (${registry.error}): ${WRITE_NOTICE}` }
  const { domes, files } = registry
  if (domes.length === 0) {
    // Sin cúpulas no hay nada que proteger, salvo la concesión: una orden que ejecute o escriba el guion dejaría
    // una concesión que valdría cuando se registre la cúpula (r7).
    if (permission === "bash" && isStr(input.command) && grantMentionBlocked(input.command)) return { decision: "ask", reason: GRANT_NOTICE }
    // Las herramientas de fichero siguen la rama de escritura: sin cúpulas solo queda la comprobación de `files`
    // (registro y directorio de concesiones), la misma que con cúpulas (r8).
    if (!WRITE_TOOLS.has(permission)) return { decision: "pass", reason: "" }
  }
  if (WRITE_TOOLS.has(permission)) {
    const paths = WRITE_PATH_KEYS.map((k) => input[k]).filter(isStr)
    for (const k of ["patchText", "patch"]) {
      const v = input[k]
      if (isStr(v)) paths.push(...patchPathsOf(v))
    }
    // Sin cúpulas, una escritura sin ruta legible no toca nada que proteger (la rama de abajo la preguntaría).
    if (paths.length === 0 && domes.length > 0) return { decision: "ask", reason: `no se sabe qué ruta escribe el motor: ${WRITE_NOTICE}` }
    if (paths.some((p) => domes.some((d) => touches(d.root, project, p, false)))) return { decision: "ask", reason: WRITE_NOTICE }
    const fileHit = files.find((f) => paths.some((p) => touches(f, project, p, false)))
    if (fileHit !== undefined) return { decision: "ask", reason: fileNotice(fileHit) }
    return { decision: "pass", reason: "" }
  }
  if (permission === "bash") return decideBash(domes, files, project, ctx, rawInput, cwdKnown)
  const root = searchRoot(project, permission, input)
  if (root === null) {
    markReads(ctx, domes)
    return readVerdict(ctx, domes)
  }
  const recursive = permission !== "read"
  const touched = domes.filter((d) => touches(d.root, project, root, recursive) || (recursive && reachesByLink(project, root, d.root)))
  markReads(ctx, touched)
  return readVerdict(ctx, touched)
}

// ── Registro y contexto ──────────────────────────────────────────────────────

/** posixpath.split + splitext, para que el fichero local sea el mismo que calcula el núcleo Python. */
export function localRegistryPath(base: string): string {
  const i = base.lastIndexOf("/") + 1
  let head = base.slice(0, i)
  const name = base.slice(i)
  if (head && head !== "/".repeat(head.length)) head = head.replace(/\/+$/, "")
  const dot = name.lastIndexOf(".")
  let stem = name
  let ext = ""
  if (dot > 0 && [...name.slice(0, dot)].some((c) => c !== ".")) {
    stem = name.slice(0, dot)
    ext = name.slice(dot)
  }
  const file = `${stem}.local${ext}`
  return !head ? file : head.endsWith("/") ? head + file : `${head}/${file}`
}

const baseRegistryPath = (file: string) => (file.endsWith(".local.json") ? file.slice(0, -".local.json".length) + ".json" : file)

function dirName(p: string): string {
  const i = p.lastIndexOf("/") + 1
  let head = p.slice(0, i)
  if (head && head !== "/".repeat(head.length)) head = head.replace(/\/+$/, "")
  return head || "."
}

function readRegistryFile(file: string, meta?: { default?: string }): Dome[] {
  let raw: string
  try {
    if (!statSync(file).isFile()) throw new Error(`${file}: no es un fichero`)
  } catch (e) {
    throw e instanceof Error && e.message.endsWith("no es un fichero") ? e : new Error(`${file}: no se puede leer`)
  }
  try {
    raw = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(readFileSync(file))
  } catch {
    throw new Error(`${file}: no se puede leer`)
  }
  let data: any
  try {
    data = JSON.parse(raw)
  } catch {
    throw new Error(`${file}: JSON no válido`)
  }
  if (!data || typeof data !== "object" || Array.isArray(data) || !data.domes || typeof data.domes !== "object" ||
      Array.isArray(data.domes)) {
    throw new Error(`${file}: sin objeto «domes»`)
  }
  const folder = dirName(file)
  const out: Dome[] = []
  for (const [id, e] of Object.entries<any>(data.domes)) {
    if (!e || typeof e !== "object" || Array.isArray(e) || !isStr(e.path)) throw new Error(`${file}: «${id}» sin ruta`)
    const conf = e.confidentiality
    if (conf !== undefined && conf !== null && !isStr(conf)) throw new Error(`${file}: nivel de «${id}» no válido`)
    const level = isStr(conf) ? parseLevel(conf) : 2
    if (level === null) throw new Error(`${file}: nivel «${conf}» de «${id}» no válido`)
    out.push({ id, root: join(folder, e.path), level })
  }
  if (meta && isStr(data.defaultDome) && data.defaultDome) meta.default = data.defaultDome
  return out
}

/**
 * Solo un ENOENT de verdad significa «no hay registro». Cualquier otro error (permisos, un componente que no es
 * directorio, un enlace roto) lanza: el guard falla cerrado.
 */
function registryEntryExists(file: string): boolean {
  const code = (e: unknown) => (e && typeof e === "object" && "code" in e ? (e as { code: unknown }).code : undefined)
  try {
    statSync(file)
    return true
  } catch (e) {
    if (code(e) !== "ENOENT") throw new Error(`${file}: no se puede comprobar`)
  }
  try {
    lstatSync(file)
  } catch (e) {
    if (code(e) === "ENOENT") return false
    throw new Error(`${file}: no se puede comprobar`)
  }
  throw new Error(`${file}: enlace roto`)
}

function loadRegistry(file: string, required: boolean): Registry {
  const base = baseRegistryPath(file)
  let merged: Dome[] = []
  const meta: { default?: string } = {}
  let found = false
  try {
    for (const f of [base, localRegistryPath(base)]) {
      if (!registryEntryExists(f)) continue
      found = true
      for (const d of readRegistryFile(f, meta)) merged = [...merged.filter((m) => m.id !== d.id), d]
    }
  } catch (e) {
    return { error: e instanceof Error ? e.message : String(e) }
  }
  if (!found && required) return { error: `${base}: no existe` }
  // Orden fijo por id: decide qué cúpula nombra el aviso cuando la orden toca varias.
  // `files`: el registro base y el local, que el motor no puede escribir (si los vaciara, el guard dejaría de proteger).
  // `default`: la cúpula por defecto de SaviaVaults (la del local gana, como en el servidor); la usan las tools
  // MCP `vault_*` que no nombran cúpula.
  const out: Registry = { domes: merged.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)), files: [base, localRegistryPath(base)] }
  if (meta.default !== undefined) out.default = meta.default
  return out
}

function sessionContext(raw: unknown): Ctx {
  const o = raw && typeof raw === "object" && !Array.isArray(raw) ? (raw as DomeContext) : {}
  const ids = (v: unknown) => (Array.isArray(v) ? v.filter(isStr) : [])
  return { cloud: o.cloud !== false, attached: ids(o.attached), granted: ids(o.granted) }
}


// ── Concesión diaria de cúpula (SE-436 S5b, enmienda 2026-12-03) ─────────────
// Gemelo de `active_grants` de lib/dome_guard.py: misma validación, mismo formato, mismo directorio. Una
// concesión es un fichero local `<dir>/<cúpula>.json` que solo crea `scripts/dome-grant.sh`; vale solo para
// leer una cúpula N2 (caduca como mucho a las 16 h y nunca pasada la medianoche local). Cualquier duda la ignora.

const GRANTS_DIR_ENV = "SAVIA_DOME_GRANTS_DIR" // solo pruebas: redirige el directorio de concesiones
const GRANT_NOW_ENV = "SAVIA_DOME_GRANT_NOW" // solo pruebas: fija el reloj (YYYY-MM-DDTHH:MM:SS, hora local)
const GRANT_MAX_SECONDS = 16 * 3600
const GRANT_MAX_BYTES = 4096
const GRANT_FIELDS = ["cupula", "nivel", "emitida", "caduca", "emisor"]
const GRANT_ID_RE = /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$/
const GRANT_TIME_RE = /^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})$/

export function grantsDir(env: Record<string, string | undefined>): string {
  return env[GRANTS_DIR_ENV] || pathJoin(homedir(), ".savia", "dome-grants")
}

/** Segundos desde la época de `YYYY-MM-DDTHH:MM:SS` en hora local; `null` si no es una fecha real. */
function grantTime(text: unknown): number | null {
  const m = isStr(text) ? GRANT_TIME_RE.exec(text) : null
  if (!m) return null
  const [y, mo, d, h, mi, sec] = m.slice(1).map(Number)
  if (y < 1970) return null
  const date = new Date(y, mo - 1, d, h, mi, sec)
  if (date.getFullYear() !== y || date.getMonth() !== mo - 1 || date.getDate() !== d || date.getHours() !== h ||
      date.getMinutes() !== mi || date.getSeconds() !== sec) return null
  return date.getTime() / 1000
}

export function grantNow(env: Record<string, string | undefined>): number | null {
  return env[GRANT_NOW_ENV] !== undefined && env[GRANTS_DIR_ENV] ? grantTime(env[GRANT_NOW_ENV]) : Date.now() / 1000
}

function grantDirOk(path: string, uid: number): boolean {
  try {
    const st = lstatSync(path)
    return st.isDirectory() && st.uid === uid && (st.mode & 0o022) === 0
  } catch {
    return false
  }
}

function readGrant(path: string, uid: number): unknown {
  let fd: number
  try {
    fd = openSync(path, fsc.O_RDONLY | fsc.O_NOFOLLOW | fsc.O_NONBLOCK)
  } catch {
    return null
  }
  try {
    const st = fstatSync(fd)
    if (!st.isFile() || st.uid !== uid || (st.mode & 0o022) !== 0 || st.size > GRANT_MAX_BYTES) return null
    const buf = Buffer.alloc(GRANT_MAX_BYTES + 1)
    const n = readSync(fd, buf, 0, buf.length, 0)
    if (n > GRANT_MAX_BYTES) return null
    return JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(buf.subarray(0, n)))
  } catch {
    return null
  } finally {
    closeSync(fd)
  }
}

function grantValid(id: string, g: unknown, now: number): boolean {
  if (!g || typeof g !== "object" || Array.isArray(g)) return false
  const o = g as Record<string, unknown>
  const keys = Object.keys(o)
  if (keys.length !== GRANT_FIELDS.length || !GRANT_FIELDS.every((k) => keys.includes(k)) || !keys.every((k) => isStr(o[k]))) return false
  const [cupula, nivel, emitida, caduca, emisor] = GRANT_FIELDS.map((k) => o[k] as string)
  if (cupula !== id || nivel !== "N2" || emisor.replace(/^[ \t\n\r\x0b\x0c]+|[ \t\n\r\x0b\x0c]+$/g, "") === "") return false
  const e = grantTime(emitida)
  const c = grantTime(caduca)
  if (e === null || c === null || emitida.slice(0, 10) !== caduca.slice(0, 10)) return false
  return e <= now && now < c && c - e <= GRANT_MAX_SECONDS
}

/** Ids de las cúpulas N2 con una concesión vigente y de fiar. Cualquier fallo: ninguna. */
export function activeGrants(domes: Dome[], env: Record<string, string | undefined>): string[] {
  const now = grantNow(env)
  if (now === null) return []
  const dir = grantsDir(env)
  const uid = process.getuid?.() ?? -1
  const out: string[] = []
  let dirOk: boolean | null = null
  for (const d of domes) {
    if (d.level !== 2 || !GRANT_ID_RE.test(d.id)) continue
    dirOk ??= grantDirOk(dir, uid)
    if (!dirOk) return []
    if (grantValid(d.id, readGrant(pathJoin(dir, d.id + ".json"), uid), now)) out.push(d.id)
  }
  return out
}


// ── Retransmisión (SE-462 S2/S3) ─────────────────────────────────────────────
// Gemelo de `relay_reason` de lib/dome_guard.py: mismas salidas, mismo motivo. La tabla es la de
// docs/rules/domain/relay-sinks.md. Es léxica: un programa que envía desde dentro de un guion no se ve.

export const RELAY_SINKS: Record<string, [string, number]> = {
  repo: ["el repositorio público (push, PR o comentario)", 1],
  red: ["la red", 1],
  mensajeria: ["un mensaje o documento saliente", 1],
}
const NETWORK_PROGS = new Set(["curl", "wget", "http", "https", "xh", "ssh", "scp", "sftp", "ftp", "nc", "ncat", "netcat",
  "socat", "telnet", "ping", "dig", "nslookup", "aws", "az", "gcloud", "gsutil", "rclone"])
const MAIL_PROGS = new Set(["mail", "mailx", "mutt", "sendmail", "msmtp"])
const PUBLISHERS = new Map([["npm", "publish"], ["pnpm", "publish"], ["yarn", "publish"], ["cargo", "publish"],
  ["docker", "push"], ["podman", "push"], ["twine", "upload"]])
const RELAY_SCRIPTS = new Set(["push-pr.sh", "pr-plan.sh"])
const GH_READ_GROUPS = new Set(["pr", "issue", "run", "release", "repo", "workflow"])
const GH_READ_ACTIONS = new Set(["view", "list", "status", "diff", "checks"])
const EXEC_FLAGS = new Set(["-exec", "-execdir", "-ok", "-okdir"])
// Herramientas de conectores (correo, chat, calendario, documentos, repositorio alojado).
const SERVICE_TOOL =
  /(gmail|mail|slack|teams|telegram|whatsapp|discord|nctalk|nextcloud|calendar|drive|miro|notion|jira|confluence|github|gitlab|claude[-_]docs)[a-z0-9]*?(?:__|_)([a-z0-9_-]+)$/
const READ_VERBS = new Set(["get", "list", "search", "read", "download", "suggest", "fetch"])
const SEND_VERBS = new Set(["send", "create", "update", "share", "reply", "forward", "post", "upload", "delete", "move"])
export const MARKS_NOTICE =
  "las marcas de lectura de cúpulas (~/.savia/dome-read) no las toca el motor: sin ellas lo leído podría salir sin aviso"
const RELAY_BAD_SESSION = "la llamada no trae un identificador de sesión válido: no se sabe qué leyó la sesión"
const RELAY_UNREADABLE = "no se puede leer el registro de lecturas de la sesión, así que cuenta como leída una cúpula N2"

// Dos modos (SAVIA_DOME_RELAY): «observar» (por defecto y ante cualquier otro valor) solo anota en local cuándo
// habría bloqueado; «bloquear» pregunta o deniega y protege las marcas.
export const RELAY_MODE_ENV = "SAVIA_DOME_RELAY"
export const RELAY_LOG_NAME = "dome-relay-observado.jsonl"
export function relayMode(env: Record<string, string | undefined>): "observar" | "bloquear" {
  return env[RELAY_MODE_ENV] === "bloquear" ? "bloquear" : "observar"
}

/** Salida de la regla y clase de destino que se anota en modo observar. */
type Sink = [kind: string, clase: string]
/** Orden de preferencia cuando una llamada tiene varios destinos: se anota una sola línea. */
const SINK_CLASSES = ["subida", "PR", "web", "correo", "cupula"]

function programSink(words: string[]): Sink | null {
  const prog = baseName(words[0])
  const args = words.slice(1)
  if (prog === "$") return ["red", "web"] // el programa no se sabe hasta que corre
  if (NETWORK_PROGS.has(prog)) return ["red", "web"]
  if (prog === "rsync") return args.some((a) => a.includes(":") && !a.startsWith("-")) ? ["red", "web"] : null
  if (MAIL_PROGS.has(prog)) return ["mensajeria", "correo"]
  const publish = PUBLISHERS.get(prog)
  if (publish !== undefined) return args.includes(publish) ? ["red", "subida"] : null
  if (prog === "git") {
    const [sub, rest] = gitSubcommand(words)
    if (sub === "send-email") return ["repo", "correo"]
    return sub === "push" || sub === "$" || (sub === "lfs" && rest[0] === "push") ? ["repo", "subida"] : null
  }
  if (prog === "gh") {
    if (args.every((a) => a === "--version" || a === "--help")) return null
    const head = args.slice(0, 2)
    const read = head.join(" ") === "auth status" ||
      (head.length === 2 && GH_READ_GROUPS.has(head[0]) && GH_READ_ACTIONS.has(head[1]))
    return read ? null : ["repo", "PR"]
  }
  if (RELAY_SCRIPTS.has(prog) || ((SHELLS.has(prog) || prog === "source" || prog === ".") && args.some((a) => RELAY_SCRIPTS.has(baseName(a))))) {
    return ["repo", "PR"]
  }
  return null
}

function bashSinks(command: string): Sink[] {
  let cmds: Cmd[]
  try {
    cmds = flatten(parseShell(command))
  } catch (e) {
    if (e instanceof ShellParseError) return [["red", "web"]] // no se sabe qué hace: puede enviar
    throw e
  }
  const out: Sink[] = []
  for (const c of cmds) {
    const words = c.words.map(litOrDollar)
    for (const r of c.redirs) {
      const target = literal(r.target) ?? ""
      if (target.startsWith("/dev/tcp/") || target.startsWith("/dev/udp/")) out.push(["red", "web"])
    }
    if (words.length === 0) continue
    // Tras un envoltorio o una palabra de control no se sabe dónde empieza el programa: cualquiera puede serlo.
    const starts = c.control || WRAPPERS.has(baseName(words[0]))
      ? words.map((_, i) => i).filter((i) => words[i] !== "$" || i === 0)
      : [0]
    if (baseName(words[0]) === "find") {
      words.slice(0, -1).forEach((w, i) => {
        if (EXEC_FLAGS.has(w)) starts.push(i + 1)
      })
    }
    for (const i of starts) {
      const sink = programSink(words.slice(i))
      if (sink !== null) out.push(sink)
    }
  }
  return out
}

function toolSinks(permission: string): Sink[] {
  if (permission === "webfetch" || permission === "websearch") return [["red", "web"]]
  const m = SERVICE_TOOL.exec(permission)
  if (!m) return []
  const tokens = m[2].split(/[_-]/)
  if (tokens.some((t) => READ_VERBS.has(t)) && !tokens.some((t) => SEND_VERBS.has(t))) return []
  return [m[1] === "github" || m[1] === "gitlab" ? ["repo", "PR"] : ["mensajeria", "correo"]]
}

/** Cúpulas en las que la llamada puede escribir. */
function writtenDomes(registry: Registry, project: string, permission: string, rawInput: unknown, cwdKnown: boolean): Dome[] {
  const domes = "error" in registry ? [] : registry.domes
  const input = rawInput && typeof rawInput === "object" && !Array.isArray(rawInput) ? (rawInput as Record<string, unknown>) : {}
  if (vaultsTool(permission) === "vault_write") return "error" in registry ? [] : (vaultsTargets(registry, "vault_write", rawInput) ?? [])
  if (WRITE_TOOLS.has(permission)) {
    const paths = WRITE_PATH_KEYS.map((k) => input[k]).filter(isStr)
    for (const k of ["patchText", "patch"]) {
      const v = input[k]
      if (isStr(v)) paths.push(...patchPathsOf(v))
    }
    return domes.filter((d) => paths.some((p) => touches(d.root, project, p, false)))
  }
  const command = input.command
  if ((permission !== "bash" && permission !== "") || !isStr(command)) return []
  let script: Cmd[]
  let cmds: Cmd[]
  try {
    script = parseShell(command)
    cmds = flatten(script)
  } catch (e) {
    if (e instanceof ShellParseError) return [] // ya cuenta como salida a la red (bashSinks)
    throw e
  }
  if (bashReadsOnly(script)) return []
  const cwd = cwdKnown ? effectiveCwd(project, rawInput) : null
  if (cwd === null) return writes(cmds) ? domes : []
  const base = cwd[0]
  return domes.filter((d) => writesReach(cmds, base, d.root) || (writes(cmds) && touches(d.root, base, ".", false)))
}

type Read = [number, string | null]

/**
 * Nivel más alto leído en la sesión y su cúpula. Sin directorio o sin fichero, limpia (0). Cualquier otra duda (no se
 * puede leer, no es lo que debe, vacío o corrupto) cuenta como N2 sin cúpula conocida.
 */
function sessionMarks(root: string, sessionId: string): Read {
  const path = pathJoin(root, sessionId)
  try {
    if (!lstatSync(root).isDirectory()) return [2, null]
    lstatSync(path)
  } catch (e) {
    return (e as { code?: string }).code === "ENOENT" ? [0, null] : [2, null]
  }
  let lines: string[]
  try {
    const fd = openSync(path, fsc.O_RDONLY | fsc.O_NOFOLLOW | fsc.O_NONBLOCK)
    try {
      if (!fstatSync(fd).isFile()) return [2, null]
      lines = readFileSync(fd, "utf8").split("\n")
    } finally {
      closeSync(fd)
    }
  } catch {
    return [2, null]
  }
  if (lines[lines.length - 1] === "") lines.pop()
  const found: Read[] = lines.map((line): Read => {
    try {
      const m = JSON.parse(line)
      const level = m && isStr(m.nivel) ? parseLevel(m.nivel) : null
      return level !== null && isStr(m.cupula) ? [level, m.cupula] : [2, null]
    } catch {
      return [2, null]
    }
  })
  return highestRead(found.length > 0 ? found : [[2, null]])
}

/** El de mayor nivel; a igualdad, uno con cúpula conocida y el primer id. */
function highestRead(found: Read[]): Read {
  return [...found].sort((a, b) =>
    b[0] - a[0] || Number(a[1] === null) - Number(b[1] === null) || ((a[1] ?? "") < (b[1] ?? "") ? -1 : (a[1] ?? "") > (b[1] ?? "") ? 1 : 0))[0]
}

type Relay = { reason: string; level: number; clase: string }

/** Motivo si la llamada lleva a un destino de menor nivel que lo leído en la sesión (o en ella misma). */
function relayCheck(registry: Registry, req: DomeRequest, ctx: Ctx): Relay | null {
  if (!("error" in registry) && registry.domes.length === 0) return null // sin cúpulas no hay nada que haber leído
  const permission = toolPermission(req.tool)
  const input = req.input && typeof req.input === "object" && !Array.isArray(req.input) ? (req.input as Record<string, unknown>) : {}
  const found = toolSinks(permission)
  if ((permission === "bash" || permission === "") && isStr(input.command)) found.push(...bashSinks(input.command))
  const sinks: [string, number, string][] = []
  for (const [kind, [where, max]] of Object.entries(RELAY_SINKS)) {
    for (const [k, clase] of found) if (k === kind) sinks.push([where, max, clase])
  }
  const valid = validSession(req.sessionId)
  // Con directorio desconocido, lo que la llamada lee y dónde escribe son conjeturas: las marcas de esta llamada (todas
  // las N2+) no prueban que lea nada (cuentan para las siguientes) y, sin sesión válida, una cúpula conjeturada no
  // cuenta como destino (la llamada ya pregunta por el directorio).
  const guessed = (permission === "bash" || permission === "") &&
    (!(req.cwdKnown ?? true) || effectiveCwd(req.project, req.input) === null)
  if (valid || !guessed) {
    for (const d of writtenDomes(registry, req.project, permission, req.input, req.cwdKnown ?? true)) {
      sinks.push([`la cúpula «${d.id}»`, d.level, "cupula"])
    }
  }
  if (sinks.length === 0) return null
  let level: number
  let source: string
  if (!valid) {
    level = 2
    source = RELAY_BAD_SESSION
  } else {
    const read: Read[] = guessed ? [] : (ctx.marks ?? []).map((m): Read => [m.level, m.id])
    const stored = sessionMarks(marksRoot(req.env), req.sessionId)
    if (stored[0]) read.push(stored)
    if (read.length === 0) return null
    const [top, dome] = highestRead(read)
    level = top
    source = dome === null ? RELAY_UNREADABLE : `esta sesión leyó la cúpula «${dome}» (${levelName(top)})`
  }
  const lower = sinks.filter((s) => s[1] < level).sort((a, b) => a[1] - b[1])
  if (lower.length === 0) return null
  const [where, limit] = lower[0]
  const reason = `Retransmisión: ${source}. Destino: ${where} (admite hasta ${levelName(limit)}). ` +
    "Reversible: no; lo enviado no se retira con certeza."
  return { reason, level, clase: SINK_CLASSES.find((c) => lower.some((s) => s[2] === c)) ?? "web" }
}

/**
 * Modo observar: una línea por caso en un registro local, hermano del directorio de marcas (~/.savia), con
 * permisos 600. Solo fecha, clase de destino, nivel, si era autónoma y una huella de la sesión para contar
 * sesiones: nunca la orden, rutas, nombres de cúpula ni contenido.
 */
function relayObserve(req: DomeRequest, relay: Relay, autonomous: boolean): void {
  const d = new Date()
  const two = (n: number) => String(n).padStart(2, "0")
  const line = JSON.stringify({
    fecha: `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}T${two(d.getHours())}:${two(d.getMinutes())}:${two(d.getSeconds())}`,
    destino: relay.clase,
    nivel: levelName(relay.level),
    autonoma: autonomous,
    sesion: validSession(req.sessionId)
      ? createHash("sha256").update(String(req.sessionId)).digest("hex").slice(0, 12) : "sin-id",
  })
  const root = dirName(marksRoot(req.env))
  mkdirSync(root, { recursive: true, mode: 0o700 })
  const flags = fsc.O_WRONLY | fsc.O_APPEND | fsc.O_CREAT | fsc.O_NOFOLLOW | fsc.O_NONBLOCK
  const fd = openSync(pathJoin(root, RELAY_LOG_NAME), flags, 0o600)
  try {
    if (!fstatSync(fd).isFile()) return
    fchmodSync(fd, 0o600)
    writeSync(fd, line + "\n")
  } finally {
    closeSync(fd)
  }
}

// ── Marca de sesión (SE-462 S1) ──────────────────────────────────────────────
// Gemelo de `write_marks` de lib/dome_guard.py: mismo formato (una línea JSON por cúpula y nivel), mismo
// directorio, misma validación del identificador. El PreToolUse no sabe si la persona aprobó un «ask»: se
// marca al emitir el permitir o el «ask» de la lectura (una lectura preguntada y denegada también marca).

const SESSION_ID_RE = /^[A-Za-z0-9_-]{1,128}$/
const MARK_TTL_MS = 7 * 24 * 3600 * 1000
const MARK_DIR_ENV = "SAVIA_DOME_READ_DIR" // solo pruebas: redirige la raíz de las marcas
const MARK_FAILED =
  "no se pudo dejar constancia de la lectura de una cúpula N2 o superior; sin ella no se puede vigilar adónde va lo leído"
const MARK_BAD_SESSION =
  "la llamada no trae un identificador de sesión válido; sin él no se puede dejar constancia de la lectura de una cúpula N2 o superior"

function markReads(ctx: Ctx, touched: Dome[]): void {
  const marks = (ctx.marks ??= [])
  for (const d of touched) {
    if (d.level >= 2 && !marks.some((m) => m.id === d.id && m.level === d.level)) marks.push(d)
  }
}

function validSession(id: unknown): id is string {
  return isStr(id) && SESSION_ID_RE.test(id)
}

export function marksRoot(env: Record<string, string | undefined>): string {
  return env[MARK_DIR_ENV] || pathJoin(homedir(), ".savia", "dome-read")
}

function autonomousRun(env: Record<string, string | undefined>, project: string): boolean {
  if (env.SAVIA_AUTONOMOUS_RUN === "1") return true
  try {
    const out = execFileSync("git", ["-C", project, "rev-parse", "--abbrev-ref", "HEAD"], { encoding: "utf8", timeout: 3000, stdio: ["ignore", "pipe", "ignore"] })
    return out.trim().startsWith("agent/")
  } catch {
    return false
  }
}

/** Añade las marcas a `<root>/<sessionId>` (directorio 0700, fichero 0600; purga a 7 días). `false` si algo falla. */
export function writeMarks(root: string, sessionId: unknown, marks: Dome[], now: number = Date.now()): boolean {
  if (!validSession(sessionId)) return false
  try {
    mkdirSync(root, { recursive: true, mode: 0o700 })
    if (!lstatSync(root).isDirectory()) return false // un enlace o un fichero en su lugar no es el directorio de marcas
    chmodSync(root, 0o700)
    for (const name of readdirSync(root)) {
      // El fichero de la sesión en curso no se purga: perdería las marcas de lecturas anteriores.
      if (name === sessionId || !SESSION_ID_RE.test(name)) continue
      try {
        const st = lstatSync(pathJoin(root, name))
        if (st.isFile() && st.mtimeMs < now - MARK_TTL_MS) unlinkSync(pathJoin(root, name))
      } catch {
        /* otro proceso la purgó */
      }
    }
    const fd = openSync(pathJoin(root, sessionId), fsc.O_RDWR | fsc.O_CREAT | fsc.O_APPEND | fsc.O_NOFOLLOW, 0o600)
    try {
      if (!fstatSync(fd).isFile()) return false
      // Renueva el mtime aunque no se añada nada: una sesión viva no caduca para la purga de otra.
      const t = new Date(now)
      futimesSync(fd, t, t)
      // Por descriptor, no por ruta: releer por ruta seguiría un enlace puesto tras el O_NOFOLLOW.
      const have = new Set(readFileSync(fd, "utf8").split("\n"))
      for (const m of marks) {
        const line = JSON.stringify({ cupula: m.id, nivel: levelName(m.level) })
        if (!have.has(line)) writeSync(fd, line + "\n")
      }
    } finally {
      closeSync(fd)
    }
    return true
  } catch {
    return false
  }
}

/** Decisión del guard sin mirar la delegación (la usan los tests de la tabla compartida). */
export function decideDome(req: DomeRequest): DomeVerdict {
  const env = req.env.SAVIA_SPACE_DOMES_FILE ?? ""
  const file = env || join(req.root, "projects/savia-vaults/savia-vaults.domes.json")
  const ctx = sessionContext(req.context)
  ctx.serverLocal = req.env.SAVIA_VAULTS_CLIENT === "local"
  const loaded = loadRegistry(file, env !== "")
  // La concesión baja un `ask` a `pass`: su directorio se protege como el registro.
  protectedGrantsDir = grantsDir(req.env)
  // Las marcas de lectura (SE-462) solo se protegen en modo bloquear: observar no añade ninguna prohibición.
  const blocking = relayMode(req.env) === "bloquear"
  protectedMarksDir = blocking ? marksRoot(req.env) : ""
  const registry: Registry = "error" in loaded ? loaded
    : { ...loaded, files: [...loaded.files, protectedGrantsDir, ...(blocking ? [protectedMarksDir] : [])] }
  if (!("error" in registry)) {
    try {
      ctx.granted = [...ctx.granted, ...activeGrants(registry.domes, req.env)]
    } catch {
      /* sin concesión se decide como antes (falla cerrado) */
    }
  }
  let verdict = decide(registry, req.project, req.tool, req.input, ctx, req.cwdKnown ?? true)
  if ((verdict.reason === GRANT_NOTICE || verdict.reason === MARKS_NOTICE) && verdict.decision === "ask" && autonomousRun(req.env, req.project)) {
    return { decision: "deny", reason: verdict.reason }
  }
  if (verdict.decision !== "deny") { // SE-462 S3
    if (blocking) {
      const relay = relayCheck(registry, req, ctx)
      if (relay !== null) {
        verdict = { decision: autonomousRun(req.env, req.project) ? "deny" : "ask", reason: relay.reason }
      }
    } else {
      try {
        const relay = relayCheck(registry, req, ctx)
        if (relay !== null) {
          const autonomous = autonomousRun(req.env, req.project)
          // «Habría bloqueado»: solo si la regla endurece lo que la llamada ya recibe.
          if (autonomous || verdict.decision === "pass") relayObserve(req, relay, autonomous)
        }
      } catch {
        /* observar no cambia nunca el veredicto */
      }
    }
  }
  if (verdict.decision === "deny" || !ctx.marks || ctx.marks.length === 0) return verdict
  // SE-462 S1: lectura N2+ permitida o preguntada → constancia en la sesión. Sin constancia posible, falla cerrado.
  const valid = validSession(req.sessionId)
  if (valid && writeMarks(marksRoot(req.env), req.sessionId, ctx.marks)) return verdict
  const failure: DomeVerdict = {
    decision: autonomousRun(req.env, req.project) ? "deny" : "ask",
    reason: valid ? MARK_FAILED : MARK_BAD_SESSION,
  }
  return strictest([verdict, failure])
}

function cardEffect(reason: string, permission: string, onePath: boolean): [string, string] {
  const unknown = "no se sabe; trátalo como no reversible"
  const direct = onePath && (permission === "write" || permission === "edit" || permission === "multiedit")
  if (reason === WRITE_NOTICE) {
    return [WRITE_TOOLS.has(permission) ? "escribe en una cúpula sin pasar por una propuesta"
      : "puede escribir, borrar o sacar contenido de una cúpula", unknown]
  }
  if (reason.endsWith("proveedor de nube")) return ["el contenido de la cúpula sale al proveedor de nube", "no; lo enviado no se recupera"]
  if (reason === GRANT_NOTICE) {
    return direct ? ["abre hoy una cúpula sin volver a preguntar", "sí, retirando la concesión; lo ya hecho con ella no"]
      : ["toca la concesión de cúpulas o su guion; puede tocar más", unknown]
  }
  if (reason === REGISTRY_NOTICE) {
    return direct ? ["cambia qué cúpulas protege este guard", "sí, si vuelves a dejar el registro como estaba"]
      : ["toca el registro de cúpulas; puede tocar más", unknown]
  }
  if (reason === MARK_FAILED || reason === MARK_BAD_SESSION) return ["lee una cúpula sin dejar constancia", "no; lo leído no se puede retirar"]
  if (reason === MARKS_NOTICE) return ["altera la constancia de las cúpulas leídas", "no; la constancia borrada no se reconstruye"]
  return ["no se sabe; puede leer o escribir una cúpula", unknown]
}

/**
 * La única ruta que nombra una herramienta de fichero conocida; `null` = no se sabe. En una orden de shell, en
 * una herramienta que el guard no conoce, con un parche o con rutas distintas no se sabe cuál disparó el aviso.
 */
function cardPath(input: unknown, permission: string): string | null {
  if (!(FILE_TOOLS.has(permission) || WRITE_TOOLS.has(permission))) return null
  if (!input || typeof input !== "object" || Array.isArray(input)) return null
  const args = input as Record<string, unknown>
  if (isStr(args.patchText) || isStr(args.patch)) return null
  const found = [...new Set(WRITE_PATH_KEYS.map((k) => args[k]).filter(isStr).filter((v) => v !== ""))]
  return found.length === 1 ? found[0] : null
}

/** La ruta en una línea de la tarjeta. Es dato ajeno: sin controles y cortada por la izquierda. */
function cardPlace(path: string | null): string {
  if (path === null) return "la orden de esta llamada; no se puede precisar la ruta"
  // Cc, Cf, Cs y Co, no los sin asignar (Cn): cada motor trae su versión de Unicode y darían tarjetas distintas.
  // Por puntos de código, como el núcleo Python: la misma ruta se corta igual en los dos.
  const clean = Array.from(path.replace(/[\p{Cc}\p{Cf}\p{Cs}\p{Co}\u2028\u2029]/gu, "?"))
  return clean.length <= 63 ? clean.join("") : "…" + clean.slice(-62).join("")
}

/**
 * SE-459 S3: el motivo de un «ask» seguido de la tarjeta corta (gemela de `ask_card`). Un aviso de
 * retransmisión ya dice destino y reversibilidad (SE-462), así que va tal cual, como todo lo que no es «ask».
 */
export function askCard(verdict: DomeVerdict, input: unknown, tool: unknown): string {
  if (verdict.decision !== "ask" || verdict.reason.startsWith("Retransmisión: ")) return verdict.reason
  const permission = isStr(tool) ? toolPermission(tool) : ""
  const path = cardPath(input, permission)
  const [effect, undo] = cardEffect(verdict.reason, permission, path !== null)
  return `${verdict.reason}\nEfecto: ${effect}\nDónde: ${cardPlace(path)}\nReversible: ${undo}`
}

/**
 * Lo que aplica savia-gates. Con `SAVIA_DOME_GUARD=space` decide el guard nativo de Savia Space (que conoce
 * proveedor, adjuntos y concesiones); con `SAVIA_GATES_PIN=1` (modo mediado) rige SE-434. Un fallo
 * inesperado pregunta, como el hook bash cuando su núcleo falla.
 */
export function domeGuardVerdict(req: DomeRequest): DomeVerdict {
  if (req.env.SAVIA_DOME_GUARD === "space" || req.env.SAVIA_GATES_PIN === "1") return { decision: "pass", reason: "" }
  try {
    // Lo mismo que decidePayload: un NUL o un sustituto suelto en la llamada no se decide.
    if (!cleanStrings(req.input) || !cleanStrings(req.context)) return { decision: "ask", reason: PAYLOAD_NOTICE }
    return decideDome(req)
  } catch {
    return { decision: "ask", reason: GUARD_FAILED }
  }
}

/** posixpath.abspath, como el núcleo Python: el proyecto es el `cwd` del payload, normalizado. */
function abspath(p: string): string {
  const full = p.startsWith("/") ? p : `${process.cwd()}/${p}`
  const initial = full.startsWith("//") && !full.startsWith("///") ? 2 : 1
  const out: string[] = []
  for (const c of full.split("/")) {
    if (c === "" || c === ".") continue
    if (c !== "..") out.push(c)
    else if (out.length > 0) out.pop()
  }
  return "/".repeat(initial) + out.join("/")
}

const LONE_SURROGATE = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/

/**
 * Ninguna cadena (ni clave) lleva un NUL o un sustituto UTF-16 suelto: el sistema de ficheros no los
 * interpretaría como el guard, así que una llamada así no se decide (pregunta).
 */
function cleanStrings(value: unknown, depth = 0): boolean {
  if (depth > 64) return false
  if (isStr(value)) return !value.includes("\0") && !LONE_SURROGATE.test(value)
  if (Array.isArray(value)) return value.every((v) => cleanStrings(v, depth + 1))
  if (value && typeof value === "object") {
    return Object.entries(value).every(([k, v]) => cleanStrings(k, depth + 1) && cleanStrings(v, depth + 1))
  }
  return true
}

/**
 * Decisión para un payload PreToolUse en texto (el que recibe el hook bash), con la delegación de
 * `domeGuardVerdict`. Un payload que no se puede leer, con cúpulas registradas, pregunta.
 */
export function decidePayload(raw: string, root: string, env: Record<string, string | undefined>): DomeVerdict {
  if (env.SAVIA_DOME_GUARD === "space" || env.SAVIA_GATES_PIN === "1") return { decision: "pass", reason: "" }
  let payload: any
  try {
    payload = JSON.parse(raw)
  } catch {
    payload = null
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload) || !cleanStrings(payload)) {
    const file = env.SAVIA_SPACE_DOMES_FILE || join(root, "projects/savia-vaults/savia-vaults.domes.json")
    const registry = loadRegistry(file, !!env.SAVIA_SPACE_DOMES_FILE)
    return "error" in registry || registry.domes.length > 0 ? { decision: "ask", reason: PAYLOAD_NOTICE } : { decision: "pass", reason: "" }
  }
  const cwdKnown = isStr(payload.cwd) && payload.cwd !== ""
  return domeGuardVerdict({
    root,
    project: abspath(cwdKnown ? payload.cwd : root),
    cwdKnown,
    tool: isStr(payload.tool_name) ? payload.tool_name : "",
    input: payload.tool_input,
    context: payload.dome_context,
    sessionId: payload.session_id,
    env,
  })
}

const RANK: Record<DomeDecision, number> = { pass: 0, ask: 1, deny: 2 }

/** El veredicto más estricto de varias formas de la misma llamada (la orden envuelta por un sandbox y la interior). */
export function strictest(verdicts: DomeVerdict[]): DomeVerdict {
  return verdicts.reduce((a, b) => (RANK[b.decision] > RANK[a.decision] ? b : a), { decision: "pass", reason: "" })
}
