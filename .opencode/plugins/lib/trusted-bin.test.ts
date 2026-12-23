import { test, expect, afterAll } from "bun:test";
import { mkdtempSync, writeFileSync, chmodSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { trustedBin, trustedBinDirs } from "./trusted-bin.ts";

// Paridad con .claude/hooks/lib/safe-env.sh: binarios solo de directorios del sistema que el usuario no
// puede escribir; SAVIA_TRUSTED_BIN_DIRS sustituye la lista y se acepta tal cual.

const roots: string[] = [];
afterAll(() => { for (const d of roots) rmSync(d, { recursive: true, force: true }); });
const isRoot = typeof process.getuid === "function" && process.getuid() === 0;

function binDir(): string {
  const d = mkdtempSync(join(tmpdir(), "tb-"));
  roots.push(d);
  writeFileSync(join(d, "git"), "#!/bin/sh\nexit 0\n");
  chmodSync(join(d, "git"), 0o755);
  return d;
}

test("sin SAVIA_TRUSTED_BIN_DIRS, el PATH heredado no cuenta: un directorio temporal nunca es de confianza", () => {
  const d = binDir();
  expect(trustedBinDirs({ PATH: `${d}:/usr/bin` })).not.toContain(d);
  expect(trustedBin("git", { PATH: `${d}:/usr/bin` })).not.toBe(join(d, "git"));
});

test("la lista por defecto descarta directorios escribibles por el usuario", () => {
  for (const d of trustedBinDirs({})) {
    if (!isRoot) expect(d.startsWith(tmpdir())).toBe(false);
    expect(d.startsWith("/")).toBe(true);
  }
});

test("un directorio de la lista por defecto que el usuario puede escribir se descarta", () => {
  const d = binDir();
  const dirs = trustedBinDirs({}, `${d}:/usr/bin`);
  if (isRoot) expect(dirs).toContain(d);
  else expect(dirs).toEqual(["/usr/bin"]);
});

test("SAVIA_TRUSTED_BIN_DIRS explícito se acepta tal cual (decisión de la operadora)", () => {
  const d = binDir();
  expect(trustedBinDirs({ SAVIA_TRUSTED_BIN_DIRS: d })).toEqual([d]);
  expect(trustedBin("git", { SAVIA_TRUSTED_BIN_DIRS: d })).toBe(join(d, "git"));
});

test("binario ausente: null", () => {
  const d = binDir();
  expect(trustedBin("no-existe-savia", { SAVIA_TRUSTED_BIN_DIRS: d })).toBeNull();
});

test("entradas relativas o inexistentes se ignoran; si no queda ninguna, /usr/bin:/bin", () => {
  expect(trustedBinDirs({ SAVIA_TRUSTED_BIN_DIRS: "relativo:/no/existe/savia" })).toEqual(["/usr/bin", "/bin"]);
});
