// sycophancy-guard-redos.test.ts — L12 (RegExp dinámico) en sycophancy-guard.
//
// Los patrones salen de scripts/anti-adulation/regex-patterns.json, un fichero
// del repo que cualquier Edit/Write puede cambiar. Dos fallos:
//   1. Un patrón inválido lanzaba al importar el módulo: savia-foundation lo
//      importa, así que caía el plugin entero (todos los guards) = permitir.
//   2. Un patrón con cuantificadores anidados colgaba el guard en cada salida.
// Cada caso monta una copia del guard con su propio fichero de patrones.

import { test, expect, afterAll } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";

const PLUGINS = join(import.meta.dir, "..");
const dirs: string[] = [];
afterAll(() => {
  for (const d of dirs) rmSync(d, { recursive: true, force: true });
});

/** Copia el guard en un árbol temporal con el fichero de patrones dado. */
function stage(patterns: unknown): string {
  const root = mkdtempSync(join(tmpdir(), "syco-redos-"));
  dirs.push(root);
  mkdirSync(join(root, ".opencode/plugins/guards"), { recursive: true });
  mkdirSync(join(root, ".opencode/plugins/lib"), { recursive: true });
  mkdirSync(join(root, "scripts/anti-adulation"), { recursive: true });
  copyFileSync(join(PLUGINS, "guards/sycophancy-guard.ts"), join(root, ".opencode/plugins/guards/sycophancy-guard.ts"));
  copyFileSync(join(PLUGINS, "lib/hook-input.ts"), join(root, ".opencode/plugins/lib/hook-input.ts"));
  writeFileSync(join(root, "scripts/anti-adulation/regex-patterns.json"), JSON.stringify({ obvious: patterns }));
  return join(root, ".opencode/plugins/guards/sycophancy-guard.ts");
}

async function withMode<T>(mode: string, fn: () => Promise<T>): Promise<T> {
  const prev = process.env["SAVIA_ANTIADULATION_LAYER1"];
  const prevMaster = process.env["SAVIA_ANTIADULATION"];
  process.env["SAVIA_ANTIADULATION_LAYER1"] = mode;
  delete process.env["SAVIA_ANTIADULATION"];
  try {
    return await fn();
  } finally {
    if (prev === undefined) delete process.env["SAVIA_ANTIADULATION_LAYER1"];
    else process.env["SAVIA_ANTIADULATION_LAYER1"] = prev;
    if (prevMaster !== undefined) process.env["SAVIA_ANTIADULATION"] = prevMaster;
  }
}

const INPUT = { tool: "bash" } as any;

test("patrón inválido: el módulo carga (no tumba savia-foundation) y el guard falla cerrado", async () => {
  const mod = await import(stage(["["]));
  await withMode("block", async () => {
    await expect(mod.sycophancyGuard(INPUT, { output: "texto limpio" })).rejects.toThrow(/anti-adulation/i);
  });
  await withMode("shadow", async () => {
    await expect(mod.sycophancyGuard(INPUT, { output: "texto limpio" })).rejects.toThrow(/anti-adulation/i);
  });
});

test("patrón con cuantificadores anidados: se rechaza y el guard no tarda más de 100 ms", async () => {
  const mod = await import(stage(["^(a+)+$"]));
  const draft = "a".repeat(28) + "!";
  const t0 = performance.now();
  await withMode("block", async () => {
    await expect(mod.sycophancyGuard(INPUT, { output: draft })).rejects.toThrow(/anti-adulation/i);
  });
  expect(performance.now() - t0).toBeLessThan(100);
});

test.each([
  ["(a+)+", true],
  ["(a*)*b", true],
  ["(?:\\w+\\s?)+$", true],
  ["(ab)+", false],
  ["(x+){3,}", true],
  ["^[\\s¡*_]*tienes\\s+(toda\\s+la\\s+)?raz[oó]n", false],
  ["^[\\s¡*_]*absolutamente\\s*([,.!:;]|$)", false],
  ["[(a+)]+", false],
])("isUnsafePattern(%s) = %s", async (src, unsafe) => {
  const mod = await import(join(PLUGINS, "guards/sycophancy-guard.ts"));
  expect(mod.isUnsafePattern(src)).toBe(unsafe);
});

test("tope de tamaño: un patrón de más de 512 caracteres se rechaza", async () => {
  const mod = await import(stage(["^" + "x".repeat(600)]));
  await withMode("warn", async () => {
    await expect(mod.sycophancyGuard(INPUT, { output: "hola" })).rejects.toThrow(/anti-adulation/i);
  });
});

test("los patrones canónicos del repo siguen cargando y detectando", async () => {
  const mod = await import(join(PLUGINS, "guards/sycophancy-guard.ts"));
  expect(mod.detectSycophancy("Buena pregunta. X.")).not.toBeNull();
});
