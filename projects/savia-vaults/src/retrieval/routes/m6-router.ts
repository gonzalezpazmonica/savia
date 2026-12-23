// SE-489 M6 — router determinista y auditable: señales explícitas de la petición y, solo si no
// deciden, de los candidatos de M0 eligen entre M0, M1, M3, M4 y M5. El motivo queda en la traza
// (`m6:route <ruta> <motivo>`). La consulta decide; el contenido de las notas no elige ruta.
// AC-7: M4 solo con presupuesto declarado en la petición y con margen para llamar al modelo.
// El informe de M4 pide que M6 no enrute a M4 hasta medir sus hipótesis de reapertura
// (docs/audits/20261030-se489-m4.md): por defecto ese caso va a M0. Lo decide la operadora.
// Los umbrales son hipótesis de diseño: su medición sobre el banco está pendiente (AC-5, AC-6).
import type { RagHit } from '../../rag/types.js';
import {
  ROUTE_CONTRACT_VERSION, getRoute, registerRoute,
  type RetrievalRequest, type RetrievalRoute, type RouteContext,
} from '../route.js';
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
  if (!req.budgetDeclared) return { route: 'M0', motive: 'dispersed-no-budget' };
  // Una llamada para los candidatos y al menos otra para el modelo.
  if (req.budget.maxModelCalls < 2 || req.budget.maxInputTokens < 1) return { route: 'M0', motive: 'dispersed-no-model-budget' };
  if (!o.m4Routing) return { route: 'M0', motive: 'dispersed-m4-withheld' };
  return { route: 'M4', motive: 'low-confidence-dispersed' };
}

export interface M6Options extends ChoiceOptions {
  id?: string;
  /** Solo tests: sustituye el destino ya decidido, para ejercitar la delegación a cada ruta. */
  override?: (choice: RouteChoice) => RouteChoice;
}

export function createM6Router(o: M6Options = {}): RetrievalRoute {
  return {
    id: o.id ?? 'M6',
    description: 'Router determinista entre M0, M1, M3 y M5 (M4 apagado) según señales de la consulta y los candidatos',
    contractVersion: ROUTE_CONTRACT_VERSION,
    // Con `asOf` siempre delega en M5, que lo soporta.
    supportsAsOf: true,
    requiresDeclaredBudget: false,
    async run(req, ctx) {
      // Los candidatos del sondeo se reutilizan en la ruta elegida: no se buscan ni se pagan dos veces.
      const cache = new Map<string, Promise<RagHit[]>>();
      const candidates: RouteContext['candidates'] = async (q, opts = {}) => {
        const key = JSON.stringify([q, opts.k ?? req.k, opts.mode ?? req.mode]);
        let found = cache.get(key);
        if (!found) cache.set(key, (found = ctx.candidates(q, opts)));
        return [...await found];
      };
      const decided = chooseByQuery(req)
        ?? chooseByCandidates(req, await candidates(req.query, { k: req.k, mode: req.mode }), o);
      const choice = o.override ? o.override(decided) : decided;
      ctx.step('m6:route', `${choice.route} ${choice.motive}`);
      return getRoute(choice.route).run(req, { ...ctx, candidates });
    },
  };
}

export const M6_ROUTER = createM6Router();

registerRoute(M6_ROUTER);
