// SE-489 M6 — elección de destino a partir de las señales de la petición y de los candidatos.
// Los umbrales son hipótesis de diseño: su medición sobre el banco está pendiente (AC-5, AC-6).
import type { RagHit } from '../../rag/types.js';
import type { RetrievalRequest } from '../route.js';
import { structuralCues } from './m3-structure.js';

export interface RouteChoice {
  route: 'M0' | 'M1' | 'M3' | 'M4' | 'M5';
  motive: string;
}

// Límites con `\p{L}`: `\b` y `\w` no cuentan las vocales acentuadas («sustituyó»).
const TEMPORAL = /(?<![\p{L}])(vigentes?|vigencias?|revisi(?:[oó]n|ones)|versi(?:[oó]n|ones)|derog\p{L}*|sustitu\p{L}*|reempla[zc]\p{L}*|superseded?)(?![\p{L}])/iu;
const EXACT_ID = /\b[A-Z]{2,6}-(?:\d{4}-)?\d{1,5}\b/;
const NEGATION = /(?<![\p{L}])(no|nunca|sin|salvo|excepto|tampoco|ni)(?![\p{L}])/iu;
/** Candidatos mirados para medir la dispersión, y documentos distintos que la definen. */
const TOP = 5;
const CONCENTRATED = 2;
const DISPERSED = 4;

/** AC-7: motivo por el que el presupuesto de la petición no permite M4, o `undefined` si lo permite. */
export function m4BudgetBlock(req: RetrievalRequest): string | undefined {
  if (!req.budgetDeclared) return 'dispersed-no-budget';
  // Una llamada para los candidatos y al menos otra para el modelo.
  if (req.budget.maxModelCalls < 2 || req.budget.maxInputTokens < 1) return 'dispersed-no-model-budget';
  return undefined;
}

/** Señales de la propia petición. `undefined`: hay que mirar los candidatos. */
export function chooseByQuery(req: RetrievalRequest): RouteChoice | undefined {
  if (req.asOf) return { route: 'M5', motive: 'as-of' };
  if (TEMPORAL.test(req.query)) return { route: 'M5', motive: 'temporal' };
  if (structuralCues(req.query).length) return { route: 'M3', motive: 'structural-reference' };
  if (EXACT_ID.test(req.query)) return { route: 'M0', motive: 'exact-identifier' };
  if (NEGATION.test(req.query)) return { route: 'M0', motive: 'negation' };
  return undefined;
}

export interface ChoiceOptions {
  /** Enruta a M4 el caso disperso. Apagado: ver la condición del informe de M4. */
  m4Routing?: boolean;
}

/** Confianza (acuerdo de los recuperadores en el primer puesto) y dispersión (documentos distintos). */
export function chooseByCandidates(req: RetrievalRequest, hits: readonly RagHit[], o: ChoiceOptions = {}): RouteChoice {
  const top = hits[0];
  if (!top) return { route: 'M0', motive: 'no-candidates' };
  const dense = hits.some(h => h.signals.denseRank !== undefined);
  const lexical = hits.some(h => h.signals.bm25Rank !== undefined);
  if ((!dense || top.signals.denseRank === 1) && (!lexical || top.signals.bm25Rank === 1)) {
    return { route: 'M0', motive: 'confident' };
  }
  const docs = new Set(hits.slice(0, TOP).map(h => `${h.dome}\u0000${h.path}`)).size;
  if (docs <= CONCENTRATED) return { route: 'M1', motive: 'low-confidence-concentrated' };
  if (docs < DISPERSED) return { route: 'M0', motive: 'low-confidence' };
  const blocked = m4BudgetBlock(req);
  if (blocked) return { route: 'M0', motive: blocked };
  if (!o.m4Routing) return { route: 'M0', motive: 'dispersed-m4-withheld' };
  return { route: 'M4', motive: 'low-confidence-dispersed' };
}
