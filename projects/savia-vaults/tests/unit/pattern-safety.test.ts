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

  it('registry reexporta el mismo detector', () => {
    expect(fromRegistry).toBe(unsafePatternReason);
  });
});
