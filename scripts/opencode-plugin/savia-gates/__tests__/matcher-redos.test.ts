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
