// L12, revisión r1 P1-1: detector de patrones de esquema con riesgo de ReDoS.
import { describe, it, expect } from 'vitest';
import { unsafePatternReason } from '../../src/schema/pattern-safety.js';
import { unsafePatternReason as fromRegistry } from '../../src/schema/registry.js';

describe('unsafePatternReason', () => {
  it('rechaza cuantificadores sin cota en secuencia sin separador disjunto', () => {
    for (const p of ['^a*a*a*a*a*a*a*a*b$', '^.*.*.*.*.*.*=$', '^\\d+\\d+x$', '^a{2,}a+$',
      '^(?:a+)b+$', '^[a-z]+[0-9a-z]+$', '^[^@]+@?[^@]+$', '^\\w+\\.?\\w+$', '^a+a?a+$',
      '^[^-]+-[a-z]*x*$', '^\\S+\\s\\S+ \\S+$']) {
      expect(unsafePatternReason(p), p).toMatch(/sequence.*ReDoS/);
    }
  });

  it('sigue rechazando el anidamiento', () => {
    for (const p of ['^(a+)+$', '^(a|aa)*$', '^(\\w+\\s?)*$']) expect(unsafePatternReason(p), p).toMatch(/nested/);
  });

  it('acepta separadores literales obligatorios que el átomo previo no admite y cuantificadores con cota', () => {
    for (const p of ['^CRIT-[0-9]{3}$', '^[^@]+@[^@]+$', '^[a-z]+-[0-9]+$', '^\\d+\\.\\d+$', '^[A-Z]+_[a-z]*$',
      '^\\w+@\\w+\\.[a-z]+$', '^x[^/]*/[^/]*$', '^(ab)?c$', '^a{1,5}a{1,5}$', '^[a-c]+d[a-c]+$', '^\\d+\\n\\d+$']) {
      expect(unsafePatternReason(p), p).toBeUndefined();
    }
  });

  // Revisión r2 P1-1: un literal dentro de un grupo opcional, una alternancia o una aserción
  // no separa; los escapes \x.. y \u.... son un solo átomo; {n,m} con m alta repite como sin cota.
  it('rechaza secuencias cuyo separador no es obligatorio o cuya cota es alta (r2 P1-1)', () => {
    const rep = (s: string, n: number) => s.repeat(n);
    for (const p of [
      `^${rep('a*(@)?', 7)}a*b$`,
      `^${rep('a*(?:@)?', 6)}a*b$`,
      `^${rep('a*(@|)', 8)}a*b$`,
      `^${rep('a*(?!@)', 6)}a*b$`,
      `^${rep('a*\\x40?', 4)}a*b$`,
      `^${rep('a*\\u0040?', 4)}a*b$`,
      '^a{0,999}a{0,999}a{0,999}a{0,999}b$',
      '^(a?a)*$',
      '^(a?){25}a{25}$',
      `^${rep('(a|a)', 22)}b$`,
    ]) {
      expect(unsafePatternReason(p), p).toMatch(/ReDoS/);
    }
  });

  it('trata cada rama de la alternancia superior por separado (r2 P2-1)', () => {
    for (const p of ['^a+|b+$', '^[a-z]+$|^[0-9]+$', '^a+|a+$']) expect(unsafePatternReason(p), p).toBeUndefined();
    expect(unsafePatternReason('^a+|a*a*b$')).toMatch(/ReDoS/);
  });

  it('sigue aceptando patrones habituales con grupos y escapes', () => {
    for (const p of ['^-?\\d+(\\.\\d+)?$', '^[a-z]+(_|-)[0-9]+$', '^[a-z]+\\x40[a-z]+$', '^(?:https?://)?[^/]+$',
      '^a*\\x40a*\\x40a*\\x40a*\\x40a*b$', '^a*\\u0040a*\\u0040a*b$', '^[^@]+@+[^@]+$']) {
      expect(unsafePatternReason(p), p).toBeUndefined();
    }
  });

  // Revisión r3 P1-1: sin la bandera `u`, la RegExp trabaja por unidades UTF-16; cualquier
  // unidad sustituta (D800-DFFF), literal o escapada, rechaza el patrón (fail-closed).
  it('rechaza cualquier unidad sustituta, literal o escapada (r3 P1-1)', () => {
    for (const p of ['^[😀]+[😀]+x$', '^(?:😀)+(?:😀)+x$', '^[😀]+[😁]+x$', '^😀$', '^[a😀]$',
      '^\\uD83D+\\uDE00+x$', '^[\\uD800-\\uDBFF]$', '^\\uDE00$', '^\\u{1F600}$']) {
      expect(unsafePatternReason(p), p).toMatch(/surrogate|unsupported/);
    }
  });

  // r4: el solapamiento de clases es exacto (intervalos), no por muestreo, y un rango con
  // extremo escapado se lee como rango. Lo que el analizador no modela con certeza, rechaza.
  it('el solapamiento de clases es exacto, sin muestreo (r4)', () => {
    for (const p of ['^[!-\\]]+A[!-\\]]+Ax$', '^[丁-七]+[^丁七]+$', '^[\\x21-\\x5d]+A+$', '^[\\0-z]+[^\\0z]+$'])
      expect(unsafePatternReason(p), p).toMatch(/sequence.*ReDoS/);
  });

  it('rechaza construcciones que el analizador no modela con certeza (r4)', () => {
    for (const p of ['^\\p{L}+$', '^[\\q]+$', '^\\e$', '^\\xZZ$', '^\\c1$', '^(?i)a$', '^[\\d-z]+$'])
      expect(unsafePatternReason(p), p).toMatch(/unsupported/);
  });

  // r4, hallado por el fuzz: una aserción de longitud variable vuelve a recorrer lo que consume
  // el cuantificador de fuera (O(n³) sin anclar; 5,9 s con 1024 unidades). Solo longitud fija.
  it('rechaza aserciones de longitud variable (r4, fuzz)', () => {
    for (const p of ['(?=a)?-+(?![ab]*?-+\\x40)$', 'a+(?=a*b)', '^a*(?=a*$)', '(?=a{0,999}b)', '(?<!a?)b', '(?=(?:ab)+)'])
      expect(unsafePatternReason(p), p).toMatch(/lookaround/);
    for (const p of ['^(?!-)[a-z]+$', '^\\d+(?=px)', '^(?<=x)a$']) expect(unsafePatternReason(p), p).toBeUndefined();
  });

  it('registry reexporta el mismo detector', () => {
    expect(fromRegistry).toBe(unsafePatternReason);
  });
});
