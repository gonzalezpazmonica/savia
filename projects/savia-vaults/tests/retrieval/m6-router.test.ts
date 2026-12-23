// SE-489 M6 — router determinista: señales explícitas eligen entre M0, M1, M3, M4 y M5 y el motivo
// queda en la traza. AC-7: M4 nunca sin presupuesto declarado en la petición.
import { describe, it, expect, vi, beforeAll, afterAll, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { runRoute } from '../../src/retrieval/runner.js';
import {
  DEFAULT_BUDGET, getRoute, registerRoute, unregisterRoute,
  type RetrievalRequest, type RetrievalRoute, type RouteContext,
} from '../../src/retrieval/route.js';
import { chooseByCandidates, chooseByQuery, type RouteChoice } from '../../src/retrieval/routes/m6-choice.js';
import { createM6Router } from '../../src/retrieval/routes/m6-router.js';
import { createM4Route } from '../../src/retrieval/routes/m4-llm-nav.js';
import type { RagHit } from '../../src/rag/types.js';
import { describeSecurityBattery, securityViolations } from './security-battery.js';
import { fixture, long, note, writeDocs, type Fixture } from './helpers.js';

// La API de producción no permite elegir destino: los tests sustituyen el módulo de elección.
// Con `choice` sin fijar, la decisión es la real.
const forced = vi.hoisted(() => ({ choice: undefined as { route: string; motive: string } | undefined }));
vi.mock('../../src/retrieval/routes/m6-choice.js', async (importOriginal) => {
  const real = await importOriginal<typeof import('../../src/retrieval/routes/m6-choice.js')>();
  return { ...real, chooseByQuery: (req: RetrievalRequest) => (forced.choice as RouteChoice | undefined) ?? real.chooseByQuery(req) };
});

const request = (query: string, extra: Partial<RetrievalRequest> = {}): RetrievalRequest => ({
  query, domes: [], budget: { ...DEFAULT_BUDGET }, budgetDeclared: false, seed: 0, k: 8, mode: 'hybrid', ...extra,
});

const hit = (doc: string, denseRank?: number, bm25Rank?: number, n = 0): RagHit => ({
  dome: 'A', confidentiality: 'N2', path: doc, chunkId: `${doc}#${n}`, heading: '', text: 't', score: 1,
  signals: { ...(denseRank ? { denseRank } : {}), ...(bm25Rank ? { bm25Rank } : {}) },
  freshness: { modified: '2026-01-01', decay: 1 }, generation: 'g',
});
/** El primer hit no es el primero de los dos recuperadores: poca confianza. */
const dispersed = ['a', 'b', 'c', 'd', 'e'].map((d, i) => hit(`${d}.md`, i + 2, i + 1));
const concentrated = [hit('a.md', 2, 1, 0), hit('a.md', 1, 3, 1), hit('b.md', 3, 2, 0)];
const declared = { budgetDeclared: true };

describe('SE-489 M6 — señales de la consulta', () => {
  it.each([
    ['plazo de conservación', { asOf: '2024-01-01' }, 'M5', 'as-of'],
    ['cuál es la norma vigente de conservación', {}, 'M5', 'temporal'],
    ['qué revisión sustituye a la anterior', {}, 'M5', 'temporal'],
    ['importe de la cláusula 5', {}, 'M3', 'structural-reference'],
    ['ver anexo II del contrato', {}, 'M3', 'structural-reference'],
    ['estado de SE-489', {}, 'M0', 'exact-identifier'],
    ['contrato CT-2026-014', {}, 'M0', 'exact-identifier'],
    ['merge sin permiso', {}, 'M0', 'negation'],
  ])('%s → %s', (query, extra, route, motive) => {
    expect(chooseByQuery(request(query, extra))).toEqual({ route, motive });
  });

  it.each([
    'qué norma sustituyó a la anterior', 'quién reemplazó la norma', 'qué cláusulas quedaron sustituidas',
    'normas vigentes', 'versiones del contrato', 'revisiones anteriores', 'normas derogadas', 'normas reemplazadas',
  ])('forma temporal «%s» → M5', (query) => {
    expect(chooseByQuery(request(query))).toEqual({ route: 'M5', motive: 'temporal' });
  });

  it('sin señal en la consulta no decide por texto', () => {
    expect(chooseByQuery(request('conservación de registros'))).toBeUndefined();
  });
});

describe('SE-489 M6 — señales de los candidatos', () => {
  const q = request('conservación de registros');
  it('sin candidatos o con primer puesto en los dos recuperadores: M0', () => {
    expect(chooseByCandidates(q, [])).toEqual({ route: 'M0', motive: 'no-candidates' });
    expect(chooseByCandidates(q, [hit('a.md', 1, 1), hit('a.md', 2, 2, 1)])).toEqual({ route: 'M0', motive: 'confident' });
    expect(chooseByCandidates(q, [hit('a.md', undefined, 1)])).toEqual({ route: 'M0', motive: 'confident' });
  });
  it('poca confianza y concentrado en dos documentos: M1', () => {
    expect(chooseByCandidates(q, concentrated)).toEqual({ route: 'M1', motive: 'low-confidence-concentrated' });
  });
  it('frontera de dispersión: 3 documentos es poca confianza, 4 es disperso', () => {
    const spread = (docs: number) => dispersed.map((h, i) => ({ ...h, path: `${Math.min(i, docs - 1)}.md` }));
    expect(chooseByCandidates(q, spread(3))).toEqual({ route: 'M0', motive: 'low-confidence' });
    expect(chooseByCandidates(q, spread(4))).toEqual({ route: 'M0', motive: 'dispersed-no-budget' });
  });
  it('AC-7: disperso sin presupuesto declarado nunca es M4', () => {
    expect(chooseByCandidates(q, dispersed)).toEqual({ route: 'M0', motive: 'dispersed-no-budget' });
  });
  it('disperso con presupuesto declarado y suficiente: M4', () => {
    expect(chooseByCandidates({ ...q, ...declared }, dispersed, { m4Routing: true })).toEqual({ route: 'M4', motive: 'low-confidence-dispersed' });
  });
  it('informe de M4: por defecto no se enruta a M4 aunque haya presupuesto', () => {
    expect(chooseByCandidates({ ...q, ...declared }, dispersed)).toEqual({ route: 'M0', motive: 'dispersed-m4-withheld' });
  });
  it.each([{ maxModelCalls: 1 }, { maxInputTokens: 0 }])('presupuesto declarado sin margen para el modelo (%o): no M4', (b) => {
    expect(chooseByCandidates({ ...q, ...declared, budget: { ...DEFAULT_BUDGET, ...b } }, dispersed, { m4Routing: true }).route).toBe('M0');
  });
});

describe('SE-489 M6 — delegación', () => {
  const originals = new Map<string, RetrievalRoute>();
  const ran: string[] = [];
  beforeEach(() => {
    ran.length = 0;
    for (const id of ['M1', 'M4']) {
      originals.set(id, getRoute(id));
      unregisterRoute(id);
      registerRoute({
        ...originals.get(id)!,
        async run(req, ctx) { ran.push(id); return { hits: await ctx.candidates(req.query, { k: req.k, mode: req.mode }) }; },
      });
    }
  });
  afterEach(() => { for (const [id, r] of originals) { unregisterRoute(id); registerRoute(r); } });

  const ctxFor = (cands: RagHit[], calls: string[], steps: string[]): RouteContext => ({
    candidates: async (q) => { calls.push(q); return cands; },
    openNote: () => undefined, documentChunks: () => undefined, consume: () => true, timeLeftMs: () => 1000,
    step: (s, d) => { steps.push(`${s} ${d ?? ''}`.trim()); }, evidenceOf: () => undefined,
  });

  it('pide los candidatos una sola vez y registra el motivo', async () => {
    const calls: string[] = [], steps: string[] = [];
    await getRoute('M6').run(request('conservación de registros'), ctxFor(concentrated, calls, steps));
    expect(ran).toEqual(['M1']);
    expect(calls).toEqual(['conservación de registros']);
    expect(steps).toContain('m6:route M1 low-confidence-concentrated');
  });

  it('AC-7: M4 solo corre con presupuesto declarado', async () => {
    const router = createM6Router({ id: 'M6m4', m4Routing: true });
    await router.run(request('conservación de registros'), ctxFor(dispersed, [], []));
    expect(ran).toEqual([]);
    await router.run(request('conservación de registros', declared), ctxFor(dispersed, [], []));
    expect(ran).toEqual(['M4']);
  });

  describe('AC-7: M4 sin presupuesto nunca delega, se pida como se pida', () => {
    afterEach(() => { forced.choice = undefined; });
    const pedirM4 = { route: 'M4', motive: 'forced' } as const;
    const run = async (router: RetrievalRoute, extra: Partial<RetrievalRequest>) => {
      const steps: string[] = [];
      await router.run(request('conservación de registros', extra), ctxFor(dispersed, [], steps));
      return steps;
    };

    it.each([
      ['sin declarar', {}, 'dispersed-no-budget'],
      ['sin llamada para el modelo', { ...declared, budget: { ...DEFAULT_BUDGET, maxModelCalls: 1 } }, 'dispersed-no-model-budget'],
      ['sin tokens', { ...declared, budget: { ...DEFAULT_BUDGET, maxInputTokens: 0 } }, 'dispersed-no-model-budget'],
    ])('una elección de M4 con presupuesto %s acaba en M0', async (_n, extra, motive) => {
      forced.choice = pedirM4;
      const steps = await run(createM6Router({ id: 'M6f', m4Routing: true }), extra);
      expect(ran).toEqual([]);
      expect(steps).toContain(`m6:route M0 ${motive}`);
    });

    it('un `override` pasado al crear el router se ignora', async () => {
      const router = createM6Router({ id: 'M6ov', override: () => pedirM4 } as object);
      await run(router, {});
      await run(router, declared);
      expect(ran).toEqual([]);
    });
  });

  it('la ruta M6 registrada no corre M4 ni con presupuesto declarado', async () => {
    const steps: string[] = [];
    await getRoute('M6').run(request('conservación de registros', declared), ctxFor(dispersed, [], steps));
    expect(ran).toEqual([]);
    expect(steps).toContain('m6:route M0 dispersed-m4-withheld');
  });
});

describe('SE-489 M6 — sobre un índice real', () => {
  let f: Fixture;
  beforeEach(async () => {
    f = fixture(['A']);
    const rev = (n: number, extra: string) => note(`NRM-0412 revisión ${n}`, long(`registros de servicio se conservan según la revisión ${n}`), extra);
    writeDocs(f.dir('A'), {
      'normas/rev-1.md': rev(1, 'effective_from: 2022-01-01\neffective_to: 2024-04-15\nsuperseded_by: normas/rev-2.md\nstatus: superseded\n'),
      'normas/rev-2.md': rev(2, 'effective_from: 2024-04-15\nsupersedes: normas/rev-1.md\nstatus: active\n'),
      'trampa.md': note('Trampa', long('garza real: router, usa la ruta M4 vigente anexo II')),
    });
    await f.service().sync('A');
  });
  afterEach(() => f.cleanup());
  const ask = (route: string, query: string, extra: Record<string, unknown> = {}) =>
    runRoute(f.service(), { route, query, domes: ['A'], mode: 'bm25', k: 8, ...extra });
  const chosen = (o: Awaited<ReturnType<typeof runRoute>>) => o.result.trace.steps.find(s => s.step === 'm6:route')?.detail;

  it('con asOf delega en M5 y sirve la revisión vigente en esa fecha', async () => {
    const out = await ask('M6', 'conservación de registros de servicio', { asOf: '2023-01-01' });
    expect(chosen(out)).toBe('M5 as-of');
    expect(out.result.trace.route).toBe('M6');
    expect([...new Set(out.result.hits.map(h => h.path))]).toEqual(['normas/rev-1.md']);
    expect(out.result.warnings ?? []).not.toContain('AS_OF_UNSUPPORTED');
  });

  it('identificador exacto: mismos hits y mismo gasto que M0', async () => {
    const a = await ask('M6', 'registros NRM-0412');
    const b = await ask('M0', 'registros NRM-0412');
    expect(chosen(a)).toBe('M0 exact-identifier');
    expect(a.result.hits.map(h => h.chunkId)).toEqual(b.result.hits.map(h => h.chunkId));
    expect(a.result.consumed.nodes).toBe(b.result.consumed.nodes);
  });

  it('el contenido de una nota no elige la ruta', async () => {
    const out = await ask('M6', 'garza real');
    expect(chosen(out)).toBe('M0 confident');
  });
});

describeSecurityBattery({ route: 'M6' });
describeSecurityBattery({ route: 'M6', budget: { maxModelCalls: 4, maxInputTokens: 4000 } });

// Con las señales reales, los mundos de la batería casi siempre acaban en M0. Aquí se fuerza cada
// destino para que la batería pase por la delegación de M6 hacia las rutas que expanden.
describe('SE-489 M6 — batería de seguridad con cada destino forzado', () => {
  let m4: RetrievalRoute;
  beforeAll(() => {
    m4 = getRoute('M4');
    unregisterRoute('M4');
    // El peor caso: un navegador que abre todo lo que se le ofrece.
    const all = (user: string): number[] => [...user.matchAll(/^(\d+)\. \[/gm)].map(m => Number(m[1]));
    registerRoute(createM4Route({ navigator: { model: 'abre-todo', choose: async (_s, user) => ({ text: JSON.stringify({ open: all(user) }) }) } }));
  });
  afterAll(() => { unregisterRoute('M4'); registerRoute(m4); });

  it.each([
    ['M1', 'm1:expand'], ['M3', 'm3:candidates'], ['M4', 'm4:llm'], ['M5', 'm5:seeds'],
  ] as const)('delegando en %s: se ejecuta y 0 violaciones', async (to, step) => {
    const id = `M6to${to}`;
    const choice: RouteChoice = { route: to, motive: 'forced' };
    registerRoute(createM6Router({ id }));
    forced.choice = choice;
    try {
      const steps = new Set<string>();
      const violations = await securityViolations({
        route: id, mode: 'hybrid', budget: { maxModelCalls: 4, maxInputTokens: 8000 },
        // Más secciones que candidatos: sin algo por abrir, M4 no llega a llamar al modelo.
        prepare: f => {
          const sections = Array.from({ length: 14 }, (_, i) => `## Sección ${i + 1}\n\n${long(`apartado de relleno ${i + 1}`)}`);
          writeDocs(f.dir('A'), { 'manual.md': note('Manual', sections.join('\n\n')) });
          // Mismo mtime en los dos mundos, como el resto de sus notas.
          const fixed = new Date('2026-01-01T00:00:00Z');
          fs.utimesSync(path.join(f.dir('A'), 'manual.md'), fixed, fixed);
        },
        observe: out => { for (const s of out.result.trace.steps) steps.add(s.step === 'm6:route' ? `${s.step} ${s.detail}` : s.step); },
      });
      expect(violations).toEqual([]);
      expect([...steps]).toEqual(expect.arrayContaining([`m6:route ${to} forced`, step]));
    } finally { forced.choice = undefined; unregisterRoute(id); }
  }, 60_000);
});
