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
    expect(doc).not.toMatch(/HOLD\s*\d+/i);
    expect(doc).not.toMatch(/HOLD\s+(6[0-9])\b/);
    expect(doc).toMatch(/HOLD-A/);
    expect(doc).toMatch(/HOLD-B/);
    expect(doc).toMatch(/HOLD-C/);
  });

  it('caso 33 sigue SE-480 R1: ultimo registro valido mas aviso de estado saneado, sin excepcion', () => {
    expect(row(33)).toMatch(/[uú]ltimo registro v[aá]lido/);
    expect(row(33)).toMatch(/publicRegistryState/);
    expect(row(33)).not.toMatch(/\| Error;/);
  });

  it('caso 32 cobra 1 solo con autenticacion activa; si no, como el caso 1', () => {
    expect(row(32)).toMatch(/1 si hay autenticaci[oó]n activa/);
    expect(row(32)).toMatch(/como el caso 1/);
  });

  it('la lista de cambios de comportamiento incluye los casos 32 y 33', () => {
    const line = doc.split('\n').find((l) => l.startsWith('Decisiones que este documento fija')) ?? '';
    expect(line).toMatch(/caso 32/);
    expect(line).toMatch(/caso 33/);
  });
});
