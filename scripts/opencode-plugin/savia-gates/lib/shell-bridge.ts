// shell-bridge.ts — runs Claude Code command hooks and the local HTTP Shield
// gate from the OpenCode plugin
//
// Reads .claude/settings.json once, builds an event → hook[] map keyed by
// the same matcher Claude Code uses (tool name regex / glob), then on each
// event invokes the matching hook scripts via Bun.spawn (own process group,
// killable on timeout). This way the EXISTING .sh hooks run unchanged in
// OpenCode.

import { readFile, readdir, readlink, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { auditLog } from "./audit"

interface HookEntryBase {
  matcher?: string         // optional matcher (tool name regex)
  timeout?: number
  async?: boolean
  declared_event: string  // SessionStart / PreToolUse / etc.
}

export interface CommandHookEntry extends HookEntryBase {
  type: "command"
  command: string         // resolved absolute path of the .sh
}

export interface HttpHookEntry extends HookEntryBase {
  type: "http"
  url: string
  tokenEnv?: string
}

export interface PromptHookEntry extends HookEntryBase {
  type: "prompt"
  prompt: string
  model?: string
}

export interface UnsupportedHookEntry extends HookEntryBase {
  type: "unsupported"
}

export type HookEntry = CommandHookEntry | HttpHookEntry | PromptHookEntry | UnsupportedHookEntry

export type HookMap = Record<string, HookEntry[]>

/** Opciones de ejecución: `wrap` devuelve el argv que sustituye a `bash -c <command>`. */
export interface RunOptions {
  wrap?: (command: string) => string[]
}

export interface HookResult {
  blocked: boolean
  stderr: string
  stdout: string
  mutatedArgs?: any
  injectedContext?: string
  /** Every hook's context, in order, with the level the hook declared (`hookSpecificOutput.saviaLevel`). */
  contexts?: { text: string; level?: string }[]
}

function isAuthorityEvent(eventName: string): boolean {
  return eventName === "PreToolUse" || eventName === "PermissionRequest"
}

/** Claude Code and Codex read plain (non-JSON) stdout of these events as context. */
const PLAIN_CONTEXT_EVENTS = new Set(["SessionStart", "UserPromptSubmit", "SubagentStart"])

/**
 * How exit-0 stdout that is not JSON is read (same rule as scripts/dual-cli/policy.py): authority
 * events must answer with JSON or nothing; elsewhere plain text is context or ignored, never a block.
 * Reading it as invalid stopped the loop at session-init.sh and the later SessionStart hooks never ran.
 */
export function plainOutputMode(eventName: string): "invalid" | "context" | "ignore" {
  if (isAuthorityEvent(eventName)) return "invalid"
  return PLAIN_CONTEXT_EVENTS.has(eventName) ? "context" : "ignore"
}

function unsupportedHook(eventName: string, matcher: string | undefined): UnsupportedHookEntry {
  return { type: "unsupported", matcher, async: false, declared_event: eventName }
}

function loadHttpHook(
  hook: Record<string, unknown>,
  eventName: string,
  matcher: string | undefined,
): HttpHookEntry | null {
  if (typeof hook.url !== "string") return null
  let url: URL
  try {
    url = new URL(hook.url)
  } catch {
    return null
  }
  // This adapter is intentionally only a client for the local Shield gate.
  if (url.protocol !== "http:" || url.hostname !== "127.0.0.1" || !url.port ||
      url.pathname !== "/gate" || url.username || url.password || url.search || url.hash) {
    return null
  }

  const headers = hook.headers
  if (headers !== undefined && (typeof headers !== "object" || headers === null || Array.isArray(headers))) {
    return null
  }
  const headerEntries = Object.entries(headers ?? {})
  if (headerEntries.some(([name]) => name.toLowerCase() !== "x-shield-token")) return null
  const tokenValue = headerEntries.find(([name]) => name.toLowerCase() === "x-shield-token")?.[1]
  let tokenEnv: string | undefined
  if (tokenValue !== undefined) {
    if (typeof tokenValue !== "string") return null
    const match = /^\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))$/.exec(tokenValue)
    tokenEnv = match?.[1] ?? match?.[2]
    if (!tokenEnv || !Array.isArray(hook.allowedEnvVars) || !hook.allowedEnvVars.includes(tokenEnv)) {
      return null
    }
  }
  return {
    type: "http",
    url: url.href,
    tokenEnv,
    matcher,
    timeout: hook.timeout,
    // Shield is an authorization gate. Treating it as telemetry would let the
    // tool execute before a BLOCK verdict arrives.
    async: false,
    declared_event: eventName,
  }
}

export async function loadHookMap(
  projectRoot: string,
  settingsPath = `${projectRoot}/.claude/settings.json`,
): Promise<HookMap> {
  const raw = await readFile(settingsPath, "utf-8").catch(() => "")
  if (!raw) return { __configuration__: [{ type: "unsupported", declared_event: "configuration" }] }
  let parsed: any = {}
  try {
    parsed = JSON.parse(raw)
  } catch {
    return { __configuration__: [{ type: "unsupported", declared_event: "configuration" }] }
  }
  const out: HookMap = {}
  const events = parsed.hooks || {}
  for (const [eventName, entries] of Object.entries(events)) {
    if (!Array.isArray(entries)) continue
    out[eventName] = []
    for (const entry of entries as any[]) {
      const matcher = entry.matcher
      const hooks = entry.hooks || []
      for (const h of hooks) {
        if (h.type === "http") {
          const httpHook = loadHttpHook(h, eventName, matcher)
          if (httpHook) out[eventName].push(httpHook)
          else if (!h.async || isAuthorityEvent(eventName)) out[eventName].push(unsupportedHook(eventName, matcher))
          continue
        }
        if (h.type === "prompt" && typeof h.prompt === "string") {
          out[eventName].push({
            type: "prompt",
            prompt: h.prompt,
            model: typeof h.model === "string" ? h.model : undefined,
            matcher,
            timeout: h.timeout,
            async: isAuthorityEvent(eventName) ? false : h.async,
            declared_event: eventName,
          })
          continue
        }
        // A configured synchronous gate must never disappear merely because
        // this adapter cannot execute its hook type.  Async hooks are
        // telemetry by contract and remain non-blocking.
        if (h.type !== "command" || typeof h.command !== "string") {
          if (!h.async || isAuthorityEvent(eventName)) out[eventName].push(unsupportedHook(eventName, matcher))
          continue
        }
        const cmd = h.command
          .replace(/"\$CLAUDE_PROJECT_DIR"/g, projectRoot)
          .replace(/\$CLAUDE_PROJECT_DIR/g, projectRoot)
          .replace(/"\$CLAUDE_PLUGIN_ROOT"/g, projectRoot)
          .replace(/\$CLAUDE_PLUGIN_ROOT/g, projectRoot)
          .replace(/"\$\{CLAUDE_PLUGIN_ROOT\}"/g, projectRoot)
          .replace(/\$\{CLAUDE_PLUGIN_ROOT\}/g, projectRoot)
          // Only unwrap a command that is ENTIRELY one quoted path (legacy `""/…`
          // form). Never strip quotes that are shell syntax (e.g. a trailing
          // `echo "…"`), or `bash -c` breaks on unbalanced quotes.
          .replace(/^"([^"]*)"$/, "$1")
        out[eventName].push({
          type: "command",
          command: cmd,
          matcher,
          timeout: h.timeout,
          // An event that can authorize a tool call is a gate even if its
          // configuration incorrectly asks for fire-and-forget execution.
          async: isAuthorityEvent(eventName) ? false : h.async,
          declared_event: eventName,
        })
      }
    }
  }
  return out
}

const SCOPED_MATCHER = /^([^()|]+)\(([^()]*)\)$/
const escapeRegex = (s: string) => s.replace(/[.*+?^${}()|[\]\\\/-]/g, "\\$&")

/** Split on `|` outside parentheses: `Bash(a*)|Bash(b*)` -> two alternatives. */
function matcherAlternatives(matcher: string): string[] {
  const parts: string[] = []
  let depth = 0
  let start = 0
  for (let i = 0; i < matcher.length; i++) {
    const c = matcher[i]
    if (c === "(") depth++
    else if (c === ")") depth--
    else if (c === "|" && depth === 0) {
      parts.push(matcher.slice(start, i))
      start = i + 1
    }
  }
  parts.push(matcher.slice(start))
  return parts
}

/**
 * The regex a matcher stands for; port of matcher_expression in scripts/dual-cli/hooks.py.
 * `Tool(command)` is a command-scoped glob (literal text, every `*` a wildcard): read as a plain regex,
 * `Bash(git commit*)` was a group that never matched, so the commit gates never ran in OpenCode (SE-392).
 * Any other alternative mixes regular expressions (`.*`, `A|B`) and glob stars.
 */
export function matcherExpression(matcher: string): string {
  if (matcher === "*") return ".*"
  const out = matcherAlternatives(matcher).map((part) => {
    const scoped = SCOPED_MATCHER.exec(part)
    if (scoped) return `${escapeRegex(scoped[1])}\\(${scoped[2].split("*").map(escapeRegex).join(".*")}\\)`
    return part.replace(/(?<!\.)\*/g, ".*")
  })
  return out.length === 1 ? out[0] : out.map((p) => `(?:${p})`).join("|")
}

/** Tope del matcher (L12): sale de la configuración y se compila como expresión regular. */
const MAX_MATCHER_LENGTH = 512

/**
 * Cuantificador ilimitado (`*`, `+`, `{n,…}`) sobre un grupo que ya contiene otro: `(a+)+`.
 * Es la forma de la vuelta atrás exponencial (L12). Heurística conservadora: no ve
 * alternancias solapadas como `(a|a)*`. Copia de isUnsafePattern en
 * .opencode/plugins/guards/sycophancy-guard.ts (otro paquete): la paridad la fija
 * __tests__/nested-quantifier-parity.test.ts.
 */
export function hasNestedQuantifier(source: string): boolean {
  const stack: boolean[] = []
  let inner = false
  for (let i = 0; i < source.length; i++) {
    const c = source[i]
    if (c === "\\") { i++; continue }
    if (c === "[") {
      for (i++; i < source.length && source[i] !== "]"; i++) if (source[i] === "\\") i++
      continue
    }
    if (c === "(") { stack.push(inner); inner = false; continue }
    if (c === ")") {
      const groupHasQuantifier = inner
      inner = (stack.pop() ?? false) || groupHasQuantifier
      const next = source[i + 1]
      if (next === "*" || next === "+" || next === "{") {
        if (groupHasQuantifier) return true
        inner = true
      }
      continue
    }
    if (c === "*" || c === "+" || c === "{") inner = true
  }
  return false
}

/**
 * Matcher compilado. Las alternativas de comodines no pasan por RegExp: `Tool(glob)` y las que
 * solo tienen texto literal, `*`, `.` y `.*` (`Bash *a*b`, `mcp__.*`, `*.cs`). Su traducción
 * `.*a.*a…` tenía vuelta atrás polinómica sobre la orden del modelo (36 s con 100 caracteres,
 * L12, r1 P1-1). Se comprueban con `piecesIn`, lineal en la orden. El resto sigue siendo
 * expresión regular de la configuración (semántica de Claude Code), con tope de tamaño, sin
 * cuantificadores anidados, con un solo cuantificador ilimitado por alternativa y evaluada
 * solo sobre candidatos de hasta MAX_REGEX_INPUT caracteres (más largo: aplica, fallo cerrado).
 * `null` = matcher inválido: quien llama falla cerrado.
 */
/** Pieza de longitud fija; `null` = cualquier carácter (el `.` de la expresión). */
type Piece = (string | null)[]

interface CompiledMatcher {
  linear: Piece[][]
  regex: RegExp | null
}

/** Candidato más largo sobre el que se evalúa una expresión regular de la configuración. */
const MAX_REGEX_INPUT = 4096
/** Metacaracteres que sacan una alternativa de la vía lineal. */
const REGEX_META = /[\^$+?()[\]{}|\\]/

/** `Tool(glob)`: `tool(` + piezas literales + `)`. */
function scopedPieces(tool: string, glob: string): Piece[] {
  const parts = glob.toLowerCase().split("*")
  parts[0] = `${tool.toLowerCase()}(${parts[0]}`
  parts[parts.length - 1] += ")"
  return parts.map((p) => [...p])
}

/** Alternativa de comodines -> piezas separadas por `*`/`.*`; `null` si es regex de verdad. */
function wildcardPieces(part: string): Piece[] | null {
  if (REGEX_META.test(part)) return null
  const lower = part.toLowerCase()
  const pieces: Piece[] = [[]]
  for (let i = 0; i < lower.length; i++) {
    const c = lower[i]
    if (c === "*" || (c === "." && lower[i + 1] === "*")) {
      if (c === ".") i++
      pieces.push([])
      continue
    }
    pieces[pieces.length - 1].push(c === "." ? null : c)
  }
  return pieces
}

/** Cuantificadores ilimitados (`*`, `+`, `{`) fuera de clases y escapes. */
function unboundedQuantifiers(source: string): number {
  let n = 0
  for (let i = 0; i < source.length; i++) {
    const c = source[i]
    if (c === "\\") { i++; continue }
    if (c === "[") {
      for (i++; i < source.length && source[i] !== "]"; i++) if (source[i] === "\\") i++
      continue
    }
    if (c === "*" || c === "+" || c === "{") n++
  }
  return n
}

function compileMatcher(matcher: string): CompiledMatcher | null {
  if (matcher.length > MAX_MATCHER_LENGTH) return null
  if (matcher === "*") return { linear: [[[]]], regex: null }
  const linear: Piece[][] = []
  const rest: string[] = []
  for (const part of matcherAlternatives(matcher)) {
    const m = SCOPED_MATCHER.exec(part)
    const pieces = m ? scopedPieces(m[1], m[2]) : wildcardPieces(part)
    if (pieces) linear.push(pieces)
    else rest.push(part)
  }
  if (rest.length === 0) return { linear, regex: null }
  for (const part of rest) {
    const expr = matcherExpression(part)
    if (hasNestedQuantifier(expr) || unboundedQuantifiers(expr) > 1) return null
  }
  try {
    return { linear, regex: toMatcherRegex(rest.join("|")) }
  } catch {
    return null
  }
}

function toMatcherRegex(matcher: string): RegExp {
  // "s" (dotAll): a heredoc or multi-line `-m` commit must still match `Bash(git commit*)`.
  return new RegExp(matcherExpression(matcher), "is")
}

/** Primera aparición de `piece` en `text` desde `from`; -1 si no hay. O(n·|piece|). */
function findPiece(text: string, piece: Piece, from: number): number {
  if (!piece.includes(null)) return text.indexOf(piece.join(""), from)
  const last = text.length - piece.length
  outer: for (let i = from; i <= last; i++) {
    for (let j = 0; j < piece.length; j++) {
      const p = piece[j]
      if (p !== null && text[i + j] !== p) continue outer
    }
    return i
  }
  return -1
}

/**
 * ¿Aparecen las piezas en orden en `lower`? Equivale a la búsqueda sin anclar de
 * `p0.*p1.*…` con flags "is": las piezas tienen longitud fija, así que la aparición más
 * temprana de cada una deja el máximo sitio a las siguientes (voraz, de izquierda a derecha).
 */
function piecesIn(lower: string, pieces: Piece[]): boolean {
  let pos = 0
  for (const piece of pieces) {
    const at = findPiece(lower, piece, pos)
    if (at < 0) return false
    pos = at + piece.length
  }
  return true
}

/** Matcher que no se puede interpretar con seguridad (SyntaxError, tope, anidados). */
export function isInvalidMatcher(matcher: string | undefined): boolean {
  if (matcher === undefined || matcher === null || matcher === "") return false
  return typeof matcher !== "string" || compileMatcher(matcher) === null
}

export function matcherApplies(
  matcher: string | undefined,
  tool: string | null,
  payload?: string,
): boolean {
  if (!matcher) return true
  if (!tool && !payload) return true  // event hooks (UserPromptSubmit, etc.) — no tool axis
  // Same candidates as hooks._matcher_applies in the Codex core (SE-392): the tool name and, for a
  // command, the composite forms `Tool(command)`, `Tool:command`, `Tool command` that command-scoped
  // matchers (`Bash(git commit*)`) are written for. The serialized payload is a candidate only for an
  // event without a tool (UserPromptSubmit, CommandExecuteBefore). It used to be one for every tool
  // call, so a Read of `docs/Bash.md` or a Grep for `Agent` ran the Bash or Agent hooks in OpenCode only.
  const compiled = typeof matcher === "string" ? compileMatcher(matcher) : null
  // Matcher inválido: el hook aplica (fallo cerrado). Antes devolvía false y el gate no corría.
  if (!compiled) return true
  const re = compiled.regex
  const test = (c: string) => {
    if (compiled.linear.length > 0) {
      const lower = c.toLowerCase()
      if (compiled.linear.some((p) => piecesIn(lower, p))) return true
    }
    return re !== null && (c.length > MAX_REGEX_INPUT || re.test(c))
  }
  if (tool && test(tool)) return true
  const candidates: string[] = []
  if (!tool && payload) candidates.push(payload)
  let cmd: string | undefined
  try {
    const parsed = JSON.parse(payload ?? "")
    cmd = parsed?.tool_input?.command
    if (typeof cmd !== "string") cmd = undefined
  } catch {
    cmd = undefined
  }
  if (tool && cmd !== undefined) {
    candidates.push(`${tool}(${cmd})`)
    candidates.push(`${tool}:${cmd}`)
    candidates.push(`${tool} ${cmd}`)
  }
  for (const c of candidates) {
    if (test(c)) return true
  }
  return false
}

/** Switches that turn security hooks off are never inherited by a handler (gates.py: STRIPPED_ENV). */
const STRIPPED_ENV = ["SAVIA_PAT_BLOCK", "SAVIA_SHIELD_ENABLED", "SAVIA_HOOK_PROFILE"]
/** Never inherited by a prompt evaluator: a handler without `model` must not see a stale one. */
const PROMPT_ONLY_ENV = ["CLAUDE_JSON_INPUT", "SAVIA_PROMPT_HOOK_MODEL"]

function inheritedEnv(drop: string[]): Record<string, string | undefined> {
  return Object.fromEntries(Object.entries(process.env).filter(([k]) => !drop.includes(k)))
}

/** Path for a per-call stdin payload file (local, ephemeral, CRIT-001 safe). */
function stdinPayloadPath(): { path: string; cleanup: () => Promise<void> } {
  const path = `${tmpdir()}/savia-gates-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2)}.json`
  return { path, cleanup: () => rm(path, { force: true }).catch(() => {}) }
}

/**
 * Spawn a hook via Bun.spawn in its OWN process group (`detached: true`) and
 * feed the payload on stdin from a temporary file.
 *
 * Why not Bun's `$` shell? The bundled `$`/BunShell runtime does not expose a
 * killable subprocess handle, so a hook that hangs (e.g. a `curl` to a down
 * Shield daemon, an `ollama` classify) leaked a `bash` process (plus children)
 * and its pipes/FDs into the opencode process. Over hours that accumulated
 * hundreds of processes + thousands of FDs and practically blocked the session.
 *
 * `detached: true` makes the spawned `bash` a session/process-group leader, so
 * the whole tree can be killed with `process.kill(-pid, SIGKILL)` on timeout
 * (children like `ollama` stay in the group and die too).
 */
/**
 * Per-hook pid registry file. Written next to the payload so the self-heal
 * sweep can kill leaked hooks WITHOUT ptrace: sending a SIGKILL to a same-uid
 * pid is always allowed, but reading another process's `/proc/<pid>/fd/0` is
 * blocked by Yama `ptrace_scope=1`. The registry carries the hook pid itself,
 * so the sweep only needs `process.kill(pid, 0)` (allowed) to test the owner.
 */
function hookRegistryPath(owner: number, hookPid: number): string {
  return `${tmpdir()}/savia-gates-${owner}-hook-${hookPid}.json`
}

async function spawnHook(
  projectRoot: string,
  h: CommandHookEntry,
  payload: string,
  ignoreOutput: boolean,
  opts: RunOptions = {},
  extraEnv?: Record<string, string>,
): Promise<{ proc: any; pid: number; cleanup: () => Promise<void> }> {
  const { path: stdinPath, cleanup } = stdinPayloadPath()
  await writeFile(stdinPath, payload, "utf8")
  // best-effort registry: a failed write must never fail the hook spawn.
  const writeRegistry = (hookPid: number) =>
    writeFile(hookRegistryPath(process.pid, hookPid), JSON.stringify({ hookPid, owner: process.pid }), "utf8")
  try {
    // `bash -c "<command>"` runs the hook command string as shell syntax:
    // handles plain paths (shebang), `bash "..."` prefixes, redirections and
    // `||` chains that appear in settings.json.
    const proc = Bun.spawn({
      cmd: opts.wrap ? opts.wrap(h.command) : ["bash", "-c", h.command],
      cwd: projectRoot,
      // extraEnv replaces CLAUDE_JSON_INPUT: a prompt evaluator gets the rendered prompt on stdin only.
      env: extraEnv
        ? { ...inheritedEnv([...STRIPPED_ENV, ...PROMPT_ONLY_ENV]), CLAUDE_PROJECT_DIR: projectRoot, ...extraEnv }
        : { ...inheritedEnv(STRIPPED_ENV), CLAUDE_PROJECT_DIR: projectRoot, CLAUDE_JSON_INPUT: payload },
      stdin: Bun.file(stdinPath),
      stdout: ignoreOutput ? "ignore" : "pipe",
      stderr: ignoreOutput ? "ignore" : "pipe",
      detached: true,
    })
    await writeRegistry(proc.pid).catch(() => {})
    const cleanupAll = async () => {
      await cleanup()
      await rm(hookRegistryPath(process.pid, proc.pid), { force: true }).catch(() => {})
    }
    return { proc, pid: proc.pid, cleanup: cleanupAll }
  } catch (err) {
    await cleanup()
    throw err
  }
}

/** Honours the configured timeout (Claude Code default 5s, cap 30s). */
function timeoutFor(h: HookEntry): number {
  const configured = h.timeout ?? 5000
  return Math.min(configured < 1000 ? configured * 1000 : configured, 30000)
}

/**
 * Kill a hook's whole process group (spawned detached, so pid == pgid). Falls
 * back to killing the single process if the group is already gone.
 */
function killTree(pid: number): void {
  try {
    process.kill(-pid, "SIGKILL")
  } catch {
    try {
      process.kill(pid, "SIGKILL")
    } catch {
      /* already dead */
    }
  }
}

const readStreamText = (s: any): Promise<string> =>
  s ? new Response(s).text().catch(() => "") : Promise.resolve("")

/**
 * Await one hook with a hard timeout. On timeout the process GROUP is killed
 * (SIGKILL) so no `bash`/child leaks into the opencode process.
 *
 * `fireAndForget` (async hooks) spawn with stdout/stderr wired to /dev/null
 * (their output is ignored by contract) and get a generous hard cap so they
 * cannot block the caller nor accumulate FDs in opencode.
 */
async function runHookOnce(
  projectRoot: string,
  h: CommandHookEntry,
  payload: string,
  fireAndForget = false,
  opts: RunOptions = {},
  extraEnv?: Record<string, string>,
): Promise<{ exit: number; stdout: string; stderr: string; timedOut?: boolean }> {
  const { proc, pid, cleanup } = await spawnHook(projectRoot, h, payload, fireAndForget, opts, extraEnv)
  const cap = fireAndForget ? 60000 : timeoutFor(h) + 1000
  let timedOut = false
  const killTimer = setTimeout(() => {
    timedOut = true
    killTree(pid)
  }, cap)
  try {
    const [stdout, stderr, exitCode] = await Promise.all([
      readStreamText(proc.stdout),
      readStreamText(proc.stderr),
      proc.exited,
    ])
    if (timedOut) {
      return { exit: BLOCK_EXIT, stdout: "", stderr: `${h.command} timed out after ${cap}ms`, timedOut: true }
    }
    return { exit: typeof exitCode === "number" ? exitCode : 0, stdout, stderr }
  } finally {
    clearTimeout(killTimer)
    void cleanup()
  }
}

async function resolveShieldToken(h: HttpHookEntry): Promise<string> {
  if (!h.tokenEnv) return ""
  const configured = process.env[h.tokenEnv]?.trim()
  if (configured) return configured
  if (h.tokenEnv !== "SHIELD_TOKEN") return ""
  const home = process.env.HOME
  if (!home) return ""
  return (await readFile(`${home}/.savia/shield-token`, "utf8").catch(() => "")).trim()
}

async function runHttpHookOnce(
  h: HttpHookEntry,
  payload: string,
): Promise<{ exit: number; stdout: string; stderr: string }> {
  const token = await resolveShieldToken(h)
  if (!token) return { exit: BLOCK_EXIT, stdout: "", stderr: "HTTP_GATE_MISSING_TOKEN" }

  const controller = new AbortController()
  let timedOut = false
  const timer = setTimeout(() => {
    timedOut = true
    controller.abort()
  }, timeoutFor(h))
  try {
    let response: Response
    try {
      response = await Bun.fetch(h.url, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-Shield-Token": token,
        },
        body: payload,
        redirect: "error",
        signal: controller.signal,
      })
    } catch {
      return {
        exit: BLOCK_EXIT,
        stdout: "",
        stderr: timedOut ? "HTTP_GATE_TIMEOUT" : "HTTP_GATE_UNREACHABLE",
      }
    }
    if (!response.ok) {
      return { exit: BLOCK_EXIT, stdout: "", stderr: `HTTP_GATE_STATUS_${response.status}` }
    }
    let parsed: unknown
    try {
      parsed = await response.json()
    } catch {
      return {
        exit: BLOCK_EXIT,
        stdout: "",
        stderr: timedOut ? "HTTP_GATE_TIMEOUT" : "HTTP_GATE_INVALID_RESPONSE",
      }
    }
    const verdict = parsed && typeof parsed === "object"
      ? (parsed as Record<string, unknown>).verdict
      : undefined
    if (typeof verdict !== "string") {
      return { exit: BLOCK_EXIT, stdout: "", stderr: "HTTP_GATE_INVALID_RESPONSE" }
    }
    if (verdict === "ALLOW") return { exit: 0, stdout: "", stderr: "" }
    if (verdict === "BLOCK") {
      return { exit: BLOCK_EXIT, stdout: "", stderr: "HTTP_GATE_BLOCK" }
    }
    return { exit: BLOCK_EXIT, stdout: "", stderr: "HTTP_GATE_UNKNOWN_VERDICT" }
  } finally {
    clearTimeout(timer)
  }
}

/** Claude Code semantics: `$ARGUMENTS` becomes the hook input JSON; without it, the JSON is appended. */
export function renderPrompt(prompt: string, payload: string): string {
  return prompt.includes("$ARGUMENTS") ? prompt.split("$ARGUMENTS").join(payload) : `${prompt}\n\n${payload}`
}

/** True when some object in a JSON text repeats a key; JSON.parse would silently keep the last one. */
function hasDuplicateKeys(text: string): boolean {
  const scopes: (Set<string> | null)[] = []
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (c === "{") scopes.push(new Set())
    else if (c === "[") scopes.push(null)
    else if (c === "}" || c === "]") scopes.pop()
    else if (c === '"') {
      let j = i + 1
      while (j < text.length && text[j] !== '"') j += text[j] === "\\" ? 2 : 1
      const literal = text.slice(i, j + 1)
      i = j
      let k = j + 1
      while (/\s/.test(text[k] ?? "")) k++
      const scope = scopes[scopes.length - 1]
      if (text[k] !== ":" || !scope) continue
      const key = JSON.parse(literal)
      if (scope.has(key)) return true
      scope.add(key)
    }
  }
  return false
}

/** Like protocol.decode_json in the Codex core: duplicate keys and non-finite numbers are invalid. */
function strictJson(text: string): unknown {
  const value = JSON.parse(text, (_k, v) => {
    if (typeof v === "number" && !Number.isFinite(v)) throw new Error("INVALID_NUMBER")
    return v
  })
  if (hasDuplicateKeys(text)) throw new Error("DUPLICATE_KEY")
  return value
}

/** Python's s[:n]: cut by code points, never inside a surrogate pair. */
export function codePoints(s: string, n: number): string {
  return Array.from(s).slice(0, n).join("")
}

/** Port of policy.prompt_decision: the evaluator must print exactly {"ok": bool, "reason"?: string}. */
export function promptVerdict(exit: number, stdout: string): { exit: number; stdout: string; stderr: string } {
  if (exit !== 0) return { exit: BLOCK_EXIT, stdout: "", stderr: "PROMPT_HOOK_FAILURE" }
  let value: any
  try {
    value = strictJson(stdout.trim())
  } catch {
    value = undefined
  }
  if (!value || typeof value !== "object" || Array.isArray(value) || typeof value.ok !== "boolean" ||
      (value.reason !== undefined && typeof value.reason !== "string")) {
    return { exit: BLOCK_EXIT, stdout: "", stderr: "INVALID_HOOK_OUTPUT" }
  }
  if (value.ok) return { exit: 0, stdout: "", stderr: "" }
  return { exit: BLOCK_EXIT, stdout: "", stderr: `PROMPT_HOOK_BLOCK: ${codePoints(value.reason || "sin motivo", 500)}` }
}

/**
 * A `prompt` handler goes to the evaluator the operator declared when launching OpenCode
 * (SAVIA_PROMPT_HOOK_CMD: reads the rendered prompt on stdin, prints the model verdict). Same contract
 * as the Codex core (scripts/dual-cli/gates.py: _run_prompt). The evaluator is operator configuration,
 * not repo code, so it is not wrapped in the trusted-guards sandbox (it may need the network).
 * No evaluator, crash, timeout or a malformed verdict blocks (SE-392 AC6).
 */
async function runPromptHookOnce(
  projectRoot: string,
  h: PromptHookEntry,
  payload: string,
): Promise<{ exit: number; stdout: string; stderr: string }> {
  const evaluator = (process.env.SAVIA_PROMPT_HOOK_CMD ?? "").trim()
  if (!evaluator) return { exit: BLOCK_EXIT, stdout: "", stderr: "PROMPT_HOOK_UNAVAILABLE" }
  if (h.timeout !== undefined && (typeof h.timeout !== "number" || !Number.isFinite(h.timeout) || h.timeout <= 0)) {
    return { exit: BLOCK_EXIT, stdout: "", stderr: "INVALID_HOOK_CONFIGURATION" }  // gates.py: _timeout
  }
  const run = await runHookOnce(projectRoot, {
    type: "command", command: evaluator, timeout: h.timeout, declared_event: h.declared_event,
  }, renderPrompt(h.prompt, payload), false, {}, h.model !== undefined ? { SAVIA_PROMPT_HOOK_MODEL: h.model } : {})
  if (run.timedOut) return { exit: BLOCK_EXIT, stdout: "", stderr: "HOOK_TIMEOUT" }
  return promptVerdict(run.exit, run.stdout)
}

/**
 * Self-heal sweep (CRIT-001 safe, local only). Removes stale payload files and
 * kills hook processes whose savia-gates stdin payload is owned by a DEAD
 * opencode pid. Run at plugin load so every fresh opencode start cleans the
 * leftovers of crashed/hung previous instances.
 *
 * Processes owned by the CURRENT pid (or any live pid) are never touched.
 */
const PAYLOAD_TMP_RE = /savia-gates-(\d+)-\d+-[a-z0-9]+\.json/

function pidAlive(pid: number): boolean {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

const HOOK_REGISTRY_RE = /^savia-gates-(\d+)-hook-(\d+)\.json$/

export async function sweepOrphanedHooks(): Promise<{ killed: number; removed: number }> {
  const dir = tmpdir()
  let removed = 0
  let killed = 0

  await auditLog({ event: "heal-sweep-start" }).catch(() => {})

  let files: string[] = []
  try {
    files = await readdir(dir)
  } catch {
    files = []
  }

  // 1) stale payload files owned by dead pids
  for (const f of files) {
    const m = PAYLOAD_TMP_RE.exec(f)
    if (!m) continue
    const owner = Number(m[1])
    if (owner !== process.pid && !pidAlive(owner)) {
      await rm(`${dir}/${f}`, { force: true }).catch(() => {})
      removed++
    }
  }

  // 2) pid-registry files (ptrace-independent): the hook pid is recorded by
  // spawnHook, so killing a dead owner's leaked hook only needs same-uid
  // signals — no /proc/<pid>/fd readlink (blocked by Yama ptrace_scope=1).
  for (const f of files) {
    const m = HOOK_REGISTRY_RE.exec(f)
    if (!m) continue
    const owner = Number(m[1])
    const hookPid = Number(m[2])
    if (owner === process.pid || pidAlive(owner)) continue
    await rm(`${dir}/${f}`, { force: true }).catch(() => {})
    killTree(hookPid)
    killed++
  }

  // 3) hook processes whose stdin is a savia-gates payload of a dead owner.
  //    Best-effort only: readlink of a foreign /proc/<pid>/fd requires ptrace
  //    (Yama ptrace_scope=1), so this only fires for descendant processes.
  let procs: string[] = []
  try {
    procs = await readdir("/proc")
  } catch {
    procs = []
  }
  for (const p of procs) {
    if (!/^\d+$/.test(p)) continue
    const pid = Number(p)
    if (pid === process.pid) continue
    let fd0 = ""
    try {
      fd0 = await readlink(`/proc/${p}/fd/0`)
    } catch {
      continue
    }
    const m = PAYLOAD_TMP_RE.exec(fd0)
    if (!m) continue
    const owner = Number(m[1])
    if (owner === process.pid || pidAlive(owner)) continue
    killTree(pid)
    killed++
  }

  if (killed > 0 || removed > 0) {
    await auditLog({ event: "heal-sweep", killed, removed }).catch(() => {})
  }
  return { killed, removed }
}

// Exit code 2 is Claude Code's explicit hard block. Any other nonzero exit is
// still policy uncertainty and therefore fails closed in this adapter.
const BLOCK_EXIT = 2

export function parseCommandHookOutput(stdout: string, plain: "invalid" | "context" | "ignore" = "invalid"): {
  blocked: boolean
  reason?: string
  mutatedArgs?: any
  injectedContext?: string
  level?: string
} {
  const text = stdout.trim()
  if (!text) return { blocked: false }
  // Plain text (also "[TAG] ..."), not broken JSON: what starts like an object still has to parse.
  if (plain !== "invalid" && !text.startsWith("{")) {
    return plain === "context" ? { blocked: false, injectedContext: text } : { blocked: false }
  }
  let parsed: unknown
  try {
    parsed = JSON.parse(stdout)
  } catch {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  const value = parsed as Record<string, any>
  if (value.continue !== undefined && typeof value.continue !== "boolean") {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  if (value.decision !== undefined && !["approve", "block"].includes(value.decision)) {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  const specific = value.hookSpecificOutput ?? {}
  if (typeof specific !== "object" || specific === null || Array.isArray(specific)) {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  const permission = specific.permissionDecision
  if (permission !== undefined && !["allow", "deny", "ask"].includes(permission)) {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  if (value.decision === "block" || value.continue === false || permission === "deny" || permission === "ask") {
    return {
      blocked: true,
      reason: permission === "ask"
        ? "HUMAN_PERMISSION_REQUIRED"
        : String(value.reason ?? "") || "HOOK_BLOCK",
    }
  }
  const context = specific.additionalContext ?? value.injectedContext
  const mutation = specific.updatedInput ?? value.mutatedArgs
  if (context !== undefined && typeof context !== "string") {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  if (mutation !== undefined && (typeof mutation !== "object" || mutation === null || Array.isArray(mutation))) {
    return { blocked: true, reason: "INVALID_HOOK_OUTPUT" }
  }
  const level = typeof specific.saviaLevel === "string" ? specific.saviaLevel : undefined
  return { blocked: false, injectedContext: context, mutatedArgs: mutation, level }
}

export async function runHooksForEvent(
  projectRoot: string,
  hookMap: HookMap,
  event: string,
  tool: string | null,
  payload: string,
  opts: RunOptions = {},
): Promise<HookResult> {
  const result: HookResult = { blocked: false, stderr: "", stdout: "" }
  if (hookMap.__configuration__?.length) {
    result.blocked = true
    result.stderr = "INVALID_HOOK_CONFIGURATION"
    return result
  }
  const hooks = hookMap[event] || []
  for (const h of hooks) {
    // Mismo veredicto que dual-cli/hooks.py (_deny("INVALID_MATCHER")): un matcher que no se
    // puede interpretar con seguridad bloquea; antes se saltaba el hook (L12).
    if (isInvalidMatcher(h.matcher)) {
      result.blocked = true
      result.stderr = "INVALID_MATCHER"
      return result
    }
    if (!matcherApplies(h.matcher, tool, payload)) continue
    if (h.type === "unsupported") {
      result.blocked = true
      result.stderr = "UNSUPPORTED_CRITICAL_HOOK"
      return result
    }
    try {
      // `async: true` hooks are fire-and-forget (Claude Code semantics):
      // their exit code and output are ignored, and the caller never waits.
      if (h.async) {
        if (h.type === "command") void runHookOnce(projectRoot, h, payload, true, opts).catch(() => {})
        else if (h.type === "http") void runHttpHookOnce(h, payload).catch(() => {})
        // An async prompt has no reader for its verdict: nothing to run.
        continue
      }
      const { exit, stdout, stderr } = h.type === "command"
        ? await runHookOnce(projectRoot, h, payload, false, opts)
        : h.type === "prompt"
          ? await runPromptHookOnce(projectRoot, h, payload)
          : await runHttpHookOnce(h, payload)
      if (exit !== 0) {
        result.blocked = true
        result.stderr = stderr.trim() || (h.type === "command" ? `HOOK_EXIT_${exit}` : "HTTP_GATE_BLOCK")
        return result
      }
      const decision = parseCommandHookOutput(stdout, plainOutputMode(event))
      if (decision.blocked) {
        result.blocked = true
        result.stderr = decision.reason ?? "HOOK_BLOCK"
        await auditLog({ event: "hook-json-block", command: h.type === "command" ? h.command : h.type === "http" ? h.url : "prompt", reason: result.stderr })
        return result
      }
      if (decision.mutatedArgs !== undefined) result.mutatedArgs = decision.mutatedArgs
      if (decision.injectedContext !== undefined) {
        result.injectedContext = decision.injectedContext
        ;(result.contexts ??= []).push({ text: decision.injectedContext, level: decision.level })
      }
    } catch (err) {
      // Synchronous hook failures are policy uncertainty, not permission.
      result.blocked = true
      result.stderr = String(err) || "HOOK_EXECUTION_FAILED"
      return result
    }
  }
  return result
}
