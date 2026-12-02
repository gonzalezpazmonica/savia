// matcher-redos.test.ts — L12 en shell-bridge (matcherExpression).
//
// El matcher sale de .claude/settings.json (config) y se compila como RegExp; el
// texto contra el que se prueba es la orden del modelo. Dos fallos:
//   1. Matcher inválido (SyntaxError): matcherApplies devolvía false y el hook
//      de PreToolUse no corría = permitir. Python (dual-cli/hooks.py) niega.
//   2. Matcher de orden con varios `*` (`Bash(*a*a*…*b)`) se traducía a
//      `.*a.*a…`: vuelta atrás polinómica, >1 s con 60 caracteres de orden.

import { describe, expect, test } from "bun:test"
import { matcherApplies, runHooksForEvent, type HookMap } from "../lib/shell-bridge"

const cmd = (command: string) => JSON.stringify({ tool_input: { command } })

describe("matcher inválido o desmesurado: fallo cerrado", () => {
  test("matcherApplies con SyntaxError aplica el hook (no lo salta)", () => {
    expect(matcherApplies("Bash(git push*", "Bash", cmd("git push --force"))).toBe(true)
    expect(matcherApplies("Edit[", "Read", cmd("x"))).toBe(true)
  })

  test("runHooksForEvent bloquea con INVALID_MATCHER", async () => {
    const map: HookMap = {
      PreToolUse: [{ type: "unsupported", matcher: "Bash(git push*", declared_event: "PreToolUse" }],
    }
    // El hook es «unsupported» para no lanzar procesos: con matcher válido que casa
    // también bloquea; lo que se prueba es que el matcher roto no lo salta.
    const r = await runHooksForEvent("/nonexistent", map, "PreToolUse", "Bash", cmd("git push --force"))
    expect(r.blocked).toBe(true)
    expect(r.stderr).toBe("INVALID_MATCHER")
  })

  test("matcher de más de 512 caracteres: INVALID_MATCHER", async () => {
    const map: HookMap = {
      PreToolUse: [{ type: "unsupported", matcher: "Bash(" + "x".repeat(600) + "*)", declared_event: "PreToolUse" }],
    }
    const r = await runHooksForEvent("/nonexistent", map, "PreToolUse", "Bash", cmd("ls"))
    expect(r.stderr).toBe("INVALID_MATCHER")
  })

  test("matcher con cuantificadores anidados: INVALID_MATCHER", async () => {
    const map: HookMap = {
      PreToolUse: [{ type: "unsupported", matcher: "(B+)+$", declared_event: "PreToolUse" }],
    }
    const r = await runHooksForEvent("/nonexistent", map, "PreToolUse", "Read", "{}")
    expect(r.stderr).toBe("INVALID_MATCHER")
  })
})

describe("matcher de orden con varios comodines: coste lineal", () => {
  test("Bash(*a*a*a*a*a*a*b) contra 50 «a» tarda menos de 100 ms y no casa", () => {
    const t0 = performance.now()
    expect(matcherApplies("Bash(*a*a*a*a*a*a*b)", "Bash", cmd("a".repeat(50)))).toBe(false)
    expect(performance.now() - t0).toBeLessThan(100)
  })

  test("orden de 200 000 caracteres con el mismo matcher: menos de 100 ms", () => {
    const t0 = performance.now()
    expect(matcherApplies("Bash(*a*a*a*a*a*a*b)", "Bash", cmd("a".repeat(200_000) + "b"))).toBe(true)
    expect(performance.now() - t0).toBeLessThan(100)
  })
})

describe("semántica conservada (paridad con matcher_expression)", () => {
  test.each([
    ["Bash(git commit*)", "Bash", "git commit -m x", true],
    ["Bash(git commit*)", "Bash", "GIT COMMIT -m x", true],
    ["Bash(git commit*)", "Bash", "git commit <<EOF\nlinea\nEOF", true],
    ["Bash(git commit*)", "Bash", "git status", false],
    ["Bash(git commit*)", "Bash", "echo 1 && git commit -m y", false],
    ["Bash(bash*memory-store*save*)", "Bash", "bash scripts/memory-store.sh save k", true],
    ["Bash(bash*memory-store*save*)", "Bash", "bash scripts/memory-store.sh recall", false],
    ["Bash(git push*)|Bash(git commit*)", "Bash", "git push origin x", true],
    ["Edit|Write", "Write", "", true],
    ["Edit|Write", "Read", "", false],
    ["mcp__.*", "mcp__vaults__read", "", true],
    ["Bash*", "Bash", "", true],
    ["Bash(a.b*)", "Bash", "aXb", false],
    ["Bash(a.b*)", "Bash", "a.b c", true],
    ["*", "Anything", "", true],
  ])("%s · %s · %j → %s", (matcher, tool, command, expected) => {
    expect(matcherApplies(matcher, tool, cmd(command))).toBe(expected)
  })
})

// Revisión r1, P1-1: el mismo ReDoS seguía vivo en las alternativas sin la forma
// `Tool(glob)` (`Bash *a*…*b` se prueba contra `Bash <orden>`: 36 s con 100 «a»), en
// su forma regex `.*a.*…` y en el matcher real de FileChanged `*.cs|*.py|…`
// (cuadrático: 2,7 s con 20 000 caracteres de carga útil).
describe("alternativas sin paréntesis: coste lineal (r1 P1-1)", () => {
  const fast = (matcher: string, tool: string | null, payload: string, expected: boolean) => {
    const t0 = performance.now()
    expect(matcherApplies(matcher, tool, payload)).toBe(expected)
    expect(performance.now() - t0).toBeLessThan(100)
  }

  test("Bash *a*a*a*a*a*a*b contra 100 «a»: menos de 100 ms y no casa", () => {
    fast("Bash *a*a*a*a*a*a*b", "Bash", cmd("a".repeat(100)), false)
  })

  test("Bash .*a.*a.*a.*a.*a.*a.*b contra 100 «a»: menos de 100 ms y no casa", () => {
    fast("Bash .*a.*a.*a.*a.*a.*a.*b", "Bash", cmd("a".repeat(100)), false)
  })

  test("Bash *a*a*a*a*a*a*b contra 200 000 «a» + b: menos de 100 ms y casa", () => {
    fast("Bash *a*a*a*a*a*a*b", "Bash", cmd("a".repeat(200_000) + "b"), true)
  })

  test("matcher real *.cs|*.py|… contra 20 000 caracteres sin herramienta: menos de 100 ms", () => {
    const real = "*.cs|*.py|*.ts|*.tsx|*.js|*.jsx|*.go|*.java|*.rs|*.rb|*.php"
    fast(real, null, JSON.stringify({ file_path: "a".repeat(20_000) }), false)
    fast(real, null, JSON.stringify({ file_path: "a".repeat(20_000) + ".py" }), true)
  })

  test("regex con dos cuantificadores ilimitados en una alternativa: INVALID_MATCHER", async () => {
    const map: HookMap = {
      PreToolUse: [{ type: "unsupported", matcher: "Bash [a-z]+a[a-z]+b", declared_event: "PreToolUse" }],
    }
    const r = await runHooksForEvent("/nonexistent", map, "PreToolUse", "Read", "{}")
    expect(r.stderr).toBe("INVALID_MATCHER")
  })

  test("regex con un cuantificador y candidato de más de 4096 caracteres: aplica sin evaluarla", () => {
    fast("Bash [a-z]+b", "Bash", cmd("a".repeat(200_000)), true)
  })

  test.each([
    ["*.cs|*.py", null, '{"file_path":"src/x.cs"}', true],
    ["*.cs|*.py", null, '{"file_path":"src/x.md"}', false],
    ["*.cs", null, "cs", false],
    ["*.cs", null, "xCS", true],
    ["Bash *git*", "Bash", cmd("echo; git status"), true],
    ["Bash *git*", "Bash", cmd("echo"), false],
    ["Bash .*a.*b", "Bash", cmd("x\naYb"), true],
    ["Bash .*a.*b", "Bash", cmd("xbYa"), false],
    ["Bash .**", "Bash", cmd("x"), true],
    ["mcp__.*|WebFetch", "WEBFETCH", "", true],
    ["Bash [a-z]+b", "Bash", cmd("zzb"), true],
    ["Bash [a-z]+b", "Bash", cmd("ZZ9"), false],
  ])("paridad: %s · %s · %j → %s", (matcher, tool, payload, expected) => {
    expect(matcherApplies(matcher as string, tool as string | null, payload as string)).toBe(expected as boolean)
  })
})
