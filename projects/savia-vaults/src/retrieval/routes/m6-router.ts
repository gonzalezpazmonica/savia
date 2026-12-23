// SE-489 M6 — router determinista y auditable: señales explícitas de la petición y, solo si no
// deciden, de los candidatos de M0 eligen entre M0, M1, M3, M4 y M5. El motivo queda en la traza
// (`m6:route <ruta> <motivo>`). La consulta decide; el contenido de las notas no elige ruta.
// AC-7: M4 solo con presupuesto declarado en la petición y con margen para llamar al modelo.
// El informe de M4 pide que M6 no enrute a M4 hasta medir sus hipótesis de reapertura
// (docs/audits/20261030-se489-m4.md): por defecto ese caso va a M0. Lo decide la operadora.
import type { RagHit } from '../../rag/types.js';
import {
  ROUTE_CONTRACT_VERSION, getRoute, registerRoute,
  type RetrievalRequest, type RetrievalRoute, type RouteContext,
} from '../route.js';
import { chooseByCandidates, chooseByQuery, m4BudgetBlock, type ChoiceOptions, type RouteChoice } from './m6-choice.js';

export interface M6Options extends ChoiceOptions {
  id?: string;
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
      // AC-7: el runner solo exige presupuesto a la ruta pedida; al delegar se comprueba aquí,
      // venga de donde venga la elección.
      const blocked = decided.route === 'M4' ? m4BudgetBlock(req) : undefined;
      const choice: RouteChoice = blocked ? { route: 'M0', motive: blocked } : decided;
      ctx.step('m6:route', `${choice.route} ${choice.motive}`);
      return getRoute(choice.route).run(req, { ...ctx, candidates });
    },
  };
}

export const M6_ROUTER = createM6Router();

registerRoute(M6_ROUTER);
