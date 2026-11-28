import { test, expect } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { spawnSync } from "node:child_process";

// El plugin de OpenCode no se fía del PATH heredado: un `git` o un `bash` plantados delante (en un
// directorio que el agente puede escribir, como ~/.local/bin) no deciden la exención de projects/
// ni el veredicto del clasificador. Y un ~/.gitconfig malformado no cuenta como «fuera de todo repo».
// Cada caso se ejecuta en un proceso aparte para que el PATH y HOME estén fijados desde el arranque.

const GATE = resolve(import.meta.dir, "../guards/data-sovereignty-gate.ts");
const k = (...p: string[]) => p.join("");
const KEY = k("AK", "IA", "ABCDEFGHIJKLMNOP");
const PJ = "projects";
// git falso que imita «fuera de todo repo» (mensaje incluido), lo que haría un atacante.
const FAKE_GIT = "#!/bin/sh\necho 'fatal: not a git repository (or any of the parent directories): .git' >&2\nexit 128\n";

function tmp(prefix: string): string {
  return mkdtempSync(join(tmpdir(), prefix));
}

function exe(dir: string, name: string, body: string): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, name), body);
  chmodSync(join(dir, name), 0o755);
}

// Repo temporal con un fichero público (no ignorado) bajo projects/.
function makeRepo(): string {
  const r = tmp("dsg-tb-repo-");
  mkdirSync(join(r, PJ, "pub"), { recursive: true });
  mkdirSync(join(r, PJ, "priv"), { recursive: true });
  spawnSync("/usr/bin/git", ["-C", r, "init", "-q"]);
  writeFileSync(join(r, ".gitignore"), `${PJ}/priv/\n`);
  writeFileSync(join(r, PJ, "pub", "README.md"), "hola\n");
  return r;
}

// Ejecuta `code` (que puede usar `mod`) en un bun aparte con el entorno dado; devuelve su stdout.
function runChild(code: string, env: Record<string, string | undefined>): { out: string; status: number | null; err: string } {
  const script = `const mod = await import(${JSON.stringify(GATE)});\n${code}\n`;
  const childEnv: Record<string, string> = {};
  for (const [a, b] of Object.entries({ ...process.env, ...env })) if (b !== undefined) childEnv[a] = b;
  delete childEnv.SAVIA_BASH;
  delete childEnv.SAVIA_TRUSTED_BIN_DIRS;
  for (const [a, b] of Object.entries(env)) if (b !== undefined) childEnv[a] = b;
  const r = spawnSync(process.execPath, ["-e", script], { env: childEnv, encoding: "utf-8" });
  return { out: (r.stdout || "").trim(), status: r.status, err: r.stderr || "" };
}

test("git plantado delante en PATH no deja exento un fichero público de projects/", () => {
  const r = makeRepo();
  const fake = tmp("dsg-tb-fake-");
  exe(fake, "git", FAKE_GIT);
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "README.md"))})));`,
    { PATH: `${fake}:${process.env.PATH}` },
  );
  expect(res.out).toBe("false");
});

test("git (control): con el PATH normal, lo ignorado sigue exento y lo público no", () => {
  const r = makeRepo();
  const res = runChild(
    `console.log(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "priv", "x.md"))}), mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "README.md"))}));`,
    {},
  );
  expect(res.out).toBe("true false");
});

test("~/.gitconfig malformado no cuenta como fuera de todo repo", () => {
  const r = makeRepo();
  const home = tmp("dsg-tb-home-");
  writeFileSync(join(home, ".gitconfig"), "[core\n  roto = \n");
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "README.md"))})));`,
    { HOME: home },
  );
  expect(res.out).toBe("false");
});

test("~/.gitconfig con core.excludesFile «*» no deja exento un fichero nuevo de projects/", () => {
  const r = makeRepo();
  const home = tmp("dsg-tb-home-");
  writeFileSync(join(home, "ignora-todo"), "*\n");
  writeFileSync(join(home, ".gitconfig"), `[core]\n\texcludesFile = ${join(home, "ignora-todo")}\n`);
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "nuevo.md"))})));`,
    { HOME: home },
  );
  expect(res.out).toBe("false");
});

test(".git/config roto del repo no cuenta como fuera de todo repo", () => {
  const r = makeRepo();
  writeFileSync(join(r, ".git", "config"), "[core\n  roto = \n", { flag: "a" });
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "README.md"))})));`,
    {},
  );
  expect(res.out).toBe("false");
});

test("fuera de todo repo (control), también con idioma español, se conserva la exención", () => {
  const d = tmp("dsg-tb-norepo-");
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(d, PJ, "a", "x.md"))})));`,
    { LANG: "es_ES.UTF-8", LC_ALL: "es_ES.UTF-8" },
  );
  expect(res.out).toBe("true");
});

test("bash plantado delante en PATH no decide el veredicto del clasificador", () => {
  const ws = tmp("dsg-tb-ws-");
  exe(join(ws, "scripts"), "sovereignty-classify.sh",
    `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' '{"label":"confidential","confidence":0.99}'\n`);
  exe(join(ws, "scripts"), "sovereignty-decide.sh",
    `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' '{"action":"BLOCK","reason":"confidential_high_confidence"}'\n`);
  const fake = tmp("dsg-tb-fakebash-");
  exe(fake, "bash", `#!/bin/sh\ncat >/dev/null\nprintf '%s' '{"label":"public","confidence":0.1,"action":"ALLOW"}'\n`);
  const text = "Texto lo bastante largo para que el clasificador se consulte, sin secretos dentro.";
  const res = runChild(
    `try { await mod.dataSovereigntyGate({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(ws, "docs", "x.md"))}, content: ${JSON.stringify(text)} } }); console.log("ALLOWED"); } catch (e) { console.log(String(e.message).includes("BLOCKED") ? "BLOCKED" : "ERR " + e.message); }`,
    { PATH: `${fake}:${process.env.PATH}`, CLAUDE_PROJECT_DIR: ws },
  );
  expect(res.out.split("\n").pop()).toBe("BLOCKED");
});

test("clave en un fichero público de projects/ bloquea aunque haya un git plantado", () => {
  const r = makeRepo();
  const fake = tmp("dsg-tb-fake2-");
  exe(fake, "git", FAKE_GIT);
  const res = runChild(
    `try { await mod.dataSovereigntyGate({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(r, PJ, "pub", "README.md"))}, content: ${JSON.stringify("clave " + KEY)} } }); console.log("ALLOWED"); } catch (e) { console.log(String(e.message).includes("BLOCKED") ? "BLOCKED" : "ERR " + e.message); }`,
    { PATH: `${fake}:${process.env.PATH}`, CLAUDE_PROJECT_DIR: r },
  );
  expect(res.out.split("\n").pop()).toBe("BLOCKED");
});
