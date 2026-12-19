// Auditoría de mutación de la PR #1683 (2026-11-29): block-proposal-as-source con git sin shell.
// Repos git reales en un directorio temporal (sin mocks). Mata: git() con execSync de cadena,
// shell:true, quitar el «--» de ls-tree e invertir la condición de bloqueo.
// Informe: docs/evidence/mutacion/20261129-pr1683-ts.md.
import { test, expect, beforeEach, afterEach } from "bun:test";
import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { guard, getProposalBranch } from "./block-proposal-as-source.ts";

let root: string;
let prevCwd: string;

function g(...args: string[]): void {
  execFileSync("git", ["-c", "user.email=t@t", "-c", "user.name=t", ...args], { cwd: root, stdio: "ignore" });
}

beforeEach(() => {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "bpas-mut-"));
  g("init", "-q", "-b", "main");
  fs.writeFileSync(path.join(root, "main.md"), "m\n");
  g("add", "main.md");
  g("commit", "-q", "-m", "base");
  g("checkout", "-q", "-b", "agent/demo");
  fs.writeFileSync(path.join(root, "prop.md"), "p\n");
  g("add", "prop.md");
  g("commit", "-q", "-m", "prop");
  g("checkout", "-q", "main");
  prevCwd = process.cwd();
  process.chdir(root);
});

afterEach(() => {
  process.chdir(prevCwd);
  fs.rmSync(root, { recursive: true, force: true });
});

const write = (content: string) => guard({ tool: "Write", params: { filePath: "out.md", content } });
const sentinel = () => path.join(root, "centinela");

test("referencia con $(touch centinela) no ejecuta órdenes", () => {
  write("source: x$(touch${IFS}centinela)");
  expect(fs.existsSync(sentinel())).toBe(false);
});

test("referencia con «;touch centinela» no ejecuta órdenes", () => {
  write("source: x.md;touch${IFS}centinela");
  write("@import x.md;touch\tcentinela");
  expect(fs.existsSync(sentinel())).toBe(false);
});

test("bloquea una referencia que solo existe en agent/*", () => {
  const r = write("source: prop.md");
  expect(r.block).toBe(true);
  expect(r.message).toContain("agent/demo");
});

test("no bloquea una referencia que existe en main (también en agent/*)", () => {
  expect(write("source: main.md").block).toBe(false);
  expect(getProposalBranch("main.md")).toBeNull();
});

test("no bloquea una referencia que no existe en ninguna rama", () => {
  expect(write("source: nada.md").block).toBe(false);
});

test("una ruta con forma de opción («-r») es una ruta para ls-tree, no una opción", () => {
  // main tiene main.md y agent/demo además prop.md; con -r como opción, ls-tree listaría
  // ficheros en ambas ramas. Como ruta no existe en ninguna: null.
  g("checkout", "-q", "--orphan", "vacia");
  g("rm", "-rq", "--cached", ".");
  g("commit", "-q", "--allow-empty", "-m", "vacía");
  g("branch", "-q", "-D", "main");
  expect(getProposalBranch("-r")).toBeNull();
});
