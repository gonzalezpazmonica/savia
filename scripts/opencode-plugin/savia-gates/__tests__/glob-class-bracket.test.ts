import { afterEach, expect, test } from "bun:test"
import { mkdtempSync, mkdirSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { PROTECTED_GATE_PATHS } from "../lib/hook-vocabulary"
import { globMatcher, protectedTarget } from "../lib/shell-targets"

// Contra-evaluación de la PR #1782 (P2 bloqueante): monotonía respecto a main. Una clase con `]` justo tras
// `[`, `[!` o `[^` es una clase vacía y falla cerrado (INVALID_EVENT, como re.error en el gemelo Python de main).
// Leerla como fnmatch dejaba pasar `find . -name '[]x]ooks' -delete`, que main rechazaba.

const roots: string[] = []
afterEach(() => {
  for (const r of roots.splice(0)) rmSync(r, { recursive: true, force: true })
})

const PATTERNS = ["[]x]ooks", "[]h]ooks", "[!]x]ooks", "[!]h]ooks", "[^]x]ooks", "[^]h]ooks", "[]!]ooks", "[]^]ooks",
  "[]", "[!]", "[^]", "hooks[]", "[]]"]

test("globMatcher: una clase vacía o con ] inicial es INVALID_EVENT", () => {
  for (const p of PATTERNS) expect(() => globMatcher(p), p).toThrow("INVALID_EVENT")
})

test("find -name con clase de ] inicial deniega (INVALID_EVENT) en vez de pasar", () => {
  const root = mkdtempSync(join(tmpdir(), "glob-bracket-"))
  roots.push(root)
  mkdirSync(join(root, "hooks"))
  for (const p of PATTERNS)
    expect(() => protectedTarget(`find . -name '${p}' -delete`, root, root, ["hooks"]), p).toThrow("INVALID_EVENT")
})

test("las clases normales siguen casando", () => {
  expect(globMatcher("[h]ooks").test("hooks")).toBe(true)
  expect(globMatcher("[!x]ooks").test("hooks")).toBe(true)
  expect(globMatcher("[!h]ooks").test("hooks")).toBe(false)
  expect(globMatcher("[a-h]ooks").test("hooks")).toBe(true)
})

test("ninguna puerta protegida lleva corchetes", () => {
  for (const gate of PROTECTED_GATE_PATHS) expect(gate).not.toMatch(/[[\]]/)
})
