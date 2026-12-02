// L10 + L12: el patrón de un esquema viene de un YAML de la cúpula (entrada externa).
// Un patrón inválido o peligroso rechaza el esquema (fallo cerrado), no se ignora.
import { describe, it, expect, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { SchemaRegistry } from '../../src/schema/registry.js';

const dirs: string[] = [];
function registryWith(pattern: string): SchemaRegistry {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-schema-pattern-'));
  dirs.push(dir);
  fs.writeFileSync(path.join(dir, 'thing.yaml'), [
    'type: thing',
    'label: Cosa',
    'properties:',
    '  code:',
    '    type: string',
    `    pattern: ${JSON.stringify(pattern)}`,
  ].join('\n'));
  return new SchemaRegistry(dir);
}

afterEach(() => {
  for (const d of dirs.splice(0)) fs.rmSync(d, { recursive: true, force: true });
});

describe('SchemaRegistry: patrones de esquema fail-closed', () => {
  it('patrón inválido: el esquema se rechaza con error explícito y validate no deja pasar nada', () => {
    const r = registryWith('^(abc$');
    expect(r.listTypes()).not.toContain('thing');
    expect(r.loadErrors().some(e => e.includes('thing') && e.includes('code'))).toBe(true);
    const errs = r.validate('thing', { code: 'cualquier cosa' });
    expect(errs.length).toBeGreaterThan(0);
    expect(errs[0].rule).toMatch(/rejected/i);
  });

  it('patrón más largo que el tope: rechazado', () => {
    const r = registryWith('^' + 'a'.repeat(600) + '$');
    expect(r.listTypes()).not.toContain('thing');
    expect(r.validate('thing', { code: 'a' }).length).toBeGreaterThan(0);
  });

  it('cuantificador anidado (ReDoS): rechazado sin colgarse', () => {
    for (const p of ['^(a+)+$', '^(a*)*b$', '^(a|aa)+$', '^(\\w+\\s?)*$']) {
      const r = registryWith(p);
      expect(r.listTypes(), p).not.toContain('thing');
      const t0 = performance.now();
      r.validate('thing', { code: 'a'.repeat(40) + '!' });
      expect(performance.now() - t0, p).toBeLessThan(100);
    }
  });

  it('cuantificadores sin cota en secuencia sobre átomos solapados (ReDoS polinómico): rechazado', () => {
    // Revisión r1 P1-1: medidos 3,9 s con "a"×40+"!" y 11 s con "x"×100+"!" antes del arreglo.
    for (const p of ['^a*a*a*a*a*a*a*a*b$', '^.*.*.*.*.*.*=$', '^\\d+\\d+\\d+\\d+\\d+\\d+x$', '^a+a+$',
      '^(a+)b+$', '^[a-z]+[0-9a-z]+$', '^[^@]+@?[^@]+$', '^\\w+\\.?\\w+$', '^[^-]+-[a-z]*x*$']) {
      const r = registryWith(p);
      expect(r.listTypes(), p).not.toContain('thing');
      expect(r.loadErrors().some(e => e.includes('thing') && /ReDoS/.test(e)), p).toBe(true);
      const t0 = performance.now();
      r.validate('thing', { code: 'a'.repeat(60) + '!' });
      expect(performance.now() - t0, p).toBeLessThan(100);
    }
  });

  it('cuantificador largo y grupo repetible u opcional en secuencia: rechazados (r1c2 P1-1, P1-2)', () => {
    // Medidos aceptados extremo a extremo antes del arreglo: de 1,5 s a 4,8 s por validate.
    const z = '0'.repeat(31);
    for (const [p, v] of [
      [`^${`a{${z},}`.repeat(7)}b$`, 'a'.repeat(40) + '!'],
      [`^${`a{0,${z}999}`.repeat(4)}b$`, 'a'.repeat(150) + '!'],
      ['^' + '(?:ab)+'.repeat(6) + 'x$', 'ab'.repeat(60) + '!'],
      ['^' + '(?:ab)?'.repeat(24) + 'x$', 'ab'.repeat(12) + '!'],
    ] as const) {
      const r = registryWith(p);
      expect(r.listTypes(), p).not.toContain('thing');
      expect(r.loadErrors().some(e => e.includes('thing') && /ReDoS|unsupported/.test(e)), p).toBe(true);
      const t0 = performance.now();
      r.validate('thing', { code: v });
      expect(performance.now() - t0, p).toBeLessThan(100);
    }
  });

  it('grupo con alternancia u opcional que deja abierto un átomo sin cota: rechazado (r1c3 P1-1)', () => {
    // Medidos aceptados extremo a extremo antes del arreglo: 8,8 s ("ab"×256) y 24,2 s ("ab"×512).
    for (const p of ['(?:a[ab]*a|c)b+(?:a[ab]*a|c)b(?:a[ab]*a|c)x$', '(?:a[ab]*a)?b+(?:a[ab]*a)?x$']) {
      const r = registryWith(p);
      expect(r.listTypes(), p).not.toContain('thing');
      expect(r.loadErrors().some(e => e.includes('thing') && /ReDoS/.test(e)), p).toBe(true);
      const t0 = performance.now();
      r.validate('thing', { code: 'ab'.repeat(512) });
      expect(performance.now() - t0, p).toBeLessThan(100);
    }
  });

  it('grupo con alternancia u opcional con cotas solapadas en tirada: rechazado (r2 P1-1)', () => {
    // Medido aceptado extremo a extremo antes del arreglo: 8,9 s con "a"×128+"!" (×6, 110 caracteres).
    for (const p of ['(?:a[ab]{0,15}a|c)'.repeat(6) + 'x$', '(?:a[ab]{0,15}a[ab]{0,15}a|c)'.repeat(3) + 'x$',
      '(?:a[ab]{0,15}a)?'.repeat(6) + 'x$']) {
      const r = registryWith(p);
      expect(r.listTypes(), p).not.toContain('thing');
      expect(r.loadErrors().some(e => e.includes('thing') && /ReDoS/.test(e)), p).toBe(true);
      const t0 = performance.now();
      r.validate('thing', { code: 'a'.repeat(128) + '!' });
      expect(performance.now() - t0, p).toBeLessThan(100);
    }
  });

  it('cuantificadores sin cota separados por un literal que el átomo previo no admite: aceptados', () => {
    for (const [p, ok] of [
      ['^[^@]+@[^@]+$', 'a@b'], ['^[a-z]+-[0-9]+$', 'ab-12'], ['^\\d+\\.\\d+$', '3.14'],
      ['^[A-Z]+_[a-z]*$', 'AB_c'], ['^\\w+@\\w+\\.[a-z]+$', 'a@b.test'], ['^x[^/]*/[^/]*$', 'xa/b'],
    ] as const) {
      const r = registryWith(p);
      expect(r.listTypes(), p).toContain('thing');
      expect(r.validate('thing', { code: ok }), p).toEqual([]);
    }
  });

  it('valor más largo que el tope: error, sin evaluar el patrón', () => {
    const r = registryWith('^[a-z]+$');
    expect(r.listTypes()).toContain('thing');
    expect(r.validate('thing', { code: 'a'.repeat(5000) }).length).toBeGreaterThan(0);
  });

  it('patrones legítimos siguen funcionando', () => {
    const r = registryWith('^CRIT-[0-9]{3}$');
    expect(r.validate('thing', { code: 'CRIT-001' })).toEqual([]);
    expect(r.validate('thing', { code: 'CRIT-1' }).length).toBe(1);
    const p = registryWith('^(ab)?c$');
    expect(p.validate('thing', { code: 'abc' })).toEqual([]);
    expect(registryWith('^[^@]+@[^@]+$').validate('thing', { code: 'a@b' })).toEqual([]);
  });
});
