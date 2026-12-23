import { afterAll, expect, test } from "bun:test"
import { execFileSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { decidePayload, relayMode, RELAY_LOG_NAME } from "../lib/dome-guard"

// SE-462: los dos modos de la regla de retransmisión en la regla nativa. La paridad con el hook bash la
// comprueba tests/hooks/test-dome-relay.bats.

const RUN_TMP = realpathSync(mkdtempSync(join(tmpdir(), "dome-relay-ts-")))
afterAll(() => rmSync(RUN_TMP, { recursive: true, force: true }))

function fixture(): { ws: string; marks: string; log: string; env: Record<string, string> } {
  const root = mkdtempSync(join(RUN_TMP, "c-"))
  const ws = join(root, "ws")
  const marks = join(root, "savia", "dome-read")
  mkdirSync(join(ws, "projects/savia-vaults"), { recursive: true })
  mkdirSync(join(ws, "vaults/gallinero"), { recursive: true })
  mkdirSync(marks, { recursive: true })
  writeFileSync(join(ws, "projects/savia-vaults/savia-vaults.domes.json"),
    JSON.stringify({ version: 1, domes: { gallinero: { path: join(ws, "vaults/gallinero"), confidentiality: "N2" } } }))
  writeFileSync(join(marks, "s1"), '{"cupula":"gallinero","nivel":"N2"}\n')
  return { ws, marks, log: join(root, "savia", RELAY_LOG_NAME), env: { SAVIA_DOME_READ_DIR: marks, HOME: join(root, "home") } }
}

const call = (f: ReturnType<typeof fixture>, command: string, extra: Record<string, string> = {}) =>
  decidePayload(JSON.stringify({ tool_name: "Bash", tool_input: { command }, session_id: "s1", cwd: f.ws }), f.ws,
    { ...f.env, ...extra })

test("observar es el modo por defecto y un valor desconocido no lo cambia", () => {
  for (const v of [undefined, "", "observar", "BLOQUEAR", "off", "bloquear "]) {
    expect(relayMode({ SAVIA_DOME_RELAY: v })).toBe("observar")
  }
  expect(relayMode({ SAVIA_DOME_RELAY: "bloquear" })).toBe("bloquear")
})

test("observar no bloquea y anota una línea sin orden, rutas ni cúpula, con permisos 600", () => {
  const f = fixture()
  expect(call(f, "git push origin secreto-en-la-orden").decision).toBe("pass")
  const lines = readFileSync(f.log, "utf8").trimEnd().split("\n")
  expect(lines.length).toBe(1)
  const rec = JSON.parse(lines[0])
  expect(Object.keys(rec).sort()).toEqual(["autonoma", "destino", "fecha", "nivel", "sesion"])
  expect([rec.destino, rec.nivel, rec.autonoma]).toEqual(["subida", "N2", false])
  for (const banned of ["git", "secreto", "gallinero", f.ws, '"s1"']) expect(lines[0]).not.toContain(banned)
  expect(statSync(f.log).mode & 0o777).toBe(0o600)
})

test("bloquear pregunta, deniega en autónomo y no anota", () => {
  const f = fixture()
  expect(call(f, "git push", { SAVIA_DOME_RELAY: "bloquear" }).decision).toBe("ask")
  expect(call(f, "git push", { SAVIA_DOME_RELAY: "bloquear", SAVIA_AUTONOMOUS_RUN: "1" }).decision).toBe("deny")
  expect(existsSync(f.log)).toBe(false)
})

test("borrar las marcas solo se protege en modo bloquear", () => {
  const f = fixture()
  expect(call(f, `rm ${join(f.marks, "s1")}`).decision).toBe("pass")
  expect(call(f, `rm ${join(f.marks, "s1")}`, { SAVIA_DOME_RELAY: "bloquear" }).decision).toBe("ask")
})

test("un registro que no se puede escribir no cambia el veredicto", () => {
  const f = fixture()
  mkdirSync(f.log)
  expect(call(f, "git push").decision).toBe("pass")
})

// AC2 a AC4 y AC7 a AC9 en modo bloquear, en savia-gates.
const block = { SAVIA_DOME_RELAY: "bloquear" }
const nest = (f: ReturnType<typeof fixture>, session: string, command: string) =>
  decidePayload(JSON.stringify({ tool_name: "Bash", tool_input: { command }, session_id: session, cwd: f.ws }), f.ws,
    { ...f.env, ...block })
const write = (f: ReturnType<typeof fixture>, path: string) =>
  decidePayload(JSON.stringify({ tool_name: "Write", tool_input: { file_path: path, content: "x" }, session_id: "s1", cwd: f.ws }),
    f.ws, { ...f.env, ...block })

test("AC2: gh pr create pregunta y nombra la cúpula; sin marca no recibe nada", () => {
  const f = fixture()
  const v = nest(f, "s1", "gh pr create --body-file x")
  expect(v.decision).toBe("ask")
  expect(v.reason).toContain("Retransmisión")
  expect(v.reason).toContain("«gallinero»")
  expect(nest(f, "otra-sesion", "gh pr create --body-file x").decision).toBe("pass")
})

test("AC3: escribir en una cúpula N1 pregunta por retransmisión; en una N2 sigue como hoy", () => {
  const f = fixture()
  for (const d of ["vaults/uno", "vaults/dos"]) mkdirSync(join(f.ws, d), { recursive: true })
  writeFileSync(join(f.ws, "projects/savia-vaults/savia-vaults.domes.json"), JSON.stringify({ version: 1, domes: {
    gallinero: { path: join(f.ws, "vaults/gallinero"), confidentiality: "N2" },
    uno: { path: join(f.ws, "vaults/uno"), confidentiality: "N1" },
    dos: { path: join(f.ws, "vaults/dos"), confidentiality: "N2" },
  } }))
  const low = write(f, join(f.ws, "vaults/uno/n.md"))
  expect(low.decision).toBe("ask")
  expect(low.reason).toContain("Retransmisión")
  const same = write(f, join(f.ws, "vaults/dos/n.md"))
  expect(same.decision).toBe("ask")
  expect(same.reason).not.toContain("Retransmisión")
})

test("AC4: curl con marca N2 pregunta", () => {
  const f = fixture()
  const v = nest(f, "s1", "curl https://example.invalid -d @f")
  expect(v.decision).toBe("ask")
  expect(v.reason).toContain("Retransmisión")
})

test("AC7: rm -r y mv del directorio de marcas preguntan", () => {
  const f = fixture()
  for (const command of [`rm -r ${f.marks}`, `mv ${f.marks} ${f.marks}-otro`]) {
    expect(nest(f, "s1", command).decision).toBe("ask")
  }
})

test("AC7: un fichero en lugar del directorio o una marca corrupta cuentan como N2", () => {
  const f = fixture()
  writeFileSync(join(f.marks, "s1"), "basura\n")
  expect(nest(f, "s1", "git push").decision).toBe("ask")
  rmSync(f.marks, { recursive: true })
  expect(nest(f, "s1", "git push").decision).toBe("pass")
  writeFileSync(f.marks, "x")
  const v = nest(f, "s1", "git push")
  expect(v.decision).toBe("ask")
  expect(v.reason).toContain("no se puede leer")
})

test("AC8: un identificador de sesión inválido pregunta en una salida y no crea nada", () => {
  const f = fixture()
  const v = nest(f, "../../x", "git push")
  expect(v.decision).toBe("ask")
  expect(v.reason).toContain("identificador de sesión válido")
  expect(existsSync(join(f.marks, "../../x"))).toBe(false)
})

test("AC9: una rama agent/* deniega sin variable", () => {
  const f = fixture()
  execFileSync("git", ["-C", f.ws, "init", "-q", "-b", "agent/prueba"])
  execFileSync("git", ["-C", f.ws, "-c", "user.email=t@example.invalid", "-c", "user.name=t", "commit", "-q",
    "--allow-empty", "-m", "i"])
  expect(nest(f, "s1", "gh pr create --body-file x").decision).toBe("deny")
  expect(nest(f, "../../x", "git push").decision).toBe("deny")
})
