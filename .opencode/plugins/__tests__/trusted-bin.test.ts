import { test, expect } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { trustedBin, trustedDirs } from "../lib/trusted-bin.ts";

test("trustedDirs: por defecto descarta directorios que el usuario puede escribir", () => {
  const dirs = trustedDirs({});
  expect(dirs.length).toBeGreaterThan(0);
  expect(dirs.some((d) => d.startsWith(tmpdir()))).toBe(false);
});

test("trustedBin: no encuentra un binario que solo está en un directorio escribible del PATH", () => {
  const d = mkdtempSync(join(tmpdir(), "tb-unit-"));
  writeFileSync(join(d, "savia-solo-aqui"), "#!/bin/sh\n");
  chmodSync(join(d, "savia-solo-aqui"), 0o755);
  expect(trustedBin("savia-solo-aqui", { PATH: `${d}:/usr/bin` }, "linux")).toBeNull();
});

test("trustedBin: SAVIA_TRUSTED_BIN_DIRS explícito se acepta tal cual", () => {
  const d = mkdtempSync(join(tmpdir(), "tb-unit-"));
  mkdirSync(d, { recursive: true });
  writeFileSync(join(d, "git"), "#!/bin/sh\n");
  chmodSync(join(d, "git"), 0o755);
  expect(trustedBin("git", { SAVIA_TRUSTED_BIN_DIRS: d }, "linux")).toBe(join(d, "git"));
});

test("trustedBin: resuelve git y bash del sistema", () => {
  expect(trustedBin("bash", {}, "linux")).toMatch(/^\/(usr\/)?bin\/bash$/);
});

test("trustedBin: en Windows no hay lista de confianza", () => {
  expect(trustedBin("git", {}, "win32")).toBeNull();
});
