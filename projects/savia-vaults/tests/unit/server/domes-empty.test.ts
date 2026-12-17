import { describe, expect, it } from 'vitest';
import { AuthError } from '../../../src/auth/controller.js';
import { emptyDomesError } from '../../../src/server/domes-empty.js';

describe('vault_domes: vaciado tras filtrar nunca es []', () => {
  it('registro sin cúpulas activas: [] legítimo (caso 3)', () => {
    expect(emptyDomesError(0, [])).toBeUndefined();
  });
  it('todas denegadas por ACL: forbidden (caso 14)', () => {
    const e = emptyDomesError(2, [new AuthError('forbidden', 'x'), new AuthError('forbidden', 'y')]);
    expect(e).toBeInstanceOf(AuthError);
    expect((e as AuthError).code).toBe('forbidden');
  });
  it('carrera: la única cúpula desaparece (dome_not_found): error interno, no [] ni forbidden (caso 19)', () => {
    const e = emptyDomesError(1, [new AuthError('dome_not_found', 'z')]);
    expect(e).toBeInstanceOf(Error);
    expect(e).not.toBeInstanceOf(AuthError);
  });
  it('mezcla forbidden + dome_not_found: forbidden', () => {
    const e = emptyDomesError(2, [new AuthError('dome_not_found', 'z'), new AuthError('forbidden', 'y')]);
    expect((e as AuthError).code).toBe('forbidden');
  });
  it('activas sin ninguna denegación registrada: error interno', () => {
    expect(emptyDomesError(1, [])).toBeInstanceOf(Error);
  });
});
