// L12: defensa en profundidad contra ReDoS en los patrones de esquema (YAML de la cúpula).
// Heurística conservadora, no prueba (L11): ante la duda rechaza, con error explícito.

type Pred = (ch: string) => boolean;
const ANY: Pred = () => true;
const DIGIT: Pred = c => c >= '0' && c <= '9';
const WORD: Pred = c => /^[A-Za-z0-9_]$/.test(c);
const SPACE: Pred = c => /^\s$/.test(c);
const CONTROL: Record<string, string> = { n: '\n', t: '\t', r: '\r', f: '\f', v: '\v' };

/** Predicado de una clase de escape (`\d`, `\W`…); undefined si no es una de ellas. */
function escapeClass(e: string): Pred | undefined {
  const base = ({ d: DIGIT, w: WORD, s: SPACE } as Record<string, Pred>)[e.toLowerCase()];
  if (!base) return undefined;
  return e === e.toLowerCase() ? base : c => !base(c);
}

/** Lee la clase que empieza en `start` (`[`): su predicado (ANY si no se entiende) y el índice del `]`. */
function readClass(p: string, start: number): { pred: Pred; end: number } {
  let i = start + 1;
  const neg = p[i] === '^';
  if (neg) i++;
  const items: Pred[] = [];
  let unknown = false;
  for (; i < p.length && p[i] !== ']'; i++) {
    let lo = p[i];
    if (lo === '\\') {
      const e = p[++i] ?? '';
      const cls = escapeClass(e);
      if (cls) { items.push(cls); continue; }
      if (/[A-Za-z0-9]/.test(e) && !CONTROL[e]) { unknown = true; continue; }
      lo = CONTROL[e] ?? e;
    }
    if (p[i + 1] === '-' && p[i + 2] !== undefined && p[i + 2] !== ']' && p[i + 2] !== '\\') {
      const a = lo.charCodeAt(0), b = p[i + 2].charCodeAt(0);
      items.push(c => c.charCodeAt(0) >= a && c.charCodeAt(0) <= b);
      i += 2;
      continue;
    }
    const lit = lo;
    items.push(c => c === lit);
  }
  if (unknown) return { pred: ANY, end: i };
  const inSet: Pred = c => items.some(f => f(c));
  return { pred: neg ? c => !inSet(c) : inSet, end: i };
}

interface Quant { min: number; max: number; next: number }

/** Lee el cuantificador que empieza en `i` (si no hay, {1,1}) y el `?` perezoso que lo siga. */
function readQuant(p: string, i: number): Quant {
  const c = p[i];
  let r: Quant = { min: 1, max: 1, next: i };
  if (c === '*' || c === '+') r = { min: c === '*' ? 0 : 1, max: Infinity, next: i + 1 };
  else if (c === '?') r = { min: 0, max: 1, next: i + 1 };
  else if (c === '{') {
    const m = /^\{(\d+)(,(\d*))?\}/.exec(p.slice(i, i + 32));
    if (m) {
      const min = Number(m[1]);
      const max = m[2] === undefined ? min : m[3] === '' ? Infinity : Number(m[3]);
      r = { min, max, next: i + m[0].length };
    }
  }
  if (r.next > i && p[r.next] === '?') r.next++;
  return r;
}

/** Salta el prefijo de un grupo especial (`?:`, `?=`, `?!`, `?<=`, `?<!`, `?<nombre>`) tras `(`. */
function skipGroupPrefix(p: string, i: number): number {
  if (p[i] !== '?') return i;
  i++;
  if (p[i] === '<' && p[i + 1] !== '=' && p[i + 1] !== '!') {
    while (i < p.length && p[i] !== '>') i++;
    return i + 1;
  }
  return i + (p[i] === '<' ? 2 : 1);
}

/** Átomo (`lit` si es un carácter concreto; `backref` si su longitud depende de otro grupo) o grupo. */
type Node =
  | { t: 'atom'; pred: Pred; lit?: string; backref?: boolean; min: number; max: number }
  | { t: 'group'; look: boolean; branches: Node[][]; min: number; max: number };

const HEX = /^[0-9A-Fa-f]+$/;

/** Lee el escape de `p[i] === '\\'`: nodo (o null si es `\b`/`\B`) y siguiente índice. */
function readEscape(p: string, i: number): { atom: { pred: Pred; lit?: string; backref?: boolean } | null; next: number } {
  const e = p[i + 1] ?? '';
  const lit = (ch: string, next: number) => ({ atom: { pred: (c: string) => c === ch, lit: ch }, next });
  if (e === 'b' || e === 'B') return { atom: null, next: i + 2 };
  const cls = escapeClass(e);
  if (cls) return { atom: { pred: cls }, next: i + 2 };
  if (CONTROL[e]) return lit(CONTROL[e], i + 2);
  if (e === 'x' && HEX.test(p.slice(i + 2, i + 4)) && p.slice(i + 2, i + 4).length === 2)
    return lit(String.fromCharCode(parseInt(p.slice(i + 2, i + 4), 16)), i + 4);
  if (e === 'u' && HEX.test(p.slice(i + 2, i + 6)) && p.slice(i + 2, i + 6).length === 4)
    return lit(String.fromCharCode(parseInt(p.slice(i + 2, i + 6), 16)), i + 6);
  if (e === 'c' && /[A-Za-z]/.test(p[i + 2] ?? '')) return lit(String.fromCharCode(p.charCodeAt(i + 2) % 32), i + 3);
  if (e === '0' && !/[0-9]/.test(p[i + 2] ?? '')) return lit('\0', i + 2);
  if (/[1-9]/.test(e)) {
    let j = i + 2;
    while (/[0-9]/.test(p[j] ?? '')) j++;
    return { atom: { pred: ANY, backref: true }, next: j };
  }
  if (e === 'k' && p[i + 2] === '<' && p.indexOf('>', i) > 0) return { atom: { pred: ANY, backref: true }, next: p.indexOf('>', i) + 1 };
  if (/[A-Za-z0-9]/.test(e)) return { atom: { pred: ANY }, next: i + 2 };
  return lit(e, i + 2);
}

/** Árbol de ramas desde `i` hasta el `)` que cierra (o el final). */
function parseBranches(p: string, i: number): { branches: Node[][]; next: number } {
  const branches: Node[][] = [[]];
  while (i < p.length && p[i] !== ')') {
    const c = p[i];
    let node: Node | undefined;
    if (c === '|') { branches.push([]); i++; continue; }
    if (c === '^' || c === '$') { i++; continue; }
    if (c === '(') {
      const look = p[i + 1] === '?' && (p[i + 2] === '=' || p[i + 2] === '!' || (p[i + 2] === '<' && (p[i + 3] === '=' || p[i + 3] === '!')));
      const inner = parseBranches(p, skipGroupPrefix(p, i + 1));
      node = { t: 'group', look, branches: inner.branches, min: 1, max: 1 };
      i = inner.next + 1;
    } else if (c === '[') {
      const k = readClass(p, i);
      node = { t: 'atom', pred: k.pred, min: 1, max: 1 };
      i = k.end + 1;
    } else if (c === '\\') {
      const e = readEscape(p, i);
      i = e.next;
      if (!e.atom) continue;
      node = { t: 'atom', ...e.atom, min: 1, max: 1 };
    } else {
      node = c === '.' ? { t: 'atom', pred: ANY, min: 1, max: 1 } : { t: 'atom', pred: ch => ch === c, lit: c, min: 1, max: 1 };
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
/**
 * Producto máximo de longitudes y alternativas que se solapan en una misma tirada
 * (`a?a?…`, `(a|a)…`, `a{0,999}a{0,999}` en r2). Una cota alta lo agota sola.
 */
const BUDGET = 256;

class Unsafe extends Error {}

/** Elemento variable aún «abierto»: puede seguir consumiendo caracteres que admite `pred`. */
interface Open { pred: Pred; heavy: boolean; rw: number }

const NONE: Pred = () => false;
const union = (ps: Pred[]): Pred => (ps.length === 0 ? NONE : c => ps.some(f => f(c)));
const fixed = (n: Node): boolean =>
  n.t === 'atom' ? !n.backref && n.min === n.max : n.look || (n.min === n.max && n.branches.length === 1 && n.branches[0].every(fixed));
const unbounded = (n: Node) => n.max === Infinity;
const nullable = (n: Node): boolean =>
  n.min === 0 || (n.t === 'atom' ? !!n.backref : n.look || n.branches.some(b => b.every(nullable)));
/** Caracteres con los que puede terminar la secuencia: lo único que sigue abierto tras ella. */
function lastPred(seq: Node[]): Pred {
  const ps: Pred[] = [];
  for (const n of [...seq].reverse()) {
    ps.push(n.t === 'atom' ? n.pred : n.look ? NONE : union(n.branches.map(lastPred)));
    if (!nullable(n)) break;
  }
  return union(ps);
}
function firstPred(seq: Node[]): Pred {
  const ps: Pred[] = [];
  for (const n of seq) {
    ps.push(n.t === 'atom' ? n.pred : n.look ? NONE : union(n.branches.map(firstPred)));
    if (!nullable(n)) break;
  }
  return union(ps);
}
const span = (n: Node) => n.max - n.min + 1;
const heavyIn = (seq: Node[]): boolean => seq.some(n =>
  n.t === 'atom' ? !!n.backref || unbounded(n) : !n.look && (unbounded(n) || n.branches.some(heavyIn)));

/** Recorre una secuencia con los elementos abiertos `open`; lanza Unsafe si hay ambigüedad. */
function walk(seq: Node[], open: Open[], meet: (a: Pred, b: Pred) => boolean): Open[] {
  const add = (first: Pred, pred: Pred, heavy: boolean, weight: number, lit?: string) => {
    const hit = open.filter(o => meet(o.pred, first));
    let rw = weight;
    if (hit.length) {
      if (heavy || hit.some(o => o.heavy)) throw new Unsafe(SEQ);
      rw = weight * Math.max(...hit.map(o => o.rw));
      if (rw > BUDGET) throw new Unsafe(SEQ);
    }
    if (lit !== undefined) open = open.filter(o => o.pred(lit));
    open.push({ pred, heavy, rw });
  };
  for (const n of seq) {
    if (n.t === 'atom') {
      if (n.backref) add(ANY, ANY, true, Infinity);
      else if (n.min !== n.max) add(n.pred, n.pred, unbounded(n), span(n), n.min >= 1 ? n.lit : undefined);
      else if (n.min >= 1 && n.lit !== undefined) { const l = n.lit; open = open.filter(o => o.pred(l)); }
      continue;
    }
    if (n.look) { for (const b of n.branches) walk(b, [], meet); continue; }
    const contentsFixed = n.branches.length === 1 && n.branches[0].every(fixed);
    if (n.branches.length === 1 && n.min === n.max) {
      const reps = contentsFixed ? Math.min(n.min, 1) : Math.min(n.min, 9); // 2^9 > BUDGET
      for (let r = 0; r < reps; r++) open = walk(n.branches[0], open, meet);
      // Fail-closed (r1): lo que queda abierto al salir de un grupo cuenta como «admite cualquier carácter».
      open = open.map(o => ({ ...o, pred: ANY }));
      continue;
    }
    if (!contentsFixed && n.max > 1) throw new Unsafe(NESTED);
    for (const b of n.branches) walk(b, [], meet);
    const weight = n.branches.length * span(n);
    const heavy = unbounded(n) || n.branches.some(heavyIn);
    add(union(n.branches.map(firstPred)), union(n.branches.map(lastPred)), heavy, weight);
  }
  return open;
}

/**
 * Ambigüedad en secuencia (r1 y r2 P1-1). Cada rama de la alternancia superior se mira por
 * separado. Dos elementos variables que pueden consumir el mismo carácter sin un literal
 * obligatorio en medio que el primero no admita forman una tirada: se rechaza si alguno no
 * tiene cota o si el producto de longitudes y alternativas pasa de BUDGET.
 * Un literal solo separa fuera de grupos opcionales, alternancias y aserciones.
 */
function sequenceReason(p: string): string | undefined {
  const sample = new Set<string>(p);
  for (let c = 0; c < 256; c++) sample.add(String.fromCharCode(c));
  for (const c of '\u0100\u00a0\u1680\u2000\u2028\u2029\u202f\u3000\ufeff\u4e00\uffff') sample.add(c);
  const { branches } = parseBranches(p, 0);
  for (const s of [...p.matchAll(/\\(?:x([0-9A-Fa-f]{2})|u([0-9A-Fa-f]{4}))/g)]) sample.add(String.fromCharCode(parseInt(s[1] ?? s[2], 16)));
  const chars = [...sample];
  const meet = (a: Pred, b: Pred) => chars.some(c => a(c) && b(c));
  try {
    for (const b of branches) walk(b, [], meet);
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
      if (quantified && (g.quant || g.alt)) return 'nested quantifier (ReDoS risk)';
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
 */
export function unsafePatternReason(pattern: string): string | undefined {
  return nestingReason(pattern) ?? sequenceReason(pattern);
}
