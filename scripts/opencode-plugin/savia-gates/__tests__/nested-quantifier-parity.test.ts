// nested-quantifier-parity.test.ts — revisión r1, P2-3 (L12).
//
// La heurística de cuantificadores anidados vive en dos paquetes que no comparten
// código en tiempo de ejecución: hasNestedQuantifier (shell-bridge, matchers de
// .claude/settings.json) e isUnsafePattern (sycophancy-guard, patrones
// anti-adulación). Este test fija que dicen lo mismo con los mismos casos; si una
// copia cambia sin la otra, falla («Guards TS divergen»).

import { describe, expect, test } from "bun:test"
import { hasNestedQuantifier } from "../lib/shell-bridge"
import { isUnsafePattern } from "../../../../.opencode/plugins/guards/sycophancy-guard"

const CASES: [string, boolean][] = [
  ["(a+)+", true],
  ["(a*)*", true],
  ["(\\w+\\s?)+", true],
  ["((a+)b)+", true],
  ["(a+){2,}", true],
  ["(?:x(?:y+))*", true],
  ["((a+))", false],
  ["(a+)", false],
  ["(ab)+", false],
  ["a+b+c*", false],
  ["[(a+)]+", false],
  ["\\(a+\\)+", false],
  ["(a|a)*", false],
  ["(a+)b(c)+", false],
  ["((a+)b)(c)+", false],
  [".*", false],
  ["", false],
]

describe("hasNestedQuantifier e isUnsafePattern dicen lo mismo", () => {
  test.each(CASES)("%s → %s", (source, expected) => {
    expect(hasNestedQuantifier(source)).toBe(expected)
    expect(isUnsafePattern(source)).toBe(expected)
  })
})
