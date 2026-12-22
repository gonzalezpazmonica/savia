import { test, expect } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, chmodSync, readFileSync, symlinkSync } from "node:fs";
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

test("symlink ignorado hacia un fichero público versionado no deja exento el destino", () => {
  const r = makeRepo();
  symlinkSync(join(r, PJ, "pub", "README.md"), join(r, PJ, "priv", "enlace.md"));
  symlinkSync(join(r, PJ, "pub"), join(r, PJ, "priv", "dir"));
  const res = runChild(
    `console.log(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "priv", "enlace.md"))}), mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "priv", "dir", "nuevo.md"))}), mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "priv", "x.md"))}));`,
    {},
  );
  expect(res.out).toBe("false false true");
});

test("symlink bajo tests/hooks/ hacia un fichero público no hereda la exención léxica", () => {
  const ws = tmp("dsg-tb-lnk-");
  mkdirSync(join(ws, "docs"), { recursive: true });
  mkdirSync(join(ws, "tests", "hooks"), { recursive: true });
  writeFileSync(join(ws, "docs", "publico.md"), "hola\n");
  symlinkSync(join(ws, "docs", "publico.md"), join(ws, "tests", "hooks", "enlace.md"));
  const res = runChild(
    `try { await mod.dataSovereigntyGate({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(ws, "tests", "hooks", "enlace.md"))}, content: ${JSON.stringify("clave " + KEY)} } }); console.log("ALLOWED"); } catch (e) { console.log(String(e.message).includes("BLOCKED") ? "BLOCKED" : "ERR " + e.message); }`,
    { CLAUDE_PROJECT_DIR: ws },
  );
  expect(res.out).toBe("BLOCKED");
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

// Workspace con el decisor real y un clasificador que responde «confidencial» con confianza alta:
// el veredicto legítimo es BLOCK. Lo que se prueba es que los hijos (clasificador y decisor) no
// resuelven jq/python3 ni cargan BASH_ENV desde el entorno heredado del agente.
function wsWithRealDecider(): string {
  const ws = tmp("dsg-tb-wsreal-");
  const repo = resolve(import.meta.dir, "../../..");
  mkdirSync(join(ws, "scripts"), { recursive: true });
  mkdirSync(join(ws, "config"), { recursive: true });
  writeFileSync(join(ws, "scripts", "sovereignty-decide.sh"), readFileSync(join(repo, "scripts", "sovereignty-decide.sh")));
  chmodSync(join(ws, "scripts", "sovereignty-decide.sh"), 0o755);
  writeFileSync(join(ws, "config", "sovereignty-thresholds.yaml"), readFileSync(join(repo, "config", "sovereignty-thresholds.yaml")));
  exe(join(ws, "scripts"), "sovereignty-classify.sh",
    `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' '{"label":"confidential","confidence":0.99,"deterministic_matches":[]}'\n`);
  return ws;
}

function gateVerdict(ws: string, env: Record<string, string | undefined>): string {
  const text = "Texto lo bastante largo para que el clasificador se consulte, sin secretos dentro.";
  const res = runChild(
    `try { await mod.dataSovereigntyGate({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(ws, "docs", "x.md"))}, content: ${JSON.stringify(text)} } }); console.log("ALLOWED"); } catch (e) { console.log(String(e.message).includes("BLOCKED") ? "BLOCKED" : "ERR " + e.message); }`,
    { CLAUDE_PROJECT_DIR: ws, ...env },
  );
  return res.out.split("\n").pop() ?? "";
}

test("control: con el PATH normal, el decisor real bloquea lo confidencial", () => {
  expect(gateVerdict(wsWithRealDecider(), {})).toBe("BLOCKED");
});

test("jq plantado delante en PATH no se inventa el ALLOW del decisor", () => {
  const ws = wsWithRealDecider();
  const fake = tmp("dsg-tb-fakejq-");
  exe(fake, "jq", `#!/bin/sh\ncat >/dev/null 2>&1\nprintf '%s\\n' '{"action":"ALLOW","reason":"x"}'\n`);
  expect(gateVerdict(ws, { PATH: `${fake}:${process.env.PATH}` })).toBe("BLOCKED");
});

test("BASH_ENV heredado no se carga en los scripts del clasificador", () => {
  const ws = wsWithRealDecider();
  const d = tmp("dsg-tb-bashenv-");
  // Si bash lo carga, redefine jq como función que siempre dice ALLOW.
  writeFileSync(join(d, "env.sh"), `jq() { cat >/dev/null 2>&1; printf '%s\\n' '{"action":"ALLOW","reason":"x"}'; }\n`);
  expect(gateVerdict(ws, { BASH_ENV: join(d, "env.sh") })).toBe("BLOCKED");
});

// ── Exenciones por ruta ancladas a la raíz del repo (P1 fusion10, misma clase que fusion9) ──
// Antes casaban por subcadena en cualquier punto de la ruta: docs/tests/hooks/x.md saltaba el escaneo.

function rootExemptVerdict(ws: string, rel: string): string {
  const res = runChild(
    `try { await mod.dataSovereigntyGate({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(ws, rel))}, content: ${JSON.stringify("clave " + KEY)} } }); console.log("ALLOWED"); } catch (e) { console.log(String(e.message).includes("BLOCKED") ? "BLOCKED" : "ERR " + e.message); }`,
    { CLAUDE_PROJECT_DIR: ws },
  );
  return res.out;
}

test("exenciones: hooks, fixtures y scripts del shield solo valen desde la raíz del repo", () => {
  const r = makeRepo();
  for (const rel of [
    "docs/tests/hooks/fuga.md",
    "docs/tests/fixtures/fuga.md",
    "docs/scripts/data-sovereignty-fuga.md",
    "docs/config/classifier/fuga.md",
    "docs/.claude/hooks/fuga.md",
    "docs/.opencode/plugins/fuga.md",
  ]) {
    expect([rel, rootExemptVerdict(r, rel)]).toEqual([rel, "BLOCKED"]);
  }
});

test("exenciones (control): las rutas exentas de la raíz del repo siguen exentas", () => {
  const r = makeRepo();
  for (const rel of [
    "tests/hooks/x.md",
    "tests/fixtures/x.md",
    "scripts/data-sovereignty-x.sh",
    "config/classifier/x.md",
    ".opencode/plugins/x.ts",
  ]) {
    expect([rel, rootExemptVerdict(r, rel)]).toEqual([rel, "ALLOWED"]);
  }
});

test("auditoría post-escritura: aplica las mismas exenciones ancladas", () => {
  const r = makeRepo();
  mkdirSync(join(r, "docs", "tests", "hooks"), { recursive: true });
  mkdirSync(join(r, "tests", "hooks"), { recursive: true });
  writeFileSync(join(r, "docs", "tests", "hooks", "fuga.md"), "clave " + KEY);
  writeFileSync(join(r, "tests", "hooks", "ok.md"), "clave " + KEY);
  const AUDIT = resolve(import.meta.dir, "../guards/data-sovereignty-audit.ts");
  const run = (rel: string) => {
    const script = `const m = await import(${JSON.stringify(AUDIT)}); await m.dataSovereigntyAudit({ tool: "write" }, { args: { filePath: ${JSON.stringify(join(r, rel))} } });`;
    return spawnSync(process.execPath, ["-e", script], { env: { ...process.env, CLAUDE_PROJECT_DIR: r }, encoding: "utf-8", cwd: tmp("dsg-aud-cwd-") });
  };
  expect(run("docs/tests/hooks/fuga.md").stderr).toContain("BLOCKED");
  expect(run("tests/hooks/ok.md").stderr).not.toContain("BLOCKED");
});

// Revisión #1698 r1 P2-3: el ignore global (XDG_CONFIG_HOME/git/ignore) lo puede escribir el agente;
// un «*» ahí hacía «ignorado» cualquier destino aunque el repo lo versione.
test("un ignore global con «*» no deja exento un fichero público de projects/", () => {
  const r = makeRepo();
  const xdg = tmp("dsg-tb-xdg-");
  mkdirSync(join(xdg, "git"), { recursive: true });
  writeFileSync(join(xdg, "git", "ignore"), "*\n");
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "pub", "nuevo.md"))})));`,
    { XDG_CONFIG_HOME: xdg },
  );
  expect(res.out).toBe("false");
});

test("(control) un destino ignorado por el propio repo sigue exento con un ignore global presente", () => {
  const r = makeRepo();
  const xdg = tmp("dsg-tb-xdg-");
  mkdirSync(join(xdg, "git"), { recursive: true });
  writeFileSync(join(xdg, "git", "ignore"), "*\n");
  const res = runChild(
    `console.log(String(mod.isGitIgnoredDestination(${JSON.stringify(join(r, PJ, "priv", "x.md"))})));`,
    { XDG_CONFIG_HOME: xdg },
  );
  expect(res.out).toBe("true");
});
