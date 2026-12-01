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

  // Revisión r1 (cadena 2) P1-1: un `{…}` de más de 32 caracteres se leía como literales y su
  // `{` hacía de separador. Medidos aceptados: 4826 ms y 2003 ms. Todo `{` seguido de un
  // dígito que no sea un cuantificador válido rechaza; las cotas enormes también.
  it('lee cuantificadores largos y rechaza `{dígito` que no sea cuantificador (r1c2 P1-1)', () => {
    const z = '0'.repeat(31);
    for (const p of [`^${`a{${z},}`.repeat(7)}b$`, `^${`a{0,${z}999}`.repeat(4)}b$`])
      expect(unsafePatternReason(p), p).toMatch(/ReDoS/);
    for (const p of ['^a{1x}$', '^a{1,2x$', `^a{${'9'.repeat(12)},}a+$`, `^a{${'9'.repeat(12)}}$`])
      expect(unsafePatternReason(p), p).toMatch(/unsupported/);
    for (const p of ['^a{,5}$', '^\\{x\\}$', `^a{${z}2}$`]) expect(unsafePatternReason(p), p).toBeUndefined();
  });

  // r1c2 P1-2: un grupo fijo repetible quedaba abierto solo con su último carácter, pero su
  // siguiente iteración empieza por el primero: `(?:ab)+(?:ab)+` es `a*a*` con átomo de dos
  // unidades. Medidos aceptados: 1520 ms (×6, 121 unidades), más de 90 s (×8). Lo mismo con un
  // grupo opcional (hallado en esta ronda): `(?:ab)?` ×30 tardaba 78 s con 31 unidades.
  it('un grupo repetible u opcional queda abierto con todo lo que puede consumir (r1c2 P1-2)', () => {
    for (const p of ['^' + '(?:ab)+'.repeat(6) + 'x$', '^' + '(?:ab)+'.repeat(8) + 'x$',
      '(?:ab)+(?:ab)+(?:ab)+x$', '^' + '(?:ab)*'.repeat(6) + 'x$', '^' + '(?:a\\d)+'.repeat(6) + 'x$',
      '^(?:ab)+a+x$', '^' + '(?:ab)?'.repeat(30) + 'x$', '^' + '(?:ab){0,1}'.repeat(20) + 'x$',
      '^' + '(?:ab+)?'.repeat(6) + 'x$', '^' + '(?:ab|)'.repeat(20) + 'x$',
      // `[^/]+` absorbe lo obligatorio de `(?:a/?)` (la `a`): saltar o tomar el grupo convergen.
      '^(?:a/?)?[^/]+$'])
      expect(unsafePatternReason(p), p).toMatch(/ReDoS/);
    for (const p of ['^(?:ab)+c$', '^(?:ab)?c(?:ab)?$', '^(?:https?://)?[^/]+$', '^-?\\d+(\\.\\d+)?$'])
      expect(unsafePatternReason(p), p).toBeUndefined();
  });

  // r1c3 P1-1: un grupo con alternancia u opcional quedaba abierto solo con su lastSet y perdía
  // lo que su recorrido interno dejaba abierto (`[ab]*` antes de una `a` que admite). Medido
  // aceptado: 27,7 s con "ab"×512 (O(n⁴)). El mismo contenido en secuencia plana ya se rechazaba.
  it('un grupo con alternancia u opcional queda abierto con lo que su interior deja abierto (r1c3 P1-1)', () => {
    for (const p of ['(?:a[ab]*a|c)b+(?:a[ab]*a|c)b(?:a[ab]*a|c)x$', '(?:a[ab]*a)?b+(?:a[ab]*a)?x$',
      '(?:a[ab]*a|c)b+(?:a[ab]*a|c)$'])
      expect(unsafePatternReason(p), p).toMatch(/ReDoS/);
    for (const p of ['^(?:a[ab]*c|d)b+$', '^(?:https?://)?[^/]+$', '^-?\\d+(\\.\\d+)?$', '^[a-z]+(_|-)[0-9]+$'])
      expect(unsafePatternReason(p), p).toBeUndefined();
  });

  // r2 (cadena r1c3) P1-1: al salir de un grupo con alternancia u opcional se conservaba lo que
  // su interior deja abierto, pero no su presupuesto de combinaciones (rw): una rama
  // `a[ab]{0,15}a` deja abierto `[ab]` con 16 longitudes y el grupo salía con peso 2.
  // Medidos aceptados: 9,2 s (×6, "a"×128+"!") y 7,7 s (×3 con dos cotas, "a"×128+"!").
  it('un grupo con alternancia u opcional sale con el presupuesto de lo que deja abierto (r2 P1-1)', () => {
    for (const p of ['(?:a[ab]{0,15}a|c)'.repeat(6) + 'x$', '(?:a[ab]{0,15}a[ab]{0,15}a|c)'.repeat(3) + 'x$',
      '(?:a[ab]{0,15}a)?'.repeat(6) + 'x$'])
      expect(unsafePatternReason(p), p).toMatch(/sequence.*ReDoS/);
    for (const p of ['^(?:a[ab]{0,15}c|d)(?:e|f)x$', '^(?:[a-z]{1,10}-|x)[0-9]{1,5}$', '^[a-z]{2,8}(?:-[a-z]{2,8})?$'])
      expect(unsafePatternReason(p), p).toBeUndefined();
  });

  it('registry reexporta el mismo detector', () => {
    expect(fromRegistry).toBe(unsafePatternReason);
  });
});
