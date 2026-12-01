// Fuzz diferencial del detector L12 (src/schema/pattern-safety.ts), revisión r4.
// Uso: npx tsx scripts/fuzz-pattern-safety.ts [patrones=200000] [semilla=1] [detector-anterior.ts]
// - Genera patrones aleatorios válidos (BMP, fuera del BMP, escapes \x/\u, clases, rangos con
//   extremo escapado, grupos, alternancias, aserciones, retrorreferencias, cotas).
// - Para cada patrón ACEPTADO mide el peor tiempo de RegExp.test con valores adversos de 64 y
//   1024 unidades (el tope de valor del registro) y lista los más lentos.
// - r1c2: grupos fijos de varios caracteres (`(?:ab)`, `(?:a\d)`…) cuantificados en tirada,
//   cuantificadores `{…}` largos (ceros a la izquierda) y valores que repiten el contenido de
//   cada grupo, que es lo que hace competir a dos iteraciones o a un grupo opcional y el siguiente.
// - r1c3: grupos con alternancia u opcionales cuya rama lleva un átomo sin cota seguido de un
//   literal que ese átomo admite (`(?:a[ab]*a|c)`, `(?:x\w+x)?`), en tirada con piezas sueltas,
//   y valores que alternan cada par de letras o dígitos del patrón.
// - r2 (cadena r1c3): esas ramas también con cotas acotadas solapadas (`{0,15}`, `{0,7}`), solas
//   o en dos tiradas (`(?:a[ab]{0,15}a[ab]{0,15}a|c)`), para que se vea el presupuesto del grupo.
// - Con un detector anterior, cuenta los patrones que el actual acepta y el anterior rechazaba
//   (deben ser 0: r4 no amplía aceptaciones).
import { unsafePatternReason } from '../src/schema/pattern-safety.js';

const N = Number(process.argv[2] ?? 200000);
let seed = Number(process.argv[3] ?? 1) >>> 0;
const oldPath = process.argv[4];
const rnd = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; };
const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rnd() * xs.length)];

const CHARS = ['a', 'b', 'x', '@', '-', '.', '/', ' ', 'é', '丁', '七', '丂', '😀', '😁', ' '];
const ESC = ['\\x40', '\\x61', '\\u0061', '\\u4e02', '\\uD83D', '\\uDE00', '\\u{1F600}', '\\d', '\\w', '\\s', '\\S',
  '\\.', '\\-', '\\]', '\\n', '\\0', '\\ca', '\\b'];
const CLASSES = ['[a-z]', '[^@]', '[^a]', '[ab]', '[丁-七]', '[^丁七]', '[😀]', '[a😀]', '[!-\\]]', '[\\x21-\\x5d]',
  '[\\u4e00-\\u4e05]', '[\\w.-]', '[^\\s]', '[\\b]', '[\\uD800-\\uDBFF]', '[^]', '.', '\\d', '\\w', '\\S'];
const QUANTS = ['', '', '', '*', '+', '?', '{2}', '{0,3}', '{1,}', '{0,15}', '{0,999}', '*?', '+?',
  `{${'0'.repeat(31)},}`, `{0,${'0'.repeat(31)}999}`, `{${'0'.repeat(31)}1}`, '{0,1}'];
const FIXEDG = ['(?:ab)', '(?:a\\d)', '(?:xy)', '(?:a-)', '(?:ab|)', '(?:aba)', '(?:a/?)', '(?:ab+)', '(?:https?://)'];

function atom(depth: number): string {
  const r = rnd();
  if (r < 0.3) return pick(CHARS);
  if (r < 0.45) return pick(ESC);
  if (r < 0.75) return pick(CLASSES);
  if (depth > 1) return pick(CHARS);
  const pre = pick(['', '', '?:', '?=', '?!', '?<n>']);
  const nb = rnd() < 0.3 ? 2 : 1;
  const bs: string[] = [];
  for (let k = 0; k < nb; k++) bs.push(seq(depth + 1, 1 + Math.floor(rnd() * 3)));
  return `(${pre}${bs.join('|')})`;
}
function seq(depth: number, len: number): string {
  let s = '';
  for (let k = 0; k < len; k++) s += atom(depth) + pick(QUANTS);
  return s;
}
/** r1c3: rama `L X* L` (X admite L) en un grupo con alternancia u opcional. */
const OPENG: readonly [string, string][] = [['a', '[ab]'], ['a', '[a-z]'], ['x', '\\w'], ['0', '\\d'], ['b', '.'], ['a', '[^@]']];
function openGroup(): string {
  const [l, x] = pick(OPENG);
  // r2 P1-1: también cotas acotadas solapadas (`a[ab]{0,15}a`, dos tiradas), cuyo presupuesto
  // debe salir del grupo; antes solo había cuantificadores sin cota en la rama.
  const q = () => pick(['*', '+', '{0,}', '*?', '{1,}', '{0,15}', '{0,7}', '{1,9}', '{0,15}?']);
  const branch = l + x + q() + l + (rnd() < 0.3 ? x + q() + l : '');
  return rnd() < 0.5 ? `(?:${branch}|${pick(['c', '@', '', '-'])})` + pick(['', '', '?'])
    : `(?:${branch})` + pick(['?', '{0,1}', '??']);
}
function pattern(): string {
  if (rnd() < 0.15) {
    let s = '';
    // r2 P1-1: a veces la tirada repite el mismo grupo (`(?:a[ab]{0,15}a|c)` ×6), que es lo que
    // acumula el presupuesto de un grupo a otro; mezclado, un separador suele cortarla antes.
    const same = rnd() < 0.4 ? openGroup() : undefined;
    for (let k = 0, n = 2 + Math.floor(rnd() * 7); k < n; k++)
      s += rnd() < (same ? 0.9 : 0.6) ? same ?? openGroup() : pick(['b', 'x', '@', '-', '[ab]', '\\w', '\\d']) + pick(['+', '*', '', '', '?']);
    return (rnd() < 0.3 ? '^' : '') + s + pick(['x$', '!$', '$', '']);
  }
  if (rnd() < 0.25) {
    // Tirada de grupos fijos cuantificados (r1c2 P1-2), con mezcla de piezas sueltas.
    let s = '';
    for (let k = 0, n = 2 + Math.floor(rnd() * 9); k < n; k++)
      s += rnd() < 0.8 ? pick(FIXEDG) + pick(['+', '*', '?', '{0,1}', '{1,}', '{0,3}', '']) : atom(1) + pick(QUANTS);
    return (rnd() < 0.7 ? '^' : '') + s + pick(['x$', '!$', '$', '']);
  }
  const body = seq(0, 1 + Math.floor(rnd() * 8)) + (rnd() < 0.1 ? '\\1' : '');
  const p = (rnd() < 0.7 ? '^' : '') + body + (rnd() < 0.7 ? pick(['$', 'x$', '!$']) : '');
  return p;
}

/** Unidades presentes en el patrón (literales y escapes decodificados) más algunas fijas. */
function units(p: string): string[] {
  const s = new Set<string>(['a', 'A', '丂', '-', ' ', '\uD83D', '\uDE00']);
  for (let k = 0; k < p.length; k++) s.add(p[k]);
  for (const m of p.matchAll(/\\(?:x([0-9A-Fa-f]{2})|u([0-9A-Fa-f]{4}))/g)) s.add(String.fromCharCode(parseInt(m[1] ?? m[2], 16)));
  return [...s];
}
function worst(re: RegExp, p: string, n: number): number {
  let w = 0;
  const us = units(p);
  const vals: string[] = [];
  for (const u of us) vals.push(u.repeat(n) + '!', u.repeat(n) + '\uD83D');
  for (let k = 0; k < 6; k++) { const a = pick(us), b = pick(us); vals.push((a + b).repeat(n >> 1) + '!'); }
  vals.push('😀'.repeat(n >> 1) + '!');
  for (const m of p.matchAll(/\(\?:([^()|?*+{}[\]\\]+)\)/g)) vals.push(m[1].repeat(Math.max(1, Math.floor(n / m[1].length))) + '!');
  vals.push('ab'.repeat(n >> 1) + '!', 'a1'.repeat(n >> 1) + '!');
  const lw = us.filter(u => /^[a-z0-9]$/.test(u));
  for (const a of lw) for (const b of lw) if (a !== b) vals.push((a + b).repeat(n >> 1));
  for (const v of vals) { const t = performance.now(); re.test(v); w = Math.max(w, performance.now() - t); }
  return w;
}

const oldDetector: ((p: string) => string | undefined) | undefined =
  oldPath ? (await import(oldPath)).unsafePatternReason : undefined;
let valid = 0, accepted = 0, widened = 0, surrogates = 0;
const widenedEx: string[] = [];
const slow: { p: string; ms: number }[] = [];
const t0 = performance.now();
for (let k = 0; k < N; k++) {
  const p = pattern();
  if (p.length > 256) continue;
  let re: RegExp;
  try { re = new RegExp(p); } catch { continue; }
  valid++;
  if (/[\uD800-\uDFFF]|\\u[dD][89a-fA-F]/.test(p)) surrogates++;
  if (unsafePatternReason(p) !== undefined) continue;
  accepted++;
  if (oldDetector && oldDetector(p) !== undefined) { widened++; if (widenedEx.length < 10) widenedEx.push(p); }
  let ms = worst(re, p, 64);
  if (ms < 50) ms = Math.max(ms, worst(re, p, 1024));
  slow.push({ p, ms });
  slow.sort((x, y) => y.ms - x.ms);
  slow.length = Math.min(slow.length, 8);
}
console.log(JSON.stringify({
  generados: N, validos: valid, con_sustitutos: surrogates, aceptados: accepted,
  aceptados_que_el_anterior_rechazaba: oldDetector ? widened : 'sin detector anterior',
  ejemplos_ampliados: widenedEx, peor_ms: slow[0]?.ms ?? 0, mas_lentos: slow,
  segundos: Math.round((performance.now() - t0) / 1000),
}, null, 1));
