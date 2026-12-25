// Topes del listado del guard de cúpulas en el gemelo TypeScript: por encima se frena. El listado se
// inventa (no se crean ficheros) y la regla no tiene ninguna opción para cambiar el tope.
import { afterAll, beforeAll, describe, expect, mock, test } from "bun:test"
import * as fs from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

const real = { ...fs }
let fake: { dir: string; n: number; regular: boolean } | null = null

mock.module("node:fs", () => ({
  ...real,
  opendirSync: (path: string, ...rest: unknown[]) => {
    if (!fake || path !== fake.dir) return (real.opendirSync as Function)(path, ...rest)
    const { n, regular } = fake
    let i = 0
    return {
      readSync: () => (i < n ? { name: `f${i++}`, isFile: () => regular } : null),
      closeSync: () => {},
    }
  },
}))

const { decidePayload } = await import("../lib/dome-guard.ts")

// Los mismos números que en el código: si cambian allí, estas pruebas lo ven.
const source = real.readFileSync(new URL("../lib/dome-guard.ts", import.meta.url), "utf8")
const constant = (name: string) => Number(source.match(new RegExp(`const ${name} = ([0-9_]+)`))![1].replaceAll("_", ""))
const MAX_LISTED = constant("MAX_LISTED")
const MAX_ENTRIES = constant("MAX_ENTRIES")

let base = ""
beforeAll(() => {
  base = real.realpathSync(real.mkdtempSync(join(tmpdir(), "dome-caps-")))
  for (const d of ["ws/vaults/Cup", "ws/projects/savia-vaults", "logs"]) real.mkdirSync(join(base, d), { recursive: true })
  real.writeFileSync(
    join(base, "ws/projects/savia-vaults/savia-vaults.domes.json"),
    JSON.stringify({ version: 1, domes: { Cup: { name: "Cup", path: join(base, "ws/vaults/Cup"), confidentiality: "N2" } } }),
  )
})
afterAll(() => {
  fake = null
  real.rmSync(base, { recursive: true, force: true })
})

function grep(n: number, regular: boolean): string {
  const ws = join(base, "ws")
  const dir = join(base, "logs")
  fake = { dir, n, regular }
  const payload = JSON.stringify({ tool_name: "Grep", tool_input: { pattern: "x", path: dir }, cwd: ws, session_id: "s" })
  return decidePayload(payload, ws, {}).decision
}

describe("dome-guard: topes por directorio", () => {
  test("por encima del tope total se frena", () => {
    expect(grep(MAX_LISTED, true)).toBe("pass")
    expect(grep(MAX_LISTED + 1, true)).not.toBe("pass")
  })

  test("por encima del tope de enlaces y directorios se frena", () => {
    expect(grep(MAX_ENTRIES, false)).toBe("pass")
    expect(grep(MAX_ENTRIES + 1, false)).not.toBe("pass")
  })
})
