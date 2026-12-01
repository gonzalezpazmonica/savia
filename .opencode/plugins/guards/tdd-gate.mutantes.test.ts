// Auditoría de mutación de la PR #1683 (2026-11-29): tdd-gate sin RegExp de la extensión.
// Mata: volver a `new RegExp(\`\\.${e}$\`)` sin escapar, el recorte con desfase de uno y el
// recorte incondicional (sin comprobar endsWith). Informe: docs/evidence/mutacion/20261129-pr1683-ts.md.
import { test, expect } from "bun:test";
import { tddGateForPath } from "./tdd-gate.ts";

test("extensión «.(» no lanza SyntaxError y se recorta del nombre", () => {
  expect(() => tddGateForPath("src/x.(")).not.toThrow();
  expect(tddGateForPath("src/x.(")).toEqual({ needsTest: false, nameNoExt: "x", ext: "(" });
});

test("extensión «.[a-z]+» se trata como texto literal, no como clase de regex", () => {
  expect(tddGateForPath("src/x.[a-z]+")).toEqual({ needsTest: false, nameNoExt: "x", ext: "[a-z]+" });
});

test("extensión «.*» se recorta literalmente", () => {
  expect(tddGateForPath("src/y.*").nameNoExt).toBe("y");
});

test("fichero de producción: el nombre sin extensión no conserva el punto", () => {
  expect(tddGateForPath("src/c.ts")).toEqual({ needsTest: true, nameNoExt: "c", ext: "ts" });
});

test("basename sin punto (el punto está en el directorio) conserva el nombre entero", () => {
  expect(tddGateForPath("src.d/Makefile").nameNoExt).toBe("Makefile");
});

test("ruta de 10 000 caracteres se clasifica en menos de 100 ms", () => {
  const p = "src/" + "a".repeat(10_000 - "src/".length - ".ts".length) + ".ts";
  expect(p.length).toBe(10_000);
  const t0 = performance.now();
  const r = tddGateForPath(p);
  const ms = performance.now() - t0;
  expect(r.ext).toBe("ts");
  expect(r.nameNoExt.length).toBe(10_000 - "src/".length - ".ts".length);
  expect(ms).toBeLessThan(100);
});
