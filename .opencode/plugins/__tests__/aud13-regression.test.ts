import { expect, test } from "bun:test";
import foundation from "../savia-foundation.ts";
import compat from "../gpt56-openai-compat.ts";

test("V2 aborta si falla el registro del guard obligatorio", async () => {
  await expect(foundation.setup({ tool: { hook: async () => { throw new Error("registro denegado"); } } })).rejects.toThrow("registro denegado");
});

test("V2 aborta si falta el registro de herramientas", async () => {
  await expect(foundation.setup({})).rejects.toThrow();
});

test("V2 tolera fallos de hooks opcionales tras registrar el guard", async () => {
  await expect(foundation.setup({ tool: { hook: async (name: string) => { if (name !== "execute.before") throw new Error("opcional"); } }, session: { hook: async () => { throw new Error("opcional"); } } })).resolves.toBeUndefined();
});

test("V2 conserva parámetros de un modelo ajeno", async () => {
  let hook: (event: any) => void = () => { throw new Error("hook no registrado"); };
  await compat.setup({ session: { hook: async (_name: string, cb: typeof hook) => { hook = cb; } } });
  const body = { model: "other-model", reasoning_effort: "high", max_tokens: 42 };
  hook({ body });
  expect(body).toEqual({ model: "other-model", reasoning_effort: "high", max_tokens: 42 });
});
