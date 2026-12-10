// SE-395 AC16 (explain determinista).
import { describe, it, expect } from 'vitest';
import { selectDestinations } from '../../../src/federation/adaptive/select.js';
import { explainSelection, renderExplanation } from '../../../src/federation/adaptive/explain.js';

const domes = [
  { id: 'a', weight: 2, status: 'healthy' as const, enabled: true },
  { id: 'b', weight: 1, status: 'healthy' as const, enabled: true },
  { id: 'c', weight: 1, status: 'unhealthy' as const, enabled: true },
  { id: 'secreto-d', weight: 1, status: 'healthy' as const, enabled: true },
];
const input = { query: 'q', allowedDomeIds: ['local', 'a', 'b', 'c'], domes, guidance: { version: 1, cues: [] }, budget: { maxVaults: 2, maxRemoteCalls: 1 }, flags: { adaptive: true } };

describe('explainSelection', () => {
  it('why/why-not: elegidos, recortados por presupuesto y no sanos', () => {
    const e = explainSelection(selectDestinations(input));
    expect(e.why.map(w => w.id)).toEqual(['local', 'a']);
    expect(e.whyNot.map(w => w.id)).toEqual(['c', 'b']);
    expect(e.whyNot[0].reason).toContain('no elegible');
    expect(e.whyNot[1].reason).toContain('presupuesto');
  });
  it('no nombra destinos denegados, solo el recuento', () => {
    const e = explainSelection(selectDestinations(input));
    expect(e.deniedCount).toBe(1);
    expect(JSON.stringify(e)).not.toContain('secreto-d');
    expect(renderExplanation(e)).not.toContain('secreto-d');
  });
  it('es determinista', () => {
    const r = () => renderExplanation(explainSelection(selectDestinations(input)));
    expect(r()).toBe(r());
  });
  it('explica el fallback y el baseline', () => {
    expect(explainSelection(selectDestinations({ ...input, guidance: 'roto' })).mode).toBe('fallback');
    expect(explainSelection(selectDestinations({ ...input, flags: { adaptive: false } })).mode).toBe('baseline');
  });
});

