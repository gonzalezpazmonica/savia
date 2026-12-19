// L12: defensa en profundidad contra ReDoS en los patrones de esquema (YAML de la cúpula).
// Heurística conservadora, no prueba (L11): ante la duda rechaza, con error explícito.
// r4: lista permitida. El analizador solo acepta construcciones que modela con exactitud
// (RegExp sin bandera `u`, por unidades UTF-16); cualquier otra rechaza el patrón. Los
// conjuntos de caracteres son intervalos exactos de unidades: el solapamiento no se muestrea.

/** Conjunto de unidades UTF-16 como intervalos [lo, hi] ordenados, disjuntos y no contiguos. */
type CharSet = readonly (readonly [number, number])[];
const MAXU = 0xffff;
const ANY: CharSet = [[0, MAXU]];
const NONE: CharSet = [];
const one = (c: number): CharSet => [[c, c]];

function norm(iv: (readonly [number, number])[]): CharSet {
  const s = [...iv].sort((x, y) => x[0] - y[0]);
  const out: [number, number][] = [];
  for (const [a, b] of s) {
    const last = out[out.length - 1];
    if (last && a <= last[1] + 1) last[1] = Math.max(last[1], b);
    else out.push([a, b]);
  }
  return out;
}
const union = (ss: CharSet[]): CharSet => norm(ss.flat());
function complement(s: CharSet): CharSet {
  const out: [number, number][] = [];
  let from = 0;
  for (const [a, b] of s) {
    if (a > from) out.push([from, a - 1]);
    from = b + 1;
  }
  if (from <= MAXU) out.push([from, MAXU]);
  return out;
}
/** Intersección no vacía, exacta. */
function meet(x: CharSet, y: CharSet): boolean {
  let i = 0, j = 0;
  while (i < x.length && j < y.length) {
    if (x[i][1] < y[j][0]) i++;
    else if (y[j][1] < x[i][0]) j++;
    else return true;
  }
  return false;
}
const has = (s: CharSet, c: number): boolean => s.some(([a, b]) => c >= a && c <= b);

const DIGIT: CharSet = [[0x30, 0x39]];
const WORD: CharSet = norm([[0x30, 0x39], [0x41, 0x5a], [0x5f, 0x5f], [0x61, 0x7a]]);
/** `\s` de ECMAScript: WhiteSpace + LineTerminator. */
const SPACE: CharSet = norm([[0x09, 0x0d], [0x20, 0x20], [0xa0, 0xa0], [0x1680, 0x1680], [0x2000, 0x200a],
  [0x2028, 0x2029], [0x202f, 0x202f], [0x205f, 0x205f], [0x3000, 0x3000], [0xfeff, 0xfeff]]);
const CONTROL: Record<string, number> = { n: 0x0a, t: 0x09, r: 0x0d, f: 0x0c, v: 0x0b };

class Unsafe extends Error {}
const UNSUPPORTED = (what: string) => new Unsafe(`unsupported construct ${what} (fail-closed)`);
const SURROGATE = 'surrogate code unit (UTF-16 D800-DFFF; unsupported without the u flag, fail-closed)';

/** Conjunto de una clase de escape (`\d`, `\W`…); undefined si no es una de ellas. */
function escapeClass(e: string): CharSet | undefined {
  const base = ({ d: DIGIT, w: WORD, s: SPACE } as Record<string, CharSet>)[e.toLowerCase()];
  if (!base) return undefined;
  return e === e.toLowerCase() ? base : complement(base);
}

const HEX2 = /^[0-9A-Fa-f]{2}$/;
const HEX4 = /^[0-9A-Fa-f]{4}$/;

/**
 * Escape de un solo carácter válido tanto dentro como fuera de clase: unidad y longitud.
 * undefined si no es de este tipo (lo decide quien llama). Lanza ante sustitutos.
 */
function charEscape(p: string, i: number): { code: number; next: number } | undefined {
  const e = p[i + 1];
  if (e === undefined) throw UNSUPPORTED('trailing backslash');
  if (CONTROL[e] !== undefined) return { code: CONTROL[e], next: i + 2 };
  if (e === 'x') {
    if (!HEX2.test(p.slice(i + 2, i + 4))) throw UNSUPPORTED('\\x without two hex digits');
    return { code: parseInt(p.slice(i + 2, i + 4), 16), next: i + 4 };
  }
  if (e === 'u') {
    if (!HEX4.test(p.slice(i + 2, i + 6))) throw UNSUPPORTED('\\u without four hex digits (\\u{…} needs the u flag)');
    const code = parseInt(p.slice(i + 2, i + 6), 16);
    if (code >= 0xd800 && code <= 0xdfff) throw new Unsafe(SURROGATE);
    return { code, next: i + 6 };
  }
  if (e === 'c') {
    if (!/[A-Za-z]/.test(p[i + 2] ?? '')) throw UNSUPPORTED('\\c without a letter');
    return { code: p.charCodeAt(i + 2) % 32, next: i + 3 };
  }
  if (e === '0' && !/[0-9]/.test(p[i + 2] ?? '')) return { code: 0, next: i + 2 };
  if (!/[A-Za-z0-9]/.test(e)) return { code: e.charCodeAt(0), next: i + 2 };
  return undefined;
}

/** Lee la clase que empieza en `start` (`[`): su conjunto exacto y el índice del `]`. */
function readClass(p: string, start: number): { set: CharSet; end: number } {
  let i = start + 1;
  const neg = p[i] === '^';
  if (neg) i++;
  const items: CharSet[] = [];
  // Escapes alfanuméricos (\x, \u, \c, \0, \b) y rangos con extremo escapado: la clase entera
  // cuenta como ANY (sobreaproximación). Nunca más estrecha que la lectura de 04445dc68, así
  // que r4 no amplía ninguna aceptación; solo valida su sintaxis (sustitutos incluidos).
  let wide = false;
  /** Un miembro: unidad concreta o conjunto (clase de escape); `esc` si venía escapado. */
  const member = (): { code?: number; set?: CharSet; esc?: boolean } => {
    if (p[i] !== '\\') return { code: p.charCodeAt(i++) };
    const e = p[i + 1] ?? '';
    const cls = escapeClass(e);
    if (cls) { i += 2; return { set: cls, esc: true }; }
    if (e === 'b') { i += 2; wide = true; return { code: 0x08, esc: true }; }
    const ce = charEscape(p, i);
    if (!ce) throw UNSUPPORTED(`\\${e} inside a class`);
    if (/[A-Za-z0-9]/.test(e) && CONTROL[e] === undefined) wide = true;
    i = ce.next;
    return { code: ce.code, esc: true };
  };
  while (i < p.length && p[i] !== ']') {
    const lo = member();
    if (p[i] === '-' && p[i + 1] !== undefined && p[i + 1] !== ']') {
      i++;
      const hi = member();
      if (lo.code === undefined || hi.code === undefined) throw UNSUPPORTED('class escape as a range bound');
      if (lo.code > hi.code) throw UNSUPPORTED('reversed range');
      if (lo.esc || hi.esc) wide = true;
      items.push([[lo.code, hi.code]]);
      continue;
    }
    items.push(lo.set ?? one(lo.code!));
  }
  if (p[i] !== ']') throw UNSUPPORTED('unterminated class');
  if (wide) return { set: ANY, end: i };
  const inSet = union(items);
  return { set: neg ? complement(inSet) : inSet, end: i };
}

interface Quant { min: number; max: number; next: number }
const QUANT = /^\{(\d+)(,(\d*))?\}/;
/** Cota más alta que se modela; por encima V8 satura y la lectura dejaría de ser exacta. */
const MAX_BOUND = 1e9;

/**
 * Cuantificador `{…}` en `i`, sin tope de longitud (r1c2 P1-1: con tope, `a{000…0,}` largo se
 * leía como literales). Un `{` seguido de dígito que no lo sea rechaza; undefined si es literal.
 */
function braceQuant(p: string, i: number): { min: number; max: number; len: number } | undefined {
  if (!/^\{\d/.test(p.slice(i, i + 2))) return undefined;
  const m = QUANT.exec(p.slice(i));
  if (!m) throw UNSUPPORTED('{ followed by a digit that is not a quantifier');
  const min = Number(m[1]);
  const max = m[2] === undefined ? min : m[3] === '' ? Infinity : Number(m[3]);
  if (min > MAX_BOUND || (max !== Infinity && max > MAX_BOUND)) throw UNSUPPORTED('quantifier bound too large');
  if (min > max) throw UNSUPPORTED('reversed {n,m}');
  return { min, max, len: m[0].length };
}

/** Lee el cuantificador que empieza en `i` (si no hay, {1,1}) y el `?` perezoso que lo siga. */
function readQuant(p: string, i: number): Quant {
  const c = p[i];
  let r: Quant = { min: 1, max: 1, next: i };
  if (c === '*' || c === '+') r = { min: c === '*' ? 0 : 1, max: Infinity, next: i + 1 };
  else if (c === '?') r = { min: 0, max: 1, next: i + 1 };
  else if (c === '{') {
    const b = braceQuant(p, i);
    if (b) r = { min: b.min, max: b.max, next: i + b.len };
  }
  if (r.next > i && p[r.next] === '?') r.next++;
  return r;
}

/** Salta el prefijo de grupo tras `(`: solo `?:`, `?=`, `?!`, `?<=`, `?<!` y `?<nombre>`. */
function skipGroupPrefix(p: string, i: number): number {
  if (p[i] !== '?') return i;
  const rest = p.slice(i + 1);
  if (/^(?::|=|!)/.test(rest)) return i + 2;
  if (/^<(?:=|!)/.test(rest)) return i + 3;
  const named = /^<[A-Za-z_$][A-Za-z0-9_$]*>/.exec(rest);
  if (named) return i + 1 + named[0].length;
  throw UNSUPPORTED(`group prefix (${p.slice(i, i + 3)}`);
}

/** Átomo (`lit` si es una unidad concreta; `backref` si su longitud depende de otro grupo) o grupo. */
type Node =
  | { t: 'atom'; set: CharSet; lit?: number; backref?: boolean; min: number; max: number }
  | { t: 'group'; look: boolean; branches: Node[][]; min: number; max: number };
type Atom = { set: CharSet; lit?: number; backref?: boolean };

/** Lee el escape de `p[i] === '\\'` fuera de clase: átomo (o null si es `\b`/`\B`) y siguiente índice. */
function readEscape(p: string, i: number): { atom: Atom | null; next: number } {
  const e = p[i + 1] ?? '';
  if (e === 'b' || e === 'B') return { atom: null, next: i + 2 };
  const cls = escapeClass(e);
  if (cls) return { atom: { set: cls }, next: i + 2 };
  if (/[1-9]/.test(e)) {
    let j = i + 2;
    while (/[0-9]/.test(p[j] ?? '')) j++;
    return { atom: { set: ANY, backref: true }, next: j };
  }
  if (e === 'k') {
    const m = /^<[A-Za-z_$][A-Za-z0-9_$]*>/.exec(p.slice(i + 2));
    if (!m) throw UNSUPPORTED('\\k without <name>');
    return { atom: { set: ANY, backref: true }, next: i + 2 + m[0].length };
  }
  const ce = charEscape(p, i);
  if (!ce) throw UNSUPPORTED(`\\${e}`);
  return { atom: { set: one(ce.code), lit: ce.code }, next: ce.next };
}

/** Árbol de ramas desde `i` hasta el `)` que cierra (o el final). */
function parseBranches(p: string, i: number): { branches: Node[][]; next: number } {
  const branches: Node[][] = [[]];
  while (i < p.length && p[i] !== ')') {
    const c = p[i];
    let node: Node | undefined;
    if (c === '|') { branches.push([]); i++; continue; }
    if (c === '^' || c === '$') { i++; continue; }
    if (c === '*' || c === '+' || c === '?' || (c === '{' && braceQuant(p, i)))
      throw UNSUPPORTED('quantifier without an atom');
    if (c === '(') {
      const look = /^\?(?:=|!|<=|<!)/.test(p.slice(i + 1, i + 4));
      const inner = parseBranches(p, skipGroupPrefix(p, i + 1));
      if (p[inner.next] !== ')') throw UNSUPPORTED('unterminated group');
      node = { t: 'group', look, branches: inner.branches, min: 1, max: 1 };
      i = inner.next + 1;
    } else if (c === '[') {
      const k = readClass(p, i);
      node = { t: 'atom', set: k.set, min: 1, max: 1 };
      i = k.end + 1;
    } else if (c === '\\') {
      const e = readEscape(p, i);
      i = e.next;
      if (!e.atom) continue;
      node = { t: 'atom', ...e.atom, min: 1, max: 1 };
    } else {
      const code = p.charCodeAt(i);
      node = c === '.' ? { t: 'atom', set: ANY, min: 1, max: 1 } : { t: 'atom', set: one(code), lit: code, min: 1, max: 1 };
      i++;
    }
    const q = readQuant(p, i);
    node.min = q.min;
    node.max = q.max;
    i = q.next;
    branches[branches.length - 1].push(node);
  }
  return { branches, next: i };
}

const SEQ = 'unbounded quantifiers in sequence over overlapping atoms (ReDoS risk)';
const NESTED = 'nested quantifier (ReDoS risk)';
const LOOK = 'variable-length lookaround (ReDoS risk)';
/**
 * Producto máximo de longitudes y alternativas que se solapan en una misma tirada
 * (`a?a?…`, `(a|a)…`, `a{0,999}a{0,999}` en r2). Una cota alta lo agota sola.
 */
const BUDGET = 256;

/**
 * Elemento variable aún «abierto»: puede seguir consumiendo caracteres de `set`.
 * `need` (r1c2 P1-2): entrada de «salto» de un grupo opcional; `set` es su firstSet y un átomo
 * variable solo choca con ella si admite todo lo obligatorio del grupo (`need`), porque solo
 * entonces el camino que salta el grupo puede volver a converger con el que lo toma.
 */
interface Open { set: CharSet; heavy: boolean; rw: number; need?: CharSet[] }

const fixed = (n: Node): boolean =>
  n.t === 'atom' ? !n.backref && n.min === n.max : n.look || (n.min === n.max && n.branches.length === 1 && n.branches[0].every(fixed));
const unbounded = (n: Node) => n.max === Infinity;
const nullable = (n: Node): boolean =>
  n.min === 0 || (n.t === 'atom' ? !!n.backref : n.look || n.branches.some(b => b.every(nullable)));
/** Caracteres con los que puede terminar la secuencia: lo único que sigue abierto tras ella. */
function lastSet(seq: Node[]): CharSet {
  const ss: CharSet[] = [];
  for (const n of [...seq].reverse()) {
    ss.push(n.t === 'atom' ? n.set : n.look ? NONE : union(n.branches.map(lastSet)));
    if (!nullable(n)) break;
  }
  return union(ss);
}
function firstSet(seq: Node[]): CharSet {
  const ss: CharSet[] = [];
  for (const n of seq) {
    ss.push(n.t === 'atom' ? n.set : n.look ? NONE : union(n.branches.map(firstSet)));
    if (!nullable(n)) break;
  }
  return union(ss);
}
/** Todo lo que puede consumir la secuencia (aserciones aparte). */
function allSet(seq: Node[]): CharSet {
  return union(seq.map(n => (n.t === 'atom' ? n.set : n.look ? NONE : union(n.branches.map(allSet)))));
}
/** Conjuntos de los átomos obligatorios de un grupo de una sola rama; [] (choca siempre) si no. */
function mandatory(n: Node & { t: 'group' }): CharSet[] {
  if (n.branches.length !== 1) return [];
  return n.branches[0].flatMap(m => (m.t === 'atom' && !m.backref && m.min >= 1 ? [m.set] : []));
}
const span = (n: Node) => n.max - n.min + 1;
const heavyIn = (seq: Node[]): boolean => seq.some(n =>
  n.t === 'atom' ? !!n.backref || unbounded(n) : !n.look && (unbounded(n) || n.branches.some(heavyIn)));

/** Recorre una secuencia con los elementos abiertos `open`; lanza Unsafe si hay ambigüedad. */
function walk(seq: Node[], open: Open[]): Open[] {
  /** `absorb`: conjunto del átomo variable que se añade (undefined si es grupo o retrorreferencia). */
  const add = (first: CharSet, set: CharSet, heavy: boolean, weight: number, lit?: number,
    absorb?: CharSet, skip?: Open) => {
    const hit = open.filter(o => meet(o.set, first) &&
      (!o.need || absorb === undefined || o.need.every(s => meet(absorb, s))));
    let rw = weight;
    if (hit.length) {
      if (heavy || hit.some(o => o.heavy)) throw new Unsafe(SEQ);
      rw = weight * Math.max(...hit.map(o => o.rw));
      if (rw > BUDGET) throw new Unsafe(SEQ);
    }
    if (lit !== undefined) open = open.filter(o => has(o.set, lit));
    open.push({ set, heavy, rw });
    if (skip) open.push({ ...skip, rw });
  };
  for (const n of seq) {
    if (n.t === 'atom') {
      if (n.backref) add(ANY, ANY, true, Infinity);
      else if (n.min !== n.max) add(n.set, n.set, unbounded(n), span(n), n.min >= 1 ? n.lit : undefined, n.set);
      else if (n.min >= 1 && n.lit !== undefined) { const l = n.lit; open = open.filter(o => has(o.set, l)); }
      continue;
    }
    if (n.look) {
      // r4 (fuzz): una aserción variable vuelve a recorrer lo que consume lo de fuera (O(n³)).
      if (!n.branches.every(b => b.every(fixed))) throw new Unsafe(LOOK);
      for (const b of n.branches) walk(b, []);
      continue;
    }
    const contentsFixed = n.branches.length === 1 && n.branches[0].every(fixed);
    if (n.branches.length === 1 && n.min === n.max) {
      const reps = contentsFixed ? Math.min(n.min, 1) : Math.min(n.min, 9); // 2^9 > BUDGET
      for (let r = 0; r < reps; r++) open = walk(n.branches[0], open);
      // Fail-closed (r1): lo que queda abierto al salir de un grupo cuenta como «admite cualquier carácter».
      open = open.map(o => ({ ...o, set: ANY, need: undefined }));
      continue;
    }
    if (!contentsFixed && n.max > 1) throw new Unsafe(NESTED);
    // r1c3 P1-1: lo que cada rama deja abierto por dentro (`[ab]*` antes de una `a` que admite)
    // sigue abierto al salir del grupo; no basta su borde final (lastSet).
    const innerOpen = n.branches.flatMap(b => walk(b, []));
    const inner = innerOpen.map(o => o.set);
    // r2 P1-1: y sale con su presupuesto. Lo abierto por dentro (`[ab]{0,15}` en `a[ab]{0,15}a`)
    // ya combina `rw` longitudes; el grupo las multiplica por sus ramas, no las reinicia.
    const weight = n.branches.length * span(n) * Math.max(1, ...innerOpen.map(o => o.rw));
    const heavy = unbounded(n) || n.branches.some(heavyIn);
    const first = union(n.branches.map(firstSet));
    // r1c2 P1-2: un grupo repetible puede seguir consumiendo su siguiente iteración, que empieza
    // por su firstSet: queda abierto con todo lo que puede consumir, no solo con su borde final.
    const set = n.max > 1 ? union(n.branches.map(allSet)) : union([...n.branches.map(lastSet), ...inner]);
    // Uno opcional (o con rama vacía) puede saltarse: lo que siga puede empezar donde empezaba él.
    const skip = n.max === 1 && nullable(n) ? { set: first, heavy, rw: 0, need: mandatory(n) } : undefined;
    add(first, set, heavy, weight, undefined, undefined, skip);
  }
  return open;
}

/**
 * Ambigüedad en secuencia (r1 y r2 P1-1). Cada rama de la alternancia superior se mira por
 * separado. Dos elementos variables que pueden consumir el mismo carácter sin un literal
 * obligatorio en medio que el primero no admita forman una tirada: se rechaza si alguno no
 * tiene cota o si el producto de longitudes y alternativas pasa de BUDGET.
 * Un literal solo separa fuera de grupos opcionales, alternancias y aserciones.
 * r4: el solapamiento es exacto (intervalos) y lo que el analizador no modela rechaza.
 */
function sequenceReason(p: string): string | undefined {
  try {
    const { branches, next } = parseBranches(p, 0);
    if (next < p.length) throw UNSUPPORTED('unbalanced parenthesis');
    for (const b of branches) walk(b, []);
  } catch (e) {
    if (e instanceof Unsafe) return e.message;
    throw e;
  }
  return undefined;
}

/** Grupo cuantificado sin cota que contiene otro cuantificador o una alternancia: `(a+)+`, `(a|aa)*`. */
function nestingReason(pattern: string): string | undefined {
  const stack: { quant: boolean; alt: boolean }[] = [{ quant: false, alt: false }];
  for (let i = 0; i < pattern.length; i++) {
    const c = pattern[i];
    if (c === '\\') { i++; continue; }
    if (c === '[') {
      for (i++; i < pattern.length && pattern[i] !== ']'; i++) if (pattern[i] === '\\') i++;
      continue;
    }
    const top = stack[stack.length - 1];
    if (c === '(') { stack.push({ quant: false, alt: false }); continue; }
    if (c === '|') { top.alt = true; continue; }
    if (c === '+' || c === '*' || c === '{') { top.quant = true; continue; }
    if (c === ')') {
      if (stack.length === 1) return 'unbalanced parenthesis';
      const g = stack.pop()!;
      const next = pattern[i + 1];
      const quantified = next === '+' || next === '*' || next === '{';
      if (quantified && (g.quant || g.alt)) return NESTED;
      const parent = stack[stack.length - 1];
      parent.quant = parent.quant || g.quant || quantified;
      parent.alt = parent.alt || g.alt;
    }
  }
  return undefined;
}

/**
 * Motivo de rechazo de un patrón de esquema, o undefined si se acepta. Conservador:
 * un falso positivo rechaza el esquema con error explícito (L11).
 * r3 P1-1: cualquier unidad sustituta, literal o escapada, rechaza (la bandera `u` no se usa).
 */
export function unsafePatternReason(pattern: string): string | undefined {
  if (/[\uD800-\uDFFF]/.test(pattern)) return SURROGATE;
  return nestingReason(pattern) ?? sequenceReason(pattern);
}
