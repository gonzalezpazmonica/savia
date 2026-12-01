// guard-blocks-mutantes.test.ts — auditoría de mutación de #1647 (1e22d1fc4), lado TS.
// Mata los supervivientes de guard-blocks.test.ts y se510-guard-blocks.test.ts en
// lib/guard-blocks.ts, lib/before-guards.ts y config/guard-ts-parity.json.
// Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md (AC-4, AC-7),
//      docs/evidence/mutacion/pr1647-se510-bloqueos.md.
import { test, expect } from "bun:test";
import { mkdtempSync, readFileSync, writeFileSync, chmodSync } from "node:fs";
import { createHmac } from "node:crypto";
import { fileURLToPath } from "node:url";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { recordGuardBlock } from "../lib/guard-blocks.ts";
import { BEFORE_GUARDS } from "../lib/before-guards.ts";

const PARITY = fileURLToPath(new URL("../../../config/guard-ts-parity.json", import.meta.url));
const bash = (command: string) => ({ tool: "bash", args: { command } }) as any;

function withLog(fn: (log: string, key: string) => void) {
  const d = mkdtempSync(join(tmpdir(), "se510-mut-"));
  const log = join(d, "blocks.jsonl");
  const key = join(d, "k");
  process.env.SAVIA_GUARD_BLOCKS_LOG = log;
  process.env.SAVIA_GUARD_BLOCKS_KEY = key;
  delete process.env.SAVIA_GUARD_LOG_INPUT;
  try {
    fn(log, key);
  } finally {
    delete process.env.SAVIA_GUARD_BLOCKS_LOG;
    delete process.env.SAVIA_GUARD_BLOCKS_KEY;
  }
}

test("T04: cmd_hmac es el HMAC-SHA256 de la orden bloqueada con la clave local (mismo formato que bash)", () => {
  withLog((log, key) => {
    writeFileSync(key, "f".repeat(64));
    chmodSync(key, 0o600);
    const cmd = "git push --force origin main";
    expect(recordGuardBlock(new Error("BLOCKED [force-push]: no"), bash(cmd), {})).toBe(true);
    const row = JSON.parse(readFileSync(log, "utf8").trim());
    expect(row.cmd_hmac).toBe(createHmac("sha256", "f".repeat(64)).update(cmd).digest("hex"));
    // Negativo: otra orden da otro HMAC (no se firma una constante).
    expect(row.cmd_hmac).not.toBe(createHmac("sha256", "f".repeat(64)).update("").digest("hex"));
  });
});

// Defecto hallado en la auditoría: el corredor TS mandaba siempre {command}, y un bloqueo de
// edit/write (tdd-gate, block-gitignored-references…) firmaba la constante {"command": ""}:
// todos esos bloqueos compartían cmd_hmac y el opt-in guardaba '{"command": ""}'. El hook bash
// (command_of) firma la ruta del fichero; el TS tiene que dar la misma línea.
test("defecto: un bloqueo de edit firma la ruta del fichero, como en bash", () => {
  withLog((log, key) => {
    writeFileSync(key, "e".repeat(64));
    chmodSync(key, 0o600);
    process.env.SAVIA_GUARD_LOG_INPUT = "1";
    try {
      const edit = (filePath: string) => ({ tool: "edit", args: { filePath } }) as any;
      expect(recordGuardBlock(new Error("BLOCKED [tdd-gate]: sin test"), edit("/w/src/a.ts"), {})).toBe(true);
      expect(recordGuardBlock(new Error("BLOCKED [tdd-gate]: sin test"), edit("/w/src/b.ts"), {})).toBe(true);
    } finally {
      delete process.env.SAVIA_GUARD_LOG_INPUT;
    }
    const [a, b] = readFileSync(log, "utf8").trim().split("\n").map((l) => JSON.parse(l));
    expect(a.tool).toBe("edit");
    expect(a.input).toBe("/w/src/a.ts");
    expect(a.cmd_hmac).toBe(createHmac("sha256", "e".repeat(64)).update("/w/src/a.ts").digest("hex"));
    expect(b.cmd_hmac).not.toBe(a.cmd_hmac);
  });
});

test("B01/C01: cada guard portado en la paridad está en BEFORE_GUARDS con ese nombre", () => {
  const ported: Record<string, string> = JSON.parse(readFileSync(PARITY, "utf8")).ported;
  const names = new Set(BEFORE_GUARDS.map((g: any) => g.name));
  const missing = Object.entries(ported).filter(([, ts]) => !names.has(ts));
  expect(missing).toEqual([]);
  expect(Object.keys(ported).length).toBeGreaterThan(0);
});
