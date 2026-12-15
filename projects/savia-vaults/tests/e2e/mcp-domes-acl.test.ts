// P2 de la auditoría de Codex: vault_domes enumeraba todas las cúpulas activas sin autorizar.
import { afterEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { UserStore } from '../../src/auth/store.js';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';

const folders: string[] = [];
afterEach(() => { for (const folder of folders.splice(0)) fs.rmSync(folder, { recursive: true, force: true }); });

describe('vault_domes solo lista las cúpulas que el llamante puede leer', () => {
  it('un lector de B no ve A en el inventario; B conserva el formato', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-acl-'));
    folders.push(root);
    const domes: Record<string, unknown> = {};
    for (const name of ['a', 'b']) {
      fs.mkdirSync(path.join(root, name));
      domes[name] = { name, path: path.join(root, name), description: `desc-${name}`, confidentiality: 'N2' };
    }
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'b', domes }));
    const users = new UserStore(path.join(root, 'savia-vaults.users.json'));
    const token = users.createUser('reader-b');
    users.setPermission('reader-b', 'b', 'reader');
    users.save();
    const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
    const client = new Client({ name: 'domes-acl', version: '1' });
    await client.connect(new StdioClientTransport({
      command: process.execPath,
      args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
      cwd: root, env: { PATH: process.env.PATH || '', SAVIA_AUTH_TOKEN: token },
    }));
    try {
      const res = await client.callTool({ name: 'vault_domes', arguments: {} });
      const list = JSON.parse((res.content as { text: string }[])[0].text);
      expect(list.map((d: { name: string }) => d.name)).toEqual(['b']);
      expect(list[0]).toEqual({ name: 'b', path: '', description: 'desc-b', confidentiality: 'N2', noteCount: 0 });
    } finally {
      await client.close();
    }
  }, 20000);

  it('token inválido o ausente: error unauthorized, no un inventario vacío', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-unauth-'));
    folders.push(root);
    fs.mkdirSync(path.join(root, 'b'));
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'b', domes: { b: { name: 'b', path: path.join(root, 'b'), description: 'd', confidentiality: 'N2' } } }));
    const users = new UserStore(path.join(root, 'savia-vaults.users.json'));
    users.setPermission(users.createUser('reader-b') && 'reader-b', 'b', 'reader');
    users.save();
    const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
    for (const env of [{ SAVIA_AUTH_TOKEN: 'token-invalido' }, {}]) {
      const client = new Client({ name: 'domes-unauth', version: '1' });
      await client.connect(new StdioClientTransport({
        command: process.execPath,
        args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
        cwd: root, env: { PATH: process.env.PATH || '', ...env },
      }));
      try {
        const res = await client.callTool({ name: 'vault_domes', arguments: {} });
        expect(res.isError).toBe(true);
        expect((res.content as { text: string }[])[0].text).toMatch(/unauthorized|token|auth/i);
      } finally {
        await client.close();
      }
    }
  }, 30000);

  it('cuota 1 con N1 primero y N2 después: la solicitud se cobra igualmente (P2 de Codex sobre #1806)', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-quota-n1-'));
    folders.push(root);
    const domes: Record<string, unknown> = {};
    for (const [name, conf] of [['a', 'N1'], ['b', 'N2']]) {
      fs.mkdirSync(path.join(root, name));
      domes[name] = { name, path: path.join(root, name), description: `desc-${name}`, confidentiality: conf };
    }
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'b', domes }));
    const users = new UserStore(path.join(root, 'savia-vaults.users.json'));
    const token = users.createUser('reader-b');
    users.setPermission('reader-b', 'b', 'reader');
    users.save();
    const win = (ms: number) => ({ window: Math.floor(Date.now() / ms), count: 0 });
    fs.writeFileSync(path.join(root, 'savia-vaults.quotas.json'), JSON.stringify({ version: 1, users: { 'reader-b': {
      config: { requestsPerMinute: 1, requestsPerHour: 1000, requestsPerDay: 5000 },
      counters: { minute: win(60000), hour: win(3600000), day: win(86400000) },
    } } }));
    const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
    const client = new Client({ name: 'domes-quota-n1', version: '1' });
    await client.connect(new StdioClientTransport({
      command: process.execPath,
      args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
      cwd: root, env: { PATH: process.env.PATH || '', SAVIA_AUTH_TOKEN: token },
    }));
    try {
      const first = await client.callTool({ name: 'vault_domes', arguments: {} });
      const list = JSON.parse((first.content as { text: string }[])[0].text);
      expect(list.map((d: { name: string }) => d.name)).toEqual(['a', 'b']);
      const second = await client.callTool({ name: 'vault_domes', arguments: {} });
      expect(second.isError).toBe(true);
      expect((second.content as { text: string }[])[0].text).toMatch(/quota/i);
    } finally {
      await client.close();
    }
  }, 20000);

  it('cuota 1 y dos cúpulas legibles: una sola solicitud cobrada, inventario completo; la siguiente informa la cuota', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-quota-'));
    folders.push(root);
    const domes: Record<string, unknown> = {};
    for (const name of ['a', 'b']) {
      fs.mkdirSync(path.join(root, name));
      domes[name] = { name, path: path.join(root, name), description: `desc-${name}`, confidentiality: 'N2' };
    }
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'b', domes }));
    const users = new UserStore(path.join(root, 'savia-vaults.users.json'));
    const token = users.createUser('reader-ab');
    users.setPermission('reader-ab', 'a', 'reader');
    users.setPermission('reader-ab', 'b', 'reader');
    users.save();
    const win = (ms: number) => ({ window: Math.floor(Date.now() / ms), count: 0 });
    fs.writeFileSync(path.join(root, 'savia-vaults.quotas.json'), JSON.stringify({ version: 1, users: { 'reader-ab': {
      config: { requestsPerMinute: 1, requestsPerHour: 1000, requestsPerDay: 5000 },
      counters: { minute: win(60000), hour: win(3600000), day: win(86400000) },
    } } }));
    const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
    const client = new Client({ name: 'domes-quota', version: '1' });
    await client.connect(new StdioClientTransport({
      command: process.execPath,
      args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
      cwd: root, env: { PATH: process.env.PATH || '', SAVIA_AUTH_TOKEN: token },
    }));
    try {
      const first = await client.callTool({ name: 'vault_domes', arguments: {} });
      const list = JSON.parse((first.content as { text: string }[])[0].text);
      expect(list.map((d: { name: string }) => d.name)).toEqual(['a', 'b']);
      const second = await client.callTool({ name: 'vault_domes', arguments: {} });
      expect(second.isError).toBe(true);
      expect((second.content as { text: string }[])[0].text).toMatch(/quota/i);
    } finally {
      await client.close();
    }
  }, 20000);
});
