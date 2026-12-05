import { test, expect, beforeEach, afterEach } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { dataSovereigntyGate } from "../guards/data-sovereignty-gate.ts";

// Paridad TS de tests/test-guards-fail-closed.bats (guards que fallaban en abierto): salida malformada del
// clasificador, recortes del contenido y exención del directorio de proyectos público. Todo en temporales.

// Clave sintética armada en tiempo de ejecución (un literal la bloquearía el propio shield).
const k = (...p: string[]) => p.join("");
const KEY = k("AK", "IA", "ABCDEFGHIJKLMNOP");
const PJ = "projects";
const write = (filePath: string, content: string) =>
  dataSovereigntyGate({ tool: "write" } as any, { args: { filePath, content } } as any);

const LONG = "Texto de prueba lo bastante largo para que el clasificador se consulte, sin secretos dentro.";
const GOOD_CLASS = '{"label":"public","confidence":0.65,"deterministic_matches":[]}';

let ws: string;
let savedRoot: string | undefined;
beforeEach(() => {
  ws = mkdtempSync(join(tmpdir(), "dsg-failclosed-"));
  savedRoot = process.env.CLAUDE_PROJECT_DIR;
  process.env.CLAUDE_PROJECT_DIR = ws;
});
afterEach(() => {
  if (savedRoot === undefined) delete process.env.CLAUDE_PROJECT_DIR;
  else process.env.CLAUDE_PROJECT_DIR = savedRoot;
});

function script(name: string, body: string): void {
  mkdirSync(join(ws, "scripts"), { recursive: true });
  writeFileSync(join(ws, "scripts", name), body);
  chmodSync(join(ws, "scripts", name), 0o755);
}
const q = (s: string) => "'" + s.replace(/'/g, "'\\''") + "'";
function fakeClassifier(classOut: string, decOut: string): void {
  script("sovereignty-classify.sh", `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' ${q(classOut)}\n`);
  script("sovereignty-decide.sh", `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' ${q(decOut)}\n`);
}

// ── Salida del clasificador ──

test("clasificador: decisor con salida no JSON bloquea", async () => {
  fakeClassifier(GOOD_CLASS, "esto no es json");
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
});

test("clasificador: decisor sin action o con action desconocida bloquea", async () => {
  fakeClassifier(GOOD_CLASS, '{"reason":"x"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
  fakeClassifier(GOOD_CLASS, '{"action":"PERMIT"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
});

test("clasificador: salida del clasificador vacía o no JSON bloquea", async () => {
  fakeClassifier("basura", '{"action":"ALLOW"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
  fakeClassifier("", '{"action":"ALLOW"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
});

test("clasificador (control): ALLOW y WARN bien formados permiten", async () => {
  fakeClassifier(GOOD_CLASS, '{"action":"ALLOW","reason":"below_threshold"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).resolves.toBeUndefined();
  fakeClassifier(GOOD_CLASS, '{"action":"WARN","reason":"ambiguous"}');
  await expect(write(join(ws, "docs/x.md"), LONG)).resolves.toBeUndefined();
});

// Revisión #1698 f8 (P2): salida bien formada pero con código de salida de error. El clasificador falla
// con cualquier código ≠ 0; el decisor sale 1 solo en BLOCK, así que ALLOW/WARN con código ≠ 0 (o > 1) es incoherente.
function fakeClassifierRc(classOut: string, classRc: number, decOut: string, decRc: number): void {
  script("sovereignty-classify.sh", `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' ${q(classOut)}\nexit ${classRc}\n`);
  script("sovereignty-decide.sh", `#!/usr/bin/env bash\ncat >/dev/null\nprintf '%s' ${q(decOut)}\nexit ${decRc}\n`);
}

test("clasificador: salida JSON válida pero código de salida de error bloquea", async () => {
  fakeClassifierRc(GOOD_CLASS, 3, '{"action":"ALLOW"}', 0);
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
});

test("decisor: ALLOW o WARN con código distinto de 0 bloquea", async () => {
  fakeClassifierRc(GOOD_CLASS, 0, '{"action":"ALLOW"}', 1);
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
  fakeClassifierRc(GOOD_CLASS, 0, '{"action":"WARN","reason":"ambiguous"}', 5);
  await expect(write(join(ws, "docs/x.md"), LONG)).rejects.toThrow(/BLOCKED/);
});

test("clasificador: el contenido y la salida del clasificador llegan por stdin", async () => {
  script("sovereignty-classify.sh", `#!/usr/bin/env bash\nin=$(cat)\n[[ "$in" == *Texto* ]] && printf '%s' ${q(GOOD_CLASS)}\n`);
  script("sovereignty-decide.sh", `#!/usr/bin/env bash\nin=$(cat)\n[[ "$in" == *public* ]] && printf '%s' '{"action":"ALLOW"}'\n`);
  await expect(write(join(ws, "docs/x.md"), LONG)).resolves.toBeUndefined();
});

// ── Recortes ──

test("base64: el cuarto bloque también se decodifica", async () => {
  const filler = (c: string) => Buffer.from(c.repeat(40)).toString("base64");
  const bad = Buffer.from("clave " + KEY + " fin del bloque codificado").toString("base64");
  const content = [filler("a"), filler("b"), filler("c"), bad].join("\n");
  await expect(write(join(ws, "docs/x.md"), content)).rejects.toThrow(/BLOCKED/);
});

test("cruce de escrituras: mira el fichero existente entero", async () => {
  mkdirSync(join(ws, "docs"), { recursive: true });
  writeFileSync(join(ws, "docs/x.md"), "a".repeat(15000) + "\n" + k("Ser", "ver=db.interna;") + "\n");
  await expect(write(join(ws, "docs/x.md"), k("Pass", "word=Sint3tic0;"))).rejects.toThrow(/BLOCKED/);
});

test("contenido: la clave tras 200 000 caracteres bloquea", async () => {
  await expect(write(join(ws, "docs/x.md"), "a".repeat(200000) + " clave " + KEY)).rejects.toThrow(/BLOCKED/);
});

// ── Directorio de proyectos público frente a ignorado ──

function makeRepo(): string {
  const r = join(ws, "repo");
  for (const d of [[PJ, "pub", "src"], [PJ, "priv"], ["docs", PJ]]) mkdirSync(join(r, ...d), { recursive: true });
  spawnSync("git", ["-C", r, "init", "-q"]);
  writeFileSync(join(r, ".gitignore"), `${PJ}/*\n!${PJ}/pub/\n`);
  return r;
}

test("proyectos: fichero público (no ignorado) con clave bloquea", async () => {
  const r = makeRepo();
  await expect(write(join(r, PJ, "pub", "src", "x.ts"), `const k = '${KEY}';`)).rejects.toThrow(/BLOCKED/);
});

test("proyectos: fichero ignorado sigue exento", async () => {
  const r = makeRepo();
  await expect(write(join(r, PJ, "priv", "x.md"), "clave " + KEY)).resolves.toBeUndefined();
});

test("proyectos: docs/<proyectos>/ (no ignorado) bloquea", async () => {
  const r = makeRepo();
  await expect(write(join(r, "docs", PJ, "x.md"), "clave " + KEY)).rejects.toThrow(/BLOCKED/);
});

test("proyectos: fuera de todo repo se conserva la exención", async () => {
  await expect(write(join(ws, "norepo", PJ, "a", "x.md"), "clave " + KEY)).resolves.toBeUndefined();
});

// ── Revisión de #1695 (corrección, P2-4): «IP interna avisa» solo en $CLAUDE_PROJECT_DIR/projects/ ──

const IP_TXT = ["Servidor en 192", "168", "1", "100 puerto 8080"].join(".");
function gitInit(dir: string): void {
  mkdirSync(dir, { recursive: true });
  spawnSync("/usr/bin/git", ["-C", dir, "init", "-q"]);
}

test("projects/: IP interna en docs/projects/ (no es un proyecto del workspace) bloquea", async () => {
  gitInit(ws);
  await expect(write(join(ws, "docs", PJ, "x.md"), IP_TXT)).rejects.toThrow(/BLOCKED/);
});

test("projects/: IP interna en un projects/ de otro repo (fuera del workspace) bloquea", async () => {
  gitInit(ws);
  const other = mkdtempSync(join(tmpdir(), "dsg-otro-"));
  gitInit(other);
  await expect(write(join(other, PJ, "pub", "x.md"), IP_TXT)).rejects.toThrow(/BLOCKED/);
});

test("projects/ (control): IP interna en un proyecto público del workspace avisa, no bloquea", async () => {
  gitInit(ws);
  await expect(write(join(ws, PJ, "pub", "x.md"), IP_TXT)).resolves.toBeUndefined();
});

test("projects/ (control): ruta relativa a un proyecto público del workspace avisa, no bloquea", async () => {
  gitInit(ws);
  const prev = process.cwd();
  process.chdir(ws);
  try {
    await expect(write(`${PJ}/pub/x.md`, IP_TXT)).resolves.toBeUndefined();
  } finally {
    process.chdir(prev);
  }
});
