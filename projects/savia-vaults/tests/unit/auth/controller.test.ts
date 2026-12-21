// P2 de la revisión de Codex (#1806): vault_domes llamaba a authorize por cúpula y cada llamada
// permitida consumía cuota; con cuota 1 y dos cúpulas legibles la segunda fallaba y se ocultaba como ACL.
import { describe, it, expect, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { UserStore } from '../../../src/auth/store.js';
import { AccessController, AuthError } from '../../../src/auth/controller.js';
import { UserQuotaStore } from '../../../src/auth/quota-store.js';
import { DomeRegistry } from '../../../src/registry/domes.js';

const dirs: string[] = [];
afterEach(() => { for (const d of dirs.splice(0)) fs.rmSync(d, { recursive: true, force: true }); });

function setup() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-nocharge-'));
  dirs.push(dir);
  const f = path.join(dir, 'domes.json');
  const domes: Record<string, unknown> = {};
  for (const n of ['A', 'B']) {
    fs.mkdirSync(path.join(dir, n));
    domes[n] = { name: n, path: path.join(dir, n), description: '', confidentiality: 'N2' };
  }
  fs.writeFileSync(f, JSON.stringify({ version: 1, defaultDome: 'A', domes }));
  const reg = new DomeRegistry(f);
  reg.load();
  const users = new UserStore(path.join(dir, 'users.json'));
  const token = users.createUser('eva');
  users.setPermission('eva', 'A', 'reader');
  users.setPermission('eva', 'B', 'reader');
  users.save();
  const quota = new UserQuotaStore(path.join(dir, 'quotas.json'));
  quota.setConfig('eva', { requestsPerMinute: 1, requestsPerHour: 1000, requestsPerDay: 5000 });
  return { ac: new AccessController(users, reg, undefined, quota), token };
}

describe('authorize con charge:false', () => {
  it('comprobar la ACL de varias cúpulas no consume cuota; luego una sola solicitud cobrada pasa y la siguiente no', async () => {
    const { ac, token } = setup();
    await ac.authorize({ authToken: token, dome: 'A', action: 'read', charge: false });
    await ac.authorize({ authToken: token, dome: 'B', action: 'read', charge: false });
    await expect(ac.authorize({ authToken: token, dome: 'A', action: 'read' })).resolves.toMatchObject({ username: 'eva' });
    await expect(ac.authorize({ authToken: token, dome: 'B', action: 'read' })).rejects.toThrow(AuthError);
  });

  it('charge:false sigue aplicando la ACL', async () => {
    const { ac } = setup();
    await expect(ac.authorize({ authToken: 'nope', dome: 'A', action: 'read', charge: false })).rejects.toThrow(AuthError);
  });
});
