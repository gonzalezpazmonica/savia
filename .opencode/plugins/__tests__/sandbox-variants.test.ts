import { test, expect } from "bun:test";
import { runGuardsOnVariants, unwrapSandbox } from "../lib/sandbox.ts";

const wrap = (c: string) => `bwrap --new-session --die-with-parent --unshare-net --bind /a /a bash -c '${c}'`;
const blocksSudo = async (input: any, output: any) => {
  const cmd = output?.args?.command ?? input?.args?.command ?? "";
  if (/^\s*sudo\s/.test(cmd)) throw new Error("BLOCKED [sudo]");
};

test("unwrapSandbox: solo envoltorios limpios", () => {
  expect(unwrapSandbox(wrap("sudo x"))).toBe("sudo x");
  const fake = "bwrap --x bash -c 'echo hola'; sudo x";
  expect(unwrapSandbox(fake)).toBe(fake);
});

test("una orden envuelta por el sandbox no esquiva un guard anclado", async () => {
  const output = { args: { command: wrap("sudo apt install x") } };
  await expect(runGuardsOnVariants([blocksSudo], { tool: "bash" }, output)).rejects.toThrow(/sudo/);
});

// HOLD f11 P1-2 (Codex, PR #1775): comilla doble y bundles -lc dentro del envoltorio.
test("unwrapSandbox: bash -c con comilla doble y -lc", () => {
  const b = "bwrap --bind /a /a";
  expect(unwrapSandbox(`${b} bash -c "sudo apt install x"`)).toBe("sudo apt install x");
  expect(unwrapSandbox(`${b} bash -lc 'sudo id'`)).toBe("sudo id");
  expect(unwrapSandbox(`${b} sh -c "sudo echo \\"hola\\""`)).toBe('sudo echo "hola"');
  const fake = `${b} bash -c "echo hola"; sudo x`;
  expect(unwrapSandbox(fake)).toBe(fake);
});

test("un envoltorio con comilla doble no esquiva un guard anclado", async () => {
  const output = { args: { command: 'bwrap --bind /a /a bash -c "sudo apt install x"' } };
  await expect(runGuardsOnVariants([blocksSudo], { tool: "bash" }, output)).rejects.toThrow(/sudo/);
});

test("las mutaciones de la pasada desenvuelta no tocan los argumentos reales", async () => {
  const mutate = async (_i: any, o: any) => { o.args.command = o.args.command + "!"; };
  const output = { args: { command: wrap("echo hola") } };
  await runGuardsOnVariants([mutate], { tool: "bash" }, output);
  expect(output.args.command).toBe(wrap("echo hola") + "!");
  const plain = { args: { command: "echo hola" } };
  let calls = 0;
  await runGuardsOnVariants([async () => { calls++; }], { tool: "bash" }, plain);
  expect(calls).toBe(1);
});
