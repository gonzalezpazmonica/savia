import { test, expect } from "bun:test";
import { readFileSync } from "node:fs";
import { validateBashGlobal } from "../guards/validate-bash-global.ts";

// Misma tabla que tests/hooks/test-prefs-write-guard.bats: el port TS y el hook bash deben dar la misma decision.
const cases = JSON.parse(
  readFileSync(new URL("../../../tests/hooks/fixtures/prefs-write-guard-cases.json", import.meta.url), "utf8"),
) as { block: string[]; allow: string[] };

const run = (command: string) => validateBashGlobal({ tool: "bash", args: { command } } as any, {} as any);

test("prefs-write-guard TS: cada via de escritura se bloquea", async () => {
  const notBlocked: string[] = [];
  for (const c of cases.block) {
    try { await run(c); notBlocked.push(c); } catch { /* bloqueada */ }
  }
  expect(notBlocked).toEqual([]);
});

test("prefs-write-guard TS: lecturas y ordenes ajenas pasan", async () => {
  const blocked: string[] = [];
  for (const c of cases.allow) {
    try { await run(c); } catch { blocked.push(c); }
  }
  expect(blocked).toEqual([]);
});

test("prefs-write-guard TS: el motivo nombra preferences.yaml", async () => {
  await expect(run("echo x > ~/.savia/preferences.yaml")).rejects.toThrow(/preferences\.yaml/);
});
