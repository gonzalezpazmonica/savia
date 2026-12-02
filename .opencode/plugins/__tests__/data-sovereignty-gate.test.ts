import { test, expect } from "bun:test";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import * as gate from "../guards/data-sovereignty-gate.ts";

// Entorno de los scripts del clasificador: PATH de confianza y sin variables que inyectan código
// (paridad con savia_safe_path). Ver también data-sovereignty-trusted-bin.test.ts (extremo a extremo).

const classifierEnv = (gate as Record<string, unknown>).classifierEnv as
  | ((src: NodeJS.ProcessEnv, platform: string) => NodeJS.ProcessEnv)
  | undefined;

test("classifierEnv existe y se exporta", () => {
  expect(typeof classifierEnv).toBe("function");
});

test("PATH del hijo = directorios de confianza, sin el directorio plantado", () => {
  const trusted = mkdtempSync(join(tmpdir(), "dsg-env-trusted-"));
  const env = classifierEnv!({ PATH: `/home/x/.local/bin:${trusted}`, SAVIA_TRUSTED_BIN_DIRS: trusted, HOME: "/home/x" }, "linux");
  expect(env.PATH).toBe(trusted);
  expect(env.HOME).toBe("/home/x");
});

test("quita BASH_ENV, ENV, PYTHONPATH, PYTHONHOME, PYTHONSTARTUP y GIT_DIR", () => {
  const src: NodeJS.ProcessEnv = {
    PATH: "/usr/bin", BASH_ENV: "/tmp/a", ENV: "/tmp/b", PYTHONPATH: "/tmp/c", PYTHONHOME: "/tmp/d",
    PYTHONSTARTUP: "/tmp/e", GIT_DIR: "/tmp/f", CLAUDE_PROJECT_DIR: "/r",
  };
  const env = classifierEnv!(src, "linux");
  for (const k of ["BASH_ENV", "ENV", "PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP", "GIT_DIR"]) expect(env[k]).toBeUndefined();
  expect(env.CLAUDE_PROJECT_DIR).toBe("/r");
  expect(src.BASH_ENV).toBe("/tmp/a"); // no muta el entorno de origen
});

test("sin directorios de confianza válidos cae a /usr/bin:/bin, nunca al PATH heredado", () => {
  const env = classifierEnv!({ PATH: "/home/x/.local/bin", SAVIA_TRUSTED_BIN_DIRS: "/no/existe" }, "linux");
  expect(env.PATH).toBe("/usr/bin:/bin");
});

test("en Windows conserva PATH (no hay lista de confianza) pero quita BASH_ENV", () => {
  const env = classifierEnv!({ PATH: "C:\\Git\\bin", BASH_ENV: "x" }, "win32");
  expect(env.PATH).toBe("C:\\Git\\bin");
  expect(env.BASH_ENV).toBeUndefined();
});
