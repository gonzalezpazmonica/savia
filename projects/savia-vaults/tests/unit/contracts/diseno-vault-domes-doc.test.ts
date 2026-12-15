import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const doc = readFileSync(resolve(__dirname, '../../../docs/diseno-vault-domes-acl-cuota.md'), 'utf8');
const rows = doc.split('\n').filter((l) => /^\| \d+ \|/.test(l));
const row = (n: number) => rows.find((l) => l.startsWith(`| ${n} |`)) ?? '';

describe('diseno-vault-domes-acl-cuota: coherencia con el codigo y los HOLD', () => {
  it('caso 5 no filtra en silencio un unauthorized (HOLD 64)', () => {
    expect(row(5)).toContain('`unauthorized`');
    expect(row(5)).not.toMatch(/Solo las N1/);
  });

  it('no declara una lista de casos rojos sin medirla', () => {
    expect(doc).not.toMatch(/deben fallar hoy/);
  });

  it('caso 30 se acota a excepciones en tiempo de ejecucion y el fichero de cuotas corrupto es un caso propio fail-closed', () => {
    expect(row(30)).toMatch(/tiempo de ejecuci/);
    expect(doc).toMatch(/\|\s*\d+\s*\|[^\n]*fichero de cuotas corrupto[^\n]*(error interno|fail-closed)/i);
  });

  it('caso 1 matiza la salida a nube de N3+', () => {
    expect(row(1)).toMatch(/N3\+/);
  });

  it('cubre registro ausente y registro en error', () => {
    expect(doc).toMatch(/\|[^\n]*Sin registro de c[uú]pulas[^\n]*\|/);
    expect(doc).toMatch(/\|[^\n]*Registro en estado de error[^\n]*\|/);
  });

  it('precedencia unauthorized antes que forbidden y unauthorized solo si alguna cupula exige identidad', () => {
    expect(doc).toMatch(/`unauthorized` antes que `forbidden`/);
    expect(doc).toMatch(/solo cuenta si alguna c[uú]pula exige identidad/);
  });

  it('no incluye identificadores de ejecucion privados', () => {
    expect(doc).not.toMatch(/fusion\d+/i);
  });
});
