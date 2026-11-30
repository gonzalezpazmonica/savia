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

interface Quant { unbounded: boolean; optional: boolean; next: number }

/** Lee el cuantificador que empieza en `i` (si lo hay) y el `?` perezoso que lo siga. */
function readQuant(p: string, i: number): Quant {
  const c = p[i];
  let r: Quant = { unbounded: false, optional: false, next: i };
  if (c === '*' || c === '+') r = { unbounded: true, optional: c === '*', next: i + 1 };
  else if (c === '?') r = { unbounded: false, optional: true, next: i + 1 };
  else if (c === '{') {
    const m = /^\{(\d+)(,(\d*))?\}/.exec(p.slice(i, i + 32));
    if (m) r = { unbounded: m[2] !== undefined && m[3] === '', optional: Number(m[1]) === 0, next: i + m[0].length };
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

/**
 * Dos cuantificadores sin cota (`*`, `+`, `{n,}`) solo se admiten si entre ellos hay un
 * literal obligatorio que el átomo del primero no admite (`^[^@]+@[^@]+$`). Si no,
 * `^a*a*a*b$` o `^.*.*=$` retroceden de forma polinómica (r1 P1-1: 3,9 s con 41 caracteres).
 */
function sequenceReason(p: string): string | undefined {
  let open: Pred | undefined;
  for (let i = 0; i < p.length;) {
    const c = p[i];
    let atom: Pred | undefined;
    let literal: string | undefined;
    if (c === '(') { i = skipGroupPrefix(p, i + 1); continue; }
    if (c === '|' || c === '^' || c === '$') { i++; continue; }
    if (c === ')' || c === '.') { atom = ANY; i++; }
    else if (c === '[') { const k = readClass(p, i); atom = k.pred; i = k.end + 1; }
    else if (c === '\\') {
      const e = p[i + 1] ?? '';
      i += 2;
      if (e === 'b' || e === 'B') continue;
      const cls = escapeClass(e);
      if (cls) atom = cls;
      else if (CONTROL[e] || !/[A-Za-z0-9]/.test(e)) literal = CONTROL[e] ?? e;
      else atom = ANY;
    } else { literal = c; i++; }
    const q = readQuant(p, i);
    i = q.next;
    if (q.unbounded) {
      if (open) return 'unbounded quantifiers in sequence over overlapping atoms (ReDoS risk)';
      const lit = literal;
      open = atom ?? (ch => ch === lit);
      continue;
    }
    if (open && literal !== undefined && !q.optional && !open(literal)) open = undefined;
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
