import { test, expect, afterAll } from "bun:test";
import { mkdtempSync, writeFileSync, mkdirSync, chmodSync, rmSync, symlinkSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";

// La exención de destinos privados pregunta a git (isGitIgnoredDestination). Revisión #1698 (P2 seg):
// ese git salía del PATH heredado y cualquier código distinto de 0 contaba como «fuera de todo repo».
// Un `git` plantado delante en el PATH que sale 128 reabría la exención y una credencial entraba en un
// fichero público bajo projects/. El gate corre en un proceso bun nuevo para que herede el PATH plantado
// (en uso real el PATH queda fijado al arrancar OpenCode).

const GATE = join(import.meta.dir, "../guards/data-sovereignty-gate.ts");
const P = "pro" + "jects";
const k = (...p: string[]) => p.join("");
const secret = "conexion: " + k("Ser", "ver=db.interna;") + k("User ", "Id=sa;") + k("Pass", "word=") + "Sint3tic0Secreto!;";

const roots: string[] = [];
afterAll(() => { for (const d of roots) rmSync(d, { recursive: true, force: true }); });
const tmp = (p: string) => { const d = mkdtempSync(join(tmpdir(), p)); roots.push(d); return d; };

function publicRepo(): string {
  const d = tmp("dsg-repo-");
  spawnSync("git", ["init", "-q", d]);
  writeFileSync(join(d, ".gitignore"), `${P}/*\n!${P}/publico/\n`);
  mkdirSync(join(d, P, "publico"), { recursive: true });
  return d;
}

function fakeGit(stderr: string): string {
  const d = tmp("dsg-fakegit-");
  writeFileSync(join(d, "git"), `#!/bin/sh\necho '${stderr}' >&2\nexit 128\n`);
  chmodSync(join(d, "git"), 0o755);
  return d;
}

function gateInFreshProcess(file: string, env: Record<string, string>): string {
  const script = join(tmp("dsg-proc-"), "probe.ts");
  writeFileSync(
    script,
    `import { dataSovereigntyGate } from ${JSON.stringify(GATE)};\n` +
      `try { await dataSovereigntyGate({ tool: "write" } as any, { args: { filePath: ${JSON.stringify(file)}, content: ${JSON.stringify(secret)} } } as any); console.log("allow"); }\n` +
      `catch (e) { console.log(String(e).split("\\n")[0]); }\n`,
  );
  const base: Record<string, string> = {};
  for (const [key, v] of Object.entries(process.env)) if (v !== undefined && key !== "SAVIA_TRUSTED_BIN_DIRS") base[key] = v;
  const r = spawnSync(process.execPath, [script], { env: { ...base, ...env }, encoding: "utf-8" });
  return (r.stdout || "").trim() + (r.status === 0 ? "" : ` [rc=${r.status}] ${r.stderr}`);
}

test("git plantado delante en el PATH (sale 128) no exime una credencial hacia projects/ público", () => {
  const r = publicRepo();
  const plant = fakeGit("fatal: not a git repository (or any of the parent directories): .git");
  expect(gateInFreshProcess(join(r, P, "publico", "fuga.md"), { PATH: `${plant}:/usr/bin:/bin` })).toMatch(/BLOCKED/);
});

test("(control) con el git del sistema, projects/<privado>/ ignorado sigue exento", () => {
  const r = publicRepo();
  expect(gateInFreshProcess(join(r, P, "privado", "notas.md"), { PATH: "/usr/bin:/bin" })).toBe("allow");
});

// ── Configuración global de git que el agente puede escribir (revisión #1698 r1, P2-3) ──
// `git check-ignore` lee también el excludesFile global (~/.gitconfig, ~/.config/git/ignore) y la
// configuración inyectada por entorno (GIT_CONFIG_PARAMETERS/GIT_CONFIG_COUNT). Un `*` ahí hacía
// «ignorado» cualquier destino y lo dejaba exento. Solo cuenta lo que ignora el propio repo.
function ignoredInFreshProcess(file: string, env: Record<string, string>): string {
  const script = join(tmp("dsg-proc-"), "probe.ts");
  writeFileSync(
    script,
    `import { isGitIgnoredDestination } from ${JSON.stringify(GATE)};\n` +
      `console.log(String(isGitIgnoredDestination(${JSON.stringify(file)})));\n`,
  );
  const base: Record<string, string> = {};
  for (const [key, v] of Object.entries(process.env)) if (v !== undefined && key !== "SAVIA_TRUSTED_BIN_DIRS") base[key] = v;
  const r = spawnSync(process.execPath, [script], { env: { ...base, ...env }, encoding: "utf-8" });
  return (r.stdout || "").trim() + (r.status === 0 ? "" : ` [rc=${r.status}] ${r.stderr}`);
}

function starIgnore(): string {
  const d = tmp("dsg-star-");
  writeFileSync(join(d, "ignore-todo"), "*\n");
  return join(d, "ignore-todo");
}

test("un core.excludesFile global con `*` (vía HOME/.gitconfig) no exime projects/ público", () => {
  const r = publicRepo();
  const home = tmp("dsg-home-");
  writeFileSync(join(home, ".gitconfig"), `[core]\n\texcludesFile = ${starIgnore()}\n`);
  expect(ignoredInFreshProcess(join(r, P, "publico", "fuga.md"), { HOME: home, XDG_CONFIG_HOME: join(home, ".config") })).toBe("false");
});

test("un ~/.config/git/ignore con `*` (excludesFile por defecto) no exime projects/ público", () => {
  const r = publicRepo();
  const home = tmp("dsg-home-");
  mkdirSync(join(home, ".config", "git"), { recursive: true });
  writeFileSync(join(home, ".config", "git", "ignore"), "*\n");
  expect(ignoredInFreshProcess(join(r, P, "publico", "fuga.md"), { HOME: home, XDG_CONFIG_HOME: join(home, ".config") })).toBe("false");
});

test("configuración inyectada por GIT_CONFIG_COUNT no exime projects/ público", () => {
  const r = publicRepo();
  expect(
    ignoredInFreshProcess(join(r, P, "publico", "fuga.md"), {
      GIT_CONFIG_COUNT: "1",
      GIT_CONFIG_KEY_0: "core.excludesFile",
      GIT_CONFIG_VALUE_0: starIgnore(),
    }),
  ).toBe("false");
});

test("(control) con configuración global hostil, lo que ignora el .gitignore del repo sigue exento", () => {
  const r = publicRepo();
  const home = tmp("dsg-home-");
  writeFileSync(join(home, ".gitconfig"), `[core]\n\texcludesFile = ${starIgnore()}\n`);
  expect(ignoredInFreshProcess(join(r, P, "privado", "notas.md"), { HOME: home, XDG_CONFIG_HOME: join(home, ".config") })).toBe("true");
});

// ── Symlink ignorado hacia un destino público (revisión #1698 f8, P1) ──
test("un symlink ignorado hacia un fichero público no exime (se juzga el destino real)", () => {
  const r = publicRepo();
  mkdirSync(join(r, P, "privado"), { recursive: true });
  writeFileSync(join(r, P, "publico", "real.md"), "");
  symlinkSync(join(r, P, "publico", "real.md"), join(r, P, "privado", "link.md"));
  expect(ignoredInFreshProcess(join(r, P, "privado", "link.md"), {})).toBe("false");
  expect(gateInFreshProcess(join(r, P, "privado", "link.md"), { PATH: "/usr/bin:/bin" })).toMatch(/BLOCKED/);
});

test("un directorio ignorado que es symlink a un directorio público no exime", () => {
  const r = publicRepo();
  mkdirSync(join(r, P, "privado"), { recursive: true });
  symlinkSync(join(r, P, "publico"), join(r, P, "privado", "dir"));
  expect(ignoredInFreshProcess(join(r, P, "privado", "dir", "nuevo.md"), {})).toBe("false");
});

test("(control) un symlink ignorado hacia un destino también ignorado sigue exento", () => {
  const r = publicRepo();
  mkdirSync(join(r, P, "privado"), { recursive: true });
  writeFileSync(join(r, P, "privado", "real.md"), "");
  symlinkSync(join(r, P, "privado", "real.md"), join(r, P, "privado", "link.md"));
  expect(ignoredInFreshProcess(join(r, P, "privado", "link.md"), {})).toBe("true");
});

test("GIT_COMMON_DIR hacia un repo con info/exclude `*` no exime projects/ público", () => {
  const r = publicRepo();
  const otro = tmp("dsg-otro-");
  spawnSync("git", ["init", "-q", otro]);
  writeFileSync(join(otro, ".git", "info", "exclude"), "*\n");
  expect(ignoredInFreshProcess(join(r, P, "publico", "fuga.md"), { GIT_COMMON_DIR: join(otro, ".git") })).toBe("false");
});
