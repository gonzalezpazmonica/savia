import { afterEach, expect, test } from "bun:test"
import { chmod, mkdtemp, mkdir, readFile, readdir, rm, stat, symlink, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { dirname, join, resolve } from "node:path"
import { fileURLToPath } from "node:url"
import { SaviaGates } from "../index"
import { auditLog } from "../lib/audit"

// Tras un bloqueo por repetición, ni el registro del plugin ni el estado del contador guardan la
// orden; ficheros 600 y directorios 700. Datos inventados.

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), "../../../..")
const TOKEN = "tok-inventado-7f3a9c"
const roots: string[] = []
const savedEnv = { ...process.env }

afterEach(async () => {
  process.env = { ...savedEnv }
  for (const r of roots.splice(0)) await rm(r, { recursive: true, force: true })
})

const mode = async (p: string) => (await stat(p)).mode & 0o777

async function temp(): Promise<string> {
  const root = await mkdtemp(join(tmpdir(), "savia-repeat-"))
  roots.push(root)
  return root
}

async function workspace(): Promise<any> {
  const root = await temp()
  await mkdir(join(root, ".claude"), { recursive: true })
  await mkdir(join(root, "home"))
  await symlink(join(REPO, ".claude/hooks"), join(root, ".claude/hooks"))
  await symlink(join(REPO, "scripts"), join(root, "scripts"))
  const command = "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/repeat-tool-guard.sh"
  await writeFile(join(root, ".claude/settings.json"), JSON.stringify({
    hooks: { PreToolUse: [{ matcher: "*", hooks: [{ type: "command", command }] }] },
  }))
  await Bun.$`git -C ${root} init -q -b agent/x`.quiet()
  process.env.HOME = join(root, "home")
  process.env.CLAUDE_PROJECT_DIR = root
  process.env.SAVIA_AUDIT_DIR = join(root, "audit")
  process.env.SAVIA_PLUGIN_DIR = join(root, "manifest")
  const hooks: any = await SaviaGates({ $: Bun.$, directory: root } as any)
  return { root, hooks }
}

type Call = [args: Record<string, unknown>, session?: string, tool?: string]

async function verdicts(calls: Call[]): Promise<string> {
  const { hooks } = await workspace()
  let out = ""
  for (const [args, sessionID = "s", tool = "bash"] of calls) {
    try {
      await hooks["tool.execute.before"]({ tool, sessionID, callID: "c" }, { args: { ...args } })
      out += "P"
    } catch {
      out += "B"
    }
  }
  return out
}

test("secuencias en el plugin: el veredicto es el de siempre", async () => {
  const a: Call = [{ command: "ls /tmp" }]
  const b: Call = [{ command: "pwd" }]
  const s = (id: string): Call => [{ command: "ls /tmp" }, id]
  expect(await verdicts([a, a, a, a])).toBe("PPBB")
  expect(await verdicts([a, a, b, a, a, a])).toBe("PPPPPB")
  expect(await verdicts([s("a"), s("b"), s("a"), s("b"), s("a"), s("b")])).toBe("PPPPBB")
  expect(await verdicts([[{ command: "ls  /tmp", description: "x" }], [{ command: "ls /tmp " }],
    [{ command: "ls /tmp", timeout: 9 }]])).toBe("PPB")
  expect(await verdicts([[{}], [{}], [{}]])).toBe("PPB")
  expect(await verdicts([[{}, "s", ""]])).toBe("B")
}, 60000)

test("tras el bloqueo, ni el registro ni el estado contienen la orden o el token", async () => {
  const { root, hooks } = await workspace()
  const call = () => hooks["tool.execute.before"](
    { tool: "bash", sessionID: "s", callID: "c" }, { args: { command: `deploy --key ${TOKEN}` } })
  await call()
  await call()
  await expect(call()).rejects.toThrow("Handback")

  const log = await readFile(join(root, "audit/savia-gates.jsonl"), "utf8")
  expect(log).toContain("tool-blocked")
  expect(log).not.toContain(TOKEN)
  expect(log).not.toContain("deploy --key")
  expect(await mode(join(root, "audit"))).toBe(0o700)
  expect(await mode(join(root, "audit/savia-gates.jsonl"))).toBe(0o600)
  const state = join(root, "output/loop-guard")
  expect(await mode(state)).toBe(0o700)
  for (const name of await readdir(state)) {
    expect(await mode(join(state, name))).toBe(0o600)
    expect(await readFile(join(state, name), "utf8")).not.toContain(TOKEN)
  }
})

test("registro y directorio ya abiertos se cierran al escribir", async () => {
  const dir = join(await temp(), "audit")
  await mkdir(dir)
  await writeFile(join(dir, "savia-gates.jsonl"), "{}\n")
  await chmod(dir, 0o775)
  await chmod(join(dir, "savia-gates.jsonl"), 0o664)
  process.env.SAVIA_AUDIT_DIR = dir
  await auditLog({ event: "x" })
  expect(await mode(dir)).toBe(0o700)
  expect(await mode(join(dir, "savia-gates.jsonl"))).toBe(0o600)
  expect((await readFile(join(dir, "savia-gates.jsonl"), "utf8")).trim().split("\n").length).toBe(2)
})

test("no escribe a través de un enlace: ni fichero ni directorio", async () => {
  const root = await temp()
  const target = join(root, "diana")
  await writeFile(target, "intacto")
  await mkdir(join(root, "audit"))
  await symlink(target, join(root, "audit/savia-gates.jsonl"))
  process.env.SAVIA_AUDIT_DIR = join(root, "audit")
  await auditLog({ event: "x" })
  expect(await readFile(target, "utf8")).toBe("intacto")

  await mkdir(join(root, "ajeno"))
  await symlink(join(root, "ajeno"), join(root, "enlace"))
  process.env.SAVIA_AUDIT_DIR = join(root, "enlace")
  await auditLog({ event: "x" })
  expect(await readdir(join(root, "ajeno"))).toEqual([])
})
