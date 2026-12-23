import { expect, test } from "bun:test"
import { isNativeTwin } from "../lib/gates"

// El puente no ejecuta el gemelo bash de una regla nativa, tampoco su registro con argumentos (SE-462).
test("el gemelo nativo se reconoce con y sin argumentos", () => {
  const base = '"$CLAUDE_PROJECT_DIR"/.opencode/hooks/'
  expect(isNativeTwin(`${base}dome-guard.sh`)).toBe(true)
  expect(isNativeTwin(`${base}dome-guard.sh --solo-retransmision`)).toBe(true)
  expect(isNativeTwin(`${base}mcp-effect-guard.sh`)).toBe(true)
  expect(isNativeTwin(`${base}block-force-push.sh`)).toBe(false)
  expect(isNativeTwin(`${base}otro-dome-guard.sh --solo-retransmision`)).toBe(false)
})
