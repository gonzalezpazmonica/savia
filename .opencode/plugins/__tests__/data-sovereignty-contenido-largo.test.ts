import { test, expect, beforeEach, afterEach } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, cpSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";
import { dataSovereigntyGate } from "../guards/data-sovereignty-gate.ts";

// Paridad TS de tests/test-guards-contenido-largo.bats: el clasificador recibe el texto entero y, si no
// le cabe en el plazo, se bloquea con un mensaje claro. Modelo local sustituido por un doble.

const REPO = resolve(import.meta.dir, "../../..");
const ID = ["12345", "678Z"].join("");
const SAVED = ["CLAUDE_PROJECT_DIR", "SAVIA_TRUSTED_BIN_DIRS", "FAKE_DELAY"] as const;
let ws: string;
let saved: Record<string, string | undefined>;

beforeEach(() => {
  saved = Object.fromEntries(SAVED.map((k) => [k, process.env[k]]));
  const t = mkdtempSync(join(tmpdir(), "dsg-largo-"));
  ws = join(t, "ws");
  const bin = join(t, "bin");
  for (const d of [join(ws, "docs"), join(ws, "scripts"), bin]) mkdirSync(d, { recursive: true });
  spawnSync("git", ["init", "-q", ws]);
  cpSync(join(REPO, "config"), join(ws, "config"), { recursive: true });
  for (const f of ["sovereignty-classify.sh", "sovereignty-decide.sh"]) {
    copyFileSync(join(REPO, "scripts", f), join(ws, "scripts", f));
  }
  writeFileSync(join(bin, "curl"), `#!/usr/bin/env python3
import json, os, sys, time
a = sys.argv[1:]
url = " ".join(a)
if "/api/tags" in url:
    print("{}"); sys.exit(0)
prompt = json.loads(a[a.index("-d") + 1])["prompt"]
delay, limit_s = float(os.environ.get("FAKE_DELAY", "0")), float(a[a.index("--max-time") + 1])
time.sleep(min(delay, limit_s))
if delay > limit_s:
    sys.exit(28)
hit = "MARCA privada" in prompt
print(json.dumps({"response": json.dumps({"label": "confidential" if hit else "public", "confidence": 0.9, "evidence": "MARCA privada" if hit else ""}), "prompt_eval_count": 100}))
`);
  chmodSync(join(bin, "curl"), 0o755);
  process.env.CLAUDE_PROJECT_DIR = ws;
  process.env.SAVIA_TRUSTED_BIN_DIRS = `${bin}:/usr/bin:/bin`;
  delete process.env.FAKE_DELAY;
});

afterEach(() => {
  for (const k of SAVED) {
    if (saved[k] === undefined) delete process.env[k];
    else process.env[k] = saved[k];
  }
});

function text(size: number, where: "ini" | "med" | "fin", datum: string): string {
  const fill = "texto neutro de relleno para la prueba. ".repeat(size / 40 + 1).slice(0, size);
  const pos = where === "ini" ? 0 : where === "med" ? size / 2 : size;
  return `${fill.slice(0, pos)}\n${datum}\n${fill.slice(pos)}`;
}
const write = (content: string) =>
  dataSovereigntyGate({ tool: "write" } as any, { args: { filePath: join(ws, "docs/a.md"), content } } as any);

for (const where of ["ini", "med", "fin"] as const) {
  test(`dato en ${where} de un texto largo: bloquea`, async () => {
    await expect(write(text(45000, where, ID))).rejects.toThrow("BLOCKED");
    await expect(write(text(45000, where, "MARCA privada"))).rejects.toThrow("BLOCKED");
  }, 60000);
}

test("texto largo sin datos pasa", async () => {
  await write(text(45000, "fin", "nada"));
}, 60000);

test("lo que no cabe en el plazo se bloquea y lo dice", async () => {
  process.env.FAKE_DELAY = "4";
  await expect(write(text(200000, "fin", "nada"))).rejects.toThrow("no se pudo clasificar en el tiempo");
}, 60000);

// Una sola llamada agota su máximo (15 s), menor que el plazo total: no es un veredicto «dudoso».
test("un tramo que agota el tiempo del modelo bloquea", async () => {
  process.env.FAKE_DELAY = "30";
  await expect(write(text(45000, "fin", "nada"))).rejects.toThrow("no se pudo clasificar en el tiempo");
}, 60000);
