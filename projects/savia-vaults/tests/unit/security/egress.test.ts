// SE-436 §5: política de salida a la nube del servidor (unidad). El e2e está en tests/e2e/mcp-cloud-egress.test.ts.
import { describe, expect, it } from 'vitest';
import { cloudBlocked, cloudEgressDenial, isLocalClient } from '../../../src/security/egress.js';

describe('SE-436 §5 egress', () => {
  it('solo «local» exacto es cliente local; ausente o cualquier otro valor es nube', () => {
    expect(isLocalClient({ SAVIA_VAULTS_CLIENT: 'local' })).toBe(true);
    for (const v of [undefined, '', 'cloud', 'Local', ' local', 'local ', 'LOCAL', '1']) {
      expect(isLocalClient(v === undefined ? {} : { SAVIA_VAULTS_CLIENT: v })).toBe(false);
    }
  });

  it('N3, N4 y N4b no salen; N1 y N2 sí', () => {
    for (const l of ['N3', 'N4', 'N4B', 'n4b', ' N3 ']) expect(cloudBlocked(l)).toBe(true);
    for (const l of ['N1', 'N2', undefined]) expect(cloudBlocked(l)).toBe(false);
  });

  it('deniega la lectura N3+ con nube, la deja con modelo local y no toca el estado del índice', () => {
    expect(cloudEgressDenial('conf', 'N3', 'vault_read', {})).toContain('LEVEL_NOT_ALLOWED');
    expect(cloudEgressDenial('conf', 'N4B', 'vault_files', { SAVIA_VAULTS_CLIENT: 'cloud' })).toContain('LEVEL_NOT_ALLOWED');
    expect(cloudEgressDenial('conf', 'N3', 'vault_read', { SAVIA_VAULTS_CLIENT: 'local' })).toBeUndefined();
    expect(cloudEgressDenial('docs', 'N2', 'vault_read', {})).toBeUndefined();
    expect(cloudEgressDenial('conf', 'N3', 'vault_rag_status', {})).toBeUndefined();
    expect(cloudEgressDenial('conf', 'N3', undefined, {})).toContain('LEVEL_NOT_ALLOWED');
  });
});
