// L12: el comodín de una receta casa contra URLs que llegan del navegador
// (entrada externa). Varios comodines en un mismo segmento daban backtracking
// polinómico de grado k: 10 comodines y una ruta de 40 caracteres, 2,6 s.
import { test } from "node:test";
import assert from "node:assert/strict";
import { casa, casaLogin, compilarPatron } from "../receta/patrones.ts";

const O = "http://127.0.0.2:8490";

function ms(f: () => unknown): number {
  const t = performance.now();
  f();
  return performance.now() - t;
}

test("muchos comodines en un segmento + ruta que no casa: < 100 ms", () => {
  const patron = "/" + "*a".repeat(12) + "*z";
  for (const n of [40, 200, 5000]) {
    const url = `${O}/${"a".repeat(n)}`;
    assert.ok(ms(() => assert.equal(casa(url, O, [patron]), false)) < 100, `n=${n}`);
    assert.ok(ms(() => assert.equal(casaLogin(url, O, [patron]), false)) < 100, `login n=${n}`);
  }
});

test("ruta patológica larga contra comodín con literal detrás: < 100 ms", () => {
  const url = `${O}/files/x/${"a.".repeat(50_000)}x`;
  assert.ok(ms(() => assert.equal(casa(url, O, ["/files/*/*.js"]), false)) < 100);
});

test("la semántica del comodín se mantiene", () => {
  const p = "/" + "*a".repeat(3) + "*z";
  assert.equal(casa(`${O}/xaxaxaxz`, O, [p]), true);
  assert.equal(casa(`${O}/aaaaaaaz`, O, [p]), true);
  assert.equal(casa(`${O}/aaaaaaz`, O, [p]), false);
  assert.equal(compilarPatron("/a/*.js").test("/a/b.js"), true);
  assert.equal(compilarPatron("/a/*.js").test("/a/.js"), false);
  assert.equal(compilarPatron("/a/*.js").test("/a/b/c.js"), false);
  assert.equal(compilarPatron("/v?x=*").test("/v?x=%2Fy"), false);
  assert.equal(compilarPatron("/v?x=*").test("/v?x=%252Fy"), false);
  assert.equal(compilarPatron("/v?x=*").test("/v?x=%41"), true);
  assert.equal(compilarPatron("/v?x=*").test("/v?x=%"), true);
  assert.equal(compilarPatron("/v?x=*", true).test("/v?x=%2Fy"), true);
  assert.equal(compilarPatron("/v?x=*", true).test("/v?x=a/b"), false);
  assert.equal(compilarPatron("/a.b(c)[d]$").test("/a.b(c)[d]$"), true);
  assert.equal(compilarPatron("/a.b").test("/axb"), false);
});
