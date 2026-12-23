import { test, expect } from "bun:test";
import { extractBase64Blobs, B64_MAX_BLOCKS, detectSovereigntyLeak } from "../lib/sovereignty-patterns.ts";

// Revisión #1698 f8 (P2): el tope de bloques Base64 limitaba la decodificación pero no la extracción:
// el Set se llenaba con todos los bloques de la entrada antes de comprobar el límite. La extracción
// debe parar al pasar el tope.

const blocks = (n: number) =>
  Array.from({ length: n }, (_, i) => Buffer.from(`relleno de prueba numero ${String(i).padStart(8, "0")} sin nada`).toString("base64")).join("\n");

test("la extracción para al superar el tope en vez de materializar todos los bloques", () => {
  const out = extractBase64Blobs(blocks(B64_MAX_BLOCKS + 5000));
  expect(out.length).toBe(B64_MAX_BLOCKS + 1);
});

test("(control) por debajo del tope se devuelven todos los bloques distintos", () => {
  expect(extractBase64Blobs(blocks(50)).length).toBe(50);
});

test("por encima del tope el gate sigue bloqueando con base64_too_many_blocks", () => {
  const r = detectSovereigntyLeak(blocks(B64_MAX_BLOCKS + 5000));
  expect(r.detections.some((d) => d.kind === "base64_too_many_blocks")).toBe(true);
});
