// SE-395 AC15: receipt de shadow al store de evidencia (rastro de auditoría).
import { describe, it, expect } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { runShadow } from '../../../src/federation/adaptive/shadow.js';
import { FederationAuditLogger } from '../../../src/federation/audit-logger.js';

const domes = [
  { id: 'a', weight: 2, status: 'healthy' as const, enabled: true },
  { id: 'b', weight: 1, status: 'healthy' as const, enabled: true },
  { id: 'c', weight: 1, status: 'unhealthy' as const, enabled: true },
  { id: 'secreto-d', weight: 1, status: 'healthy' as const, enabled: true },
];
const input = { query: 'q', allowedDomeIds: ['local', 'a', 'b', 'c'], domes, guidance: { version: 1, cues: [] }, budget: { maxVaults: 2, maxRemoteCalls: 1 }, flags: { adaptive: true } };

describe('receipt al store de evidencia', () => {
  it('runShadow escribe el receipt en el rastro de auditoría sin la consulta', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'se395-ev-'));
    const store = new FederationAuditLogger(dir);
    const { receipt } = await runShadow({ selection: { ...input, query: 'consulta secreta-xyz' }, baseline: async () => ({ results: [], sources: [] }) as never, store });
    const line = fs.readFileSync(path.join(dir, fs.readdirSync(dir)[0]), 'utf-8').trim();
    const entry = JSON.parse(line);
    expect(entry.event).toBe('adaptive_receipt');
    expect(entry.receipt.queryId).toBe(receipt.queryId);
    expect(line).not.toContain('secreta-xyz');
    fs.rmSync(dir, { recursive: true, force: true });
  });

  it('si el store falla, runShadow devuelve igualmente la respuesta baseline (el rastro no tumba la búsqueda)', async () => {
    const store = { logReceipt() { throw new Error('ENOSPC'); } };
    const response = { results: [], sources: [] } as never;
    const out = await runShadow({ selection: input, baseline: async () => response, store });
    expect(out.response).toBe(response);
    expect(out.receipt.queryId).toBeTruthy();
  });
});
