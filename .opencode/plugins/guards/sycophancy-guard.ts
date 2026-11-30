// sycophancy-guard.ts — SPEC-150 Slice 2 (TypeScript port of sycophancy-strip.sh)
//
// After-guard that detects adulation patterns in tool output (PostToolUse).
// This is a Layer 1 port: regex-only, fast (<5ms), no LLM judge involved.
// Layer 2 (sycophancy-judge agent) handles semantic detection.
//
// Master switch: SAVIA_ANTIADULATION=off disables both bash and TS guard.
// Mode:          SAVIA_ANTIADULATION_LAYER1 (shadow|warn|block, default shadow)
//
// Pattern source: scripts/anti-adulation/regex-patterns.json (canonical)
//
// Reference: SPEC-150 Slice 2 (sycophancy plugin migration)
// Reference: SPEC-192 (anti-adulation system)
// Reference: docs/rules/domain/hook-multihandler-migration.md
//
// Scope note: Slices 3-6 of SPEC-150 were descoped on 2026-06-24.
// Slice 1 probe measured FP rate = 0.00 (0%), confirming ROI < threshold
// for full migration. Only sycophancy-strip (highest semantic value) was
// migrated as Slice 2. The bash hook remains as Layer 1 fallback.

import { extractToolName, type ToolInput, type ToolOutput } from "../lib/hook-input.ts";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const DEFAULT_PATTERN_PATH = fileURLToPath(
  new URL("../../../scripts/anti-adulation/regex-patterns.json", import.meta.url),
);

/** Tope por patrón y de patrones (L12): el fichero es del repo y lo puede editar cualquier Write. */
const MAX_PATTERN_LENGTH = 512;
const MAX_PATTERNS = 200;

/**
 * Cuantificador ilimitado (`*`, `+`, `{n,…}`) aplicado a un grupo que ya contiene otro:
 * `(a+)+`, `(\w+\s?)+`. Es la forma de la vuelta atrás exponencial (L12). Heurística
 * conservadora: no ve alternancias solapadas como `(a|a)*`; el tope de entrada (200
 * caracteres) acota el resto. Gemela de hasNestedQuantifier en
 * scripts/opencode-plugin/savia-gates/lib/shell-bridge.ts; paridad en
 * scripts/opencode-plugin/savia-gates/__tests__/nested-quantifier-parity.test.ts.
 */
export function isUnsafePattern(source: string): boolean {
  const stack: boolean[] = [];
  let inner = false;
  for (let i = 0; i < source.length; i++) {
    const c = source[i];
    if (c === "\\") { i++; continue; }
    if (c === "[") {
      for (i++; i < source.length && source[i] !== "]"; i++) if (source[i] === "\\") i++;
      continue;
    }
    if (c === "(") { stack.push(inner); inner = false; continue; }
    if (c === ")") {
      const groupHasQuantifier = inner;
      inner = stack.pop() ?? false;
      const next = source[i + 1];
      if (next === "*" || next === "+" || next === "{") {
        if (groupHasQuantifier) return true;
        inner = true;
      } else if (groupHasQuantifier) {
        inner = true;
      }
      continue;
    }
    if (c === "*" || c === "+" || c === "{") inner = true;
  }
  return false;
}

/** Loads the canonical obvious-pattern set and fails closed on invalid data. */
export function loadObviousPatterns(path = DEFAULT_PATTERN_PATH): RegExp[] {
  let parsed: unknown;
  try {
    parsed = JSON.parse(readFileSync(path, "utf8"));
  } catch (error) {
    throw new Error(`Cannot load canonical anti-adulation patterns from ${path}: ${String(error)}`);
  }
  const obvious = (parsed as { obvious?: unknown })?.obvious;
  if (!Array.isArray(obvious) || obvious.length === 0 || obvious.some((value) => typeof value !== "string")) {
    throw new Error(`Canonical anti-adulation patterns at ${path} require a non-empty string array "obvious"`);
  }
  if (obvious.length > MAX_PATTERNS) {
    throw new Error(`Canonical anti-adulation patterns at ${path}: more than ${MAX_PATTERNS} patterns`);
  }
  for (const pattern of obvious as string[]) {
    if (pattern.length > MAX_PATTERN_LENGTH) {
      throw new Error(`Canonical anti-adulation regex in ${path} longer than ${MAX_PATTERN_LENGTH} characters`);
    }
    if (isUnsafePattern(pattern)) {
      throw new Error(`Canonical anti-adulation regex in ${path} has nested unbounded quantifiers: ${pattern}`);
    }
  }
  try {
    return obvious.map((pattern) => new RegExp(pattern, "i"));
  } catch (error) {
    throw new Error(`Invalid canonical anti-adulation regex in ${path}: ${String(error)}`);
  }
}

// Cargar sin lanzar al importar: savia-foundation importa este módulo y una excepción aquí
// tumbaba el plugin entero, con todos sus guards (L12). El error queda guardado y el guard
// falla cerrado en cada llamada.
let OBVIOUS_PATTERNS: RegExp[] = [];
let LOAD_ERROR: Error | null = null;
try {
  OBVIOUS_PATTERNS = loadObviousPatterns();
} catch (error) {
  LOAD_ERROR = error instanceof Error ? error : new Error(String(error));
}

// ── Types ─────────────────────────────────────────────────────────────────────
export interface SycophancyMatch {
  pattern: RegExp;
  position: number;
  category: "obvious";
}

// ── Core detection (exported for unit tests) ──────────────────────────────────

/** Scans the first 200 chars of draft for obvious adulation patterns.
 *  Returns the first match or null if clean. */
export function detectSycophancy(draft: string): SycophancyMatch | null {
  if (LOAD_ERROR) throw LOAD_ERROR; // sin patrones válidos no hay veredicto «limpio»
  const probe = draft.slice(0, 200);
  for (const rx of OBVIOUS_PATTERNS) {
    const m = probe.match(rx);
    if (m) {
      return { pattern: rx, position: m.index ?? 0, category: "obvious" };
    }
  }
  return null;
}

// ── After-guard ───────────────────────────────────────────────────────────────

export async function sycophancyGuard(
  input: ToolInput,
  output: ToolOutput,
): Promise<void> {
  // Master switch
  const master = process.env["SAVIA_ANTIADULATION"] ?? "on";
  if (master === "off") return;

  const mode = process.env["SAVIA_ANTIADULATION_LAYER1"] ?? "shadow";
  if (mode === "off") return;

  // Patrones canónicos ilegibles, inválidos o patológicos: fallo cerrado, nunca «limpio».
  if (LOAD_ERROR) {
    throw new Error(`[anti-adulation SPEC-192 L1] guard unavailable (fail-closed): ${LOAD_ERROR.message}`);
  }

  // Only inspect tool output text (PostToolUse)
  const rawOutput = output?.output;
  if (typeof rawOutput !== "string" || rawOutput.length === 0) return;

  const match = detectSycophancy(rawOutput);
  if (!match) return;

  const tool = extractToolName(input);
  const score = match.position < 50 ? 95 : 90;

  switch (mode) {
    case "shadow":
      // Telemetry only — no user-visible output. Mirrors bash shadow mode.
      // Full telemetry write (JSONL) done by bash hook; TS guard avoids
      // duplicate writes to output/anti-adulation-telemetry.jsonl.
      break;

    case "warn":
      console.warn(
        `[anti-adulation TS L1] WARN: adulation pattern detected` +
        ` (tool=${tool} pos=${match.position} score=${score} cat=${match.category})`,
      );
      break;

    case "block":
      if (score >= 85 && match.position < 50) {
        throw new Error(
          `[anti-adulation SPEC-192 L1] Adulation pattern at position ${match.position}` +
          ` (score=${score}). Regenerate without opening social validation.`,
        );
      }
      // Below block threshold: log as warn
      console.warn(
        `[anti-adulation TS L1] BELOW_BLOCK_THRESHOLD (score=${score} pos=${match.position})`,
      );
      break;

    default:
      // Unknown mode: fail-open
      break;
  }
}
