import { expect, test } from "bun:test"
import { join } from "node:path"

// P2-1 de la revisión de seguridad de la PR #1672: el matcher de globs ya no es exponencial, pero cada carácter
// recorre todas las posiciones del patrón. Sin tope, `"a*"×20000` contra un nombre largo tarda segundos. Un
// patrón de más de 512 átomos no puede casar con un nombre real (≤255 bytes) salvo por sus `*`, así que se
// rechaza con INVALID_EVENT (la puerta deniega: fallo cerrado), igual en los dos gemelos.

const LIB = join(import.meta.dir, "..", "lib", "shell-targets.ts")

test("un glob de 512 átomos se acepta y uno de 513 se rechaza con INVALID_EVENT", async () => {
  const { globMatcher } = await import(LIB)
  expect(globMatcher("a".repeat(512)).test("a".repeat(512))).toBe(true)
  expect(() => globMatcher("a".repeat(513))).toThrow("INVALID_EVENT")
})

test("las estrellas seguidas cuentan como un solo átomo para el tope", async () => {
  const { globMatcher } = await import(LIB)
  expect(globMatcher("*".repeat(4000) + ".sh").test("x.sh")).toBe(true)
})

test("el patrón hostil de 20 000 pares a* se rechaza sin recorrerlo", async () => {
  const { globMatcher } = await import(LIB)
  expect(() => globMatcher("a*".repeat(20000))).toThrow("INVALID_EVENT")
  expect(() => globMatcher("a*".repeat(257))).toThrow("INVALID_EVENT")
  expect(globMatcher("a*".repeat(256)).test("a".repeat(300))).toBe(true)
})
