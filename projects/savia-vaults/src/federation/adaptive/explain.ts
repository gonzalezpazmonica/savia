// SE-395 AC16 — explain determinista «why this / why not» sobre un SelectionResult.
// Función pura: misma entrada, mismo texto. Solo nombra destinos autorizados; los denegados por policy
// aparecen como recuento (nunca por id), igual que en `SelectionResult.skipped`.
import type { SelectionResult } from './select.js';

export interface Explanation {
  mode: SelectionResult['mode'];
  termination: SelectionResult['termination'];
  why: Array<{ id: string; reason: string }>;
  whyNot: Array<{ id: string; reason: string }>;
  deniedCount: number;
}

const WHY_NOT: Record<string, string> = {
  UNHEALTHY: 'destino no elegible: deshabilitado o con estado distinto de healthy/degraded',
  BUDGET: 'recortado por el presupuesto (maxVaults/maxRemoteCalls)',
};

export function explainSelection(r: SelectionResult): Explanation {
  const why = r.selected.map(id => {
    if (id === 'local') return { id, reason: r.mode === 'adaptive' ? 'local autorizado: va primero' : `local autorizado (${r.mode})` };
    const s = r.scores[id];
    return { id, reason: r.mode === 'adaptive' && s !== undefined ? `elegido por score ${s}` : `elegido por peso configurado (${r.mode})` };
  });
  const whyNot = r.skipped.map(s => ({ id: s.id, reason: WHY_NOT[s.reason] ?? s.reason }));
  return { mode: r.mode, termination: r.termination, why, whyNot, deniedCount: r.deniedCount };
}

export function renderExplanation(e: Explanation): string {
  const lines = [`modo: ${e.mode}`, `terminación: ${e.termination ?? 'ninguna'}`];
  for (const w of e.why) lines.push(`+ ${w.id}: ${w.reason}`);
  for (const w of e.whyNot) lines.push(`- ${w.id}: ${w.reason}`);
  if (e.deniedCount > 0) lines.push(`- ${e.deniedCount} destino(s) denegado(s) por policy (no se nombran)`);
  return lines.join('\n');
}
