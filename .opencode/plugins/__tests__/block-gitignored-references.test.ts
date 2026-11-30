import { test, expect } from "bun:test";
import { blockGitignoredReferences } from "../guards/block-gitignored-references.ts";

const F = {
  outputDated: "out" + "put/" + "20260501" + "-r.md",
  privMem:     "priv" + "ate-agent-memory/" + "test" + "/x.md",
};

test("blockGitignoredReferences: throws when content references dated output path", async () => {
  const input = { tool: "edit", args: { file_path: "/repo/docs/foo.md", content: `see ${F.outputDated}` } };
  await expect(blockGitignoredReferences(input as any, {} as any)).rejects.toThrow(/dated|internal|gitignored/i);
});

test("blockGitignoredReferences: throws when content references private memory", async () => {
  const input = { tool: "write", args: { file_path: "/repo/docs/foo.md", content: F.privMem } };
  await expect(blockGitignoredReferences(input as any, {} as any)).rejects.toThrow(/private/);
});

test("blockGitignoredReferences: silent on clean content", async () => {
  const input = { tool: "edit", args: { file_path: "/repo/docs/foo.md", content: "Just a regular doc." } };
  await expect(blockGitignoredReferences(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockGitignoredReferences: skips non-edit/write tools", async () => {
  const input = { tool: "bash", args: { command: F.outputDated } };
  await expect(blockGitignoredReferences(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockGitignoredReferences: skips when target path is itself a private destination", async () => {
  const input = { tool: "edit", args: { file_path: "/repo/output/foo.md", content: F.outputDated } };
  await expect(blockGitignoredReferences(input as any, {} as any)).resolves.toBeUndefined();
});

test("blockGitignoredReferences: skips when target is a hook source file (legitimate self-reference)", async () => {
  const input = { tool: "edit", args: { file_path: "/repo/.opencode/hooks/foo.sh", content: F.outputDated } };
  await expect(blockGitignoredReferences(input as any, {} as any)).resolves.toBeUndefined();
});

// ── Project references vs operator authorizations (.claude/.project-authorizations) ──
// Same inputs as tests/test-block-gitignored-references.bats (bash port). Literals are split so the
// workspace's own guard does not flag this file.
import { mkdtempSync, writeFileSync, mkdirSync, chmodSync, readFileSync, rmSync, existsSync } from "node:fs";
import { detectProjectLeakage } from "../lib/leakage-patterns.ts";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll } from "bun:test";

const P = "pro" + "jects";
const AUTH = ".claude/." + "project-authorizations";
const tmpRoots: string[] = [];
afterAll(() => {
  for (const d of tmpRoots) {
    try { chmodSync(join(d, AUTH), 0o644); } catch {}
    rmSync(d, { recursive: true, force: true });
  }
});

/** Git repo whose .gitignore whitelists `public-demo`; `auth` = content of the authorizations file (null = absent). */
function fixture(auth: string | null): string {
  const d = mkdtempSync(join(tmpdir(), "bgr-"));
  tmpRoots.push(d);
  spawnSync("git", ["init", "-q", d]);
  writeFileSync(join(d, ".gitignore"), `${P}/*\n!${P}/public-demo/\n`);
  if (auth !== null) {
    mkdirSync(join(d, ".claude"), { recursive: true });
    writeFileSync(join(d, AUTH), auth);
  }
  return d;
}

async function run(repo: string, content: string, cwd = repo, file = join(repo, ".gitignore")) {
  const prev = process.env.CLAUDE_PROJECT_DIR;
  process.env.CLAUDE_PROJECT_DIR = cwd;
  try {
    const input = { tool: "edit", args: { file_path: file, content } };
    await blockGitignoredReferences(input as any, {} as any);
    return "allow";
  } catch (e) {
    return String(e);
  } finally {
    if (prev === undefined) delete process.env.CLAUDE_PROJECT_DIR; else process.env.CLAUDE_PROJECT_DIR = prev;
  }
}

test("projects: authorized name may be whitelisted in .gitignore", async () => {
  const r = fixture("other\nsoul-demo\n");
  expect(await run(r, `!${P}/soul-demo/`)).toBe("allow");
});

test("projects: whitelisted name still allowed without authorizations file", async () => {
  const r = fixture(null);
  expect(await run(r, `see ${P}/public-demo/README.md`)).toBe("allow");
});

test("projects: non-authorized name is blocked", async () => {
  const r = fixture("soul-demo\n");
  expect(await run(r, `!${P}/secret-client/`)).toMatch(/secret-client.*neither whitelisted nor authorized/);
});

test("projects: missing authorizations file blocks (fail-closed)", async () => {
  const r = fixture(null);
  expect(await run(r, `!${P}/soul-demo/`)).toMatch(/soul-demo/);
});

test("projects: unreadable authorizations file blocks (fail-closed)", async () => {
  if (process.getuid?.() === 0) return; // root reads 000 files; the case cannot be built
  const r = fixture("soul-demo\n");
  chmodSync(join(r, AUTH), 0o000);
  expect(await run(r, `!${P}/soul-demo/`)).toMatch(/soul-demo/);
});

test("projects: prefix, longer name, case and path variants do not match", async () => {
  const r = fixture("soul\nSoul-Demo\n../soul-demo\nsoul-demo/\nx/soul-demo\n");
  for (const name of ["soul-demo", "soul-demo-x", "so"]) {
    expect(await run(r, `!${P}/${name}/`)).toMatch(new RegExp(name));
  }
});

test("projects: authorizations are read from the edited file's repo, not the cwd", async () => {
  const authorizedRepo = fixture("soul-demo\n");
  const plainRepo = fixture(null);
  // cwd without authorization, file in the authorized repo → allowed
  expect(await run(authorizedRepo, `!${P}/soul-demo/`, plainRepo)).toBe("allow");
  // cwd with authorization, file in a repo without it → blocked
  expect(await run(plainRepo, `!${P}/soul-demo/`, authorizedRepo)).toMatch(/soul-demo/);
});

test("projects: file outside any git repo gets no authorizations (fail-closed)", async () => {
  const cwdRepo = fixture("soul-demo\n");
  const outside = mkdtempSync(join(tmpdir(), "bgr-nogit-"));
  tmpRoots.push(outside);
  writeFileSync(join(outside, ".gitignore"), `${P}/*\n!${P}/public-demo/\n`);
  // no repo for the file → .gitignore of the project dir is used, authorizations are not
  expect(await run(cwdRepo, `!${P}/soul-demo/`, cwdRepo, join(outside, "notes.md"))).toMatch(/soul-demo/);
});

test("projects: file in another repo without whitelist falls back to the workspace whitelist", async () => {
  const workspace = fixture(null);
  const other = mkdtempSync(join(tmpdir(), "bgr-other-"));
  tmpRoots.push(other);
  spawnSync("git", ["init", "-q", other]);
  writeFileSync(join(other, ".gitignore"), "node_modules/\n");
  const readme = join(other, "README.md");
  expect(await run(other, `see ${P}/secret-client/`, workspace, readme)).toMatch(/secret-client/);
  expect(await run(other, `see ${P}/public-demo/`, workspace, readme)).toBe("allow");
});

test("projects: rule skipped only when neither the file repo nor the workspace declares a whitelist", async () => {
  const mk = () => {
    const d = mkdtempSync(join(tmpdir(), "bgr-nowl-"));
    tmpRoots.push(d);
    spawnSync("git", ["init", "-q", d]);
    writeFileSync(join(d, ".gitignore"), "node_modules/\n");
    return d;
  };
  const ws = mk(), other = mk();
  expect(await run(other, `see ${P}/secret-client/`, ws, join(other, "README.md"))).toBe("allow");
});

test("projects: no git process when content has no project reference", async () => {
  const bin = mkdtempSync(join(tmpdir(), "bgr-bin-"));
  tmpRoots.push(bin);
  const marker = join(bin, "called");
  writeFileSync(join(bin, "git"), `#!/bin/sh\necho x >> "${marker}"\nexit 1\n`);
  chmodSync(join(bin, "git"), 0o755);
  const r = fixture(null);
  const prevPath = process.env.PATH;
  process.env.PATH = `${bin}:${prevPath}`;
  try {
    expect(detectProjectLeakage("clean content", join(r, "README.md"), r)).toEqual([]);
    expect(existsSync(marker)).toBe(false);
    // control: with a reference the fake git is used (so the probe can fail)
    detectProjectLeakage(`see ${P}/x-y/`, join(r, "README.md"), r);
    expect(existsSync(marker)).toBe(true);
  } finally {
    process.env.PATH = prevPath;
  }
});

test("mutant: removing the authorizations lookup makes the authorized case block", async () => {
  const src = readFileSync(join(import.meta.dir, "../lib/leakage-patterns.ts"), "utf8");
  const mutated = src.replace(" || authorized.includes(name)", "");
  expect(mutated).not.toBe(src);
  const dir = mkdtempSync(join(tmpdir(), "bgr-mut-"));
  tmpRoots.push(dir);
  writeFileSync(join(dir, "leakage-patterns.ts"), mutated);
  const mod = await import(join(dir, "leakage-patterns.ts"));
  const r = fixture("soul-demo\n");
  expect(mod.detectProjectLeakage(`!${P}/soul-demo/`, join(r, ".gitignore"), r).length).toBe(1);
});

// ── Private-destination exemption limited to what git ignores (barrido-rutas 1) ──
// Same inputs as tests/test-guards-trusted-path.bats: a public (tracked or not ignored) file under
// projects/, or a docs/projects/ path, is N1 and must be scanned; only git-ignored destinations or
// paths outside any repo keep the exemption.
const OUT_REF = "out" + "put/" + "20260407" + "-audit.md";

function publicRepo(): string {
  const d = mkdtempSync(join(tmpdir(), "bgr-dest-"));
  tmpRoots.push(d);
  spawnSync("git", ["init", "-q", d]);
  writeFileSync(join(d, ".gitignore"), `${P}/*\n!${P}/publico/\n`);
  mkdirSync(join(d, P, "publico", "src"), { recursive: true });
  mkdirSync(join(d, "docs", P), { recursive: true });
  writeFileSync(join(d, P, "publico", "src", "existente.md"), "x\n");
  spawnSync("git", ["-C", d, "add", "."]);
  return d;
}

test("dest: new public file under projects/ (not ignored) is scanned and blocked", async () => {
  const r = publicRepo();
  expect(await run(r, `see ${OUT_REF}`, r, join(r, P, "publico", "src", "nuevo.md"))).toMatch(/BLOCKED/);
});

test("dest: tracked file under projects/ is scanned and blocked", async () => {
  const r = publicRepo();
  expect(await run(r, `see ${OUT_REF}`, r, join(r, P, "publico", "src", "existente.md"))).toMatch(/BLOCKED/);
});

test("dest: docs/projects/ is not private and is blocked", async () => {
  const r = publicRepo();
  expect(await run(r, `see ${OUT_REF}`, r, join(r, "docs", P, "nota.md"))).toMatch(/BLOCKED/);
});

test("dest (control): git-ignored projects/<private>/ keeps the exemption", async () => {
  const r = publicRepo();
  expect(await run(r, `see ${OUT_REF}`, r, join(r, P, "privado", "x.md"))).toBe("allow");
});

test("dest (control): private-looking path outside any repo keeps the exemption", async () => {
  const d = mkdtempSync(join(tmpdir(), "bgr-out-"));
  tmpRoots.push(d);
  mkdirSync(join(d, "output"), { recursive: true });
  expect(await run(d, `see ${OUT_REF}`, d, join(d, "output", "x.md"))).toBe("allow");
});

// ── git from a trusted directory and «not a repo» told apart from real git errors (review #1698 P2) ──
// The guard runs in a fresh bun process so the PATH it inherits is the planted one (in real use the
// PATH is fixed when OpenCode starts). A fake `git` that exits 128 must not reopen the exemption.
const GUARD = join(import.meta.dir, "../guards/block-gitignored-references.ts");
const GATE = join(import.meta.dir, "../guards/data-sovereignty-gate.ts");

function fakeGit(stderr: string): string {
  const d = mkdtempSync(join(tmpdir(), "bgr-fakegit-"));
  tmpRoots.push(d);
  writeFileSync(join(d, "git"), `#!/bin/sh\necho '${stderr}' >&2\nexit 128\n`);
  chmodSync(join(d, "git"), 0o755);
  return d;
}

function inFreshProcess(code: string, env: Record<string, string>): string {
  const d = mkdtempSync(join(tmpdir(), "bgr-proc-"));
  tmpRoots.push(d);
  const script = join(d, "probe.ts");
  writeFileSync(script, code);
  const base: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined && k !== "SAVIA_TRUSTED_BIN_DIRS") base[k] = v;
  const r = spawnSync(process.execPath, [script], { env: { ...base, ...env }, encoding: "utf-8" });
  return (r.stdout || "").trim() + (r.status === 0 ? "" : ` [rc=${r.status}] ${r.stderr}`);
}

test("trusted git: a planted git first in PATH (exit 128) does not exempt a public projects/ file", () => {
  const r = publicRepo();
  const plant = fakeGit("fatal: not a git repository (or any of the parent directories): .git");
  const file = join(r, P, "publico", "src", "nuevo.md");
  const out = inFreshProcess(
    `import { blockGitignoredReferences } from ${JSON.stringify(GUARD)};\n` +
      `try { await blockGitignoredReferences({ tool: "edit", args: { file_path: ${JSON.stringify(file)}, content: ${JSON.stringify(`see ${OUT_REF}`)} } } as any, {} as any); console.log("allow"); }\n` +
      `catch (e) { console.log(String(e).split("\\n")[0]); }\n`,
    { PATH: `${plant}:/usr/bin:/bin`, CLAUDE_PROJECT_DIR: r },
  );
  expect(out).toMatch(/BLOCKED/);
});

test("trusted git: a git error other than «not a git repository» scans instead of exempting", () => {
  const r = publicRepo();
  const fake = fakeGit("fatal: detected dubious ownership in repository at '/x'");
  const out = inFreshProcess(
    `import { isGitIgnoredDestination } from ${JSON.stringify(GATE)};\n` +
      `console.log(String(isGitIgnoredDestination(${JSON.stringify(join(r, P, "privado", "x.md"))})));\n`,
    { PATH: `${fake}:/usr/bin:/bin`, SAVIA_TRUSTED_BIN_DIRS: fake },
  );
  expect(out).toBe("false");
});

test("trusted git (control): «not a git repository» from a trusted git keeps the outside-repo exemption", () => {
  const d = mkdtempSync(join(tmpdir(), "bgr-out-"));
  tmpRoots.push(d);
  const fake = fakeGit("fatal: not a git repository (or any of the parent directories): .git");
  const out = inFreshProcess(
    `import { isGitIgnoredDestination } from ${JSON.stringify(GATE)};\n` +
      `console.log(String(isGitIgnoredDestination(${JSON.stringify(join(d, "output", "x.md"))})));\n`,
    { PATH: `${fake}:/usr/bin:/bin`, SAVIA_TRUSTED_BIN_DIRS: fake },
  );
  expect(out).toBe("true");
});
