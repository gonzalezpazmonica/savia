// P2 bloqueante de Codex (PR #1806): sin domeRegistry, vault_domes devolvía la cúpula sintética sin autorizar.
// Registro ilegible + fichero de usuarios presente = auth configurada pero sin ACL aplicable: debe fallar cerrado.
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

async function callDomes(root: string, registry: string, token?: string) {
  const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
  const client = new Client({ name: 'domes-legacy', version: '1' });
  await client.connect(new StdioClientTransport({
    command: process.execPath,
    args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
    cwd: root, env: { PATH: process.env.PATH || '', ...(token ? { SAVIA_AUTH_TOKEN: token } : {}) },
  }));
  try { return await client.callTool({ name: 'vault_domes', arguments: {} }); } finally { await client.close(); }
}

describe('vault_domes sin registro cargado', () => {
  it('registro corrupto con usuarios configurados: error, no la cúpula sintética', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-legacy-'));
    folders.push(root);
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, '{ no es json');
    const users = new UserStore(path.join(root, 'savia-vaults.users.json'));
    users.createUser('someone');
    users.save();
    const res = await callDomes(root, registry);
    const text = (res.content as { text: string }[])[0].text;
    expect(res.isError).toBe(true);
    expect(text).not.toContain('"confidentiality"');
  }, 20000);

  it('modo legado sin usuarios configurados: conserva la cúpula sintética (uso local)', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-domes-legacy-ok-'));
    folders.push(root);
    const registry = path.join(root, 'domes.json');
    fs.writeFileSync(registry, '{ no es json');
    const res = await callDomes(root, registry);
    const list = JSON.parse((res.content as { text: string }[])[0].text);
    expect(list).toHaveLength(1);
  }, 20000);
});
