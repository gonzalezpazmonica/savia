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
});
