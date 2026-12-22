// E2E tests: SaviaVaults MCP server protocol compliance
// Copyright (c) 2026 Savia. MIT License.

import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';
import { pathToFileURL } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { MCPVaultServer } from '../../src/server/mcp.js';
import type { VaultConfig } from '../../src/types.js';

describe('SaviaVaults E2E — MCP Protocol', () => {
  let config: VaultConfig;
  let vaultPath: string;

  beforeEach(async () => {
    vaultPath = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-vault-e2e-'));
    config = {
      name: 'e2e-vault',
      path: vaultPath,
      allowedExtensions: [],
      deniedPaths: [],
      maxDepth: 10,
      maxFileSize: 1024 * 1024,
    };

    // Pre-populate with test notes
    fs.mkdirSync(path.join(vaultPath, 'docs'), { recursive: true });
    fs.writeFileSync(path.join(vaultPath, 'README.md'), [
      '---',
      'title: Vault Overview',
      'tags: [overview, getting-started]',
      '---',
      '',
      '# SaviaVaults',
      'A context dome server for AI agents.',
    ].join('\n'));

    fs.writeFileSync(path.join(vaultPath, 'docs', 'api.md'), [
      '---',
      'title: API Reference',
      'tags: [api, reference, technical]',
      '---',
      '',
      '# API Reference',
      'MCP tools: vault_read, vault_write, vault_search, vault_list.',
    ].join('\n'));

    fs.writeFileSync(path.join(vaultPath, 'INDEX.md'), '# e2e-vault\n\n');
    fs.writeFileSync(path.join(vaultPath, 'MAP.md'), '# e2e-vault — Routing Map\n\n');
    fs.mkdirSync(path.join(vaultPath, '.git'), { recursive: true });
  });

  afterEach(() => {
    if (fs.existsSync(vaultPath)) {
      fs.rmSync(vaultPath, { recursive: true, force: true });
    }
  });

  it('server can be constructed without error', () => {
    const server = new MCPVaultServer(config);
    expect(server).toBeDefined();
  });

  async function withClient<T>(fn: (c: Client) => Promise<T>): Promise<T> {
    const registry = path.join(vaultPath, '..', `${path.basename(vaultPath)}-domes.json`);
    fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'e2e-vault', domes: {
      'e2e-vault': { name: 'e2e-vault', path: vaultPath, description: '', confidentiality: 'N2' },
    } }));
    const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
    const client = new Client({ name: 'server-e2e', version: '1' });
    await client.connect(new StdioClientTransport({
      command: process.execPath,
      args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
      cwd: vaultPath, env: { PATH: process.env.PATH || '' },
    }));
    try { return await fn(client); } finally { await client.close(); fs.rmSync(registry, { force: true }); }
  }
  const body = (r: any) => (r.content as { text: string }[])[0].text;

  it('vault_read via MCP returns the seeded notes', async () => {
    await withClient(async (c) => {
      const api = await c.callTool({ name: 'vault_read', arguments: { vault: 'e2e-vault', path: 'docs/api.md' } });
      expect(api.isError).not.toBe(true);
      expect(body(api)).toContain('MCP tools: vault_read');
      const readme = await c.callTool({ name: 'vault_read', arguments: { vault: 'e2e-vault', path: 'README.md' } });
      expect(readme.isError).not.toBe(true);
      expect(body(readme)).toContain('A context dome server for AI agents.');
      const missing = await c.callTool({ name: 'vault_read', arguments: { vault: 'e2e-vault', path: 'nope.md' } });
      expect(missing.isError).toBe(true);
    });
  }, 30000);

  it('vault_list via MCP lists the seeded layout', async () => {
    await withClient(async (c) => {
      const res = await c.callTool({ name: 'vault_list', arguments: { vault: 'e2e-vault' } });
      expect(res.isError).not.toBe(true);
      const out = body(res);
      expect(out).toContain('README.md');
      expect(out).toContain('docs');
    });
  }, 30000);

  it('security blocks traversal attacks', async () => {
    const { VaultSecurity: VS } = await import('../../src/security/index.js');
    const security = new VS(config);

    expect(() => security.contain('../../../etc/passwd')).toThrow();
    expect(() => security.contain('.git/config')).toThrow();
  });
});
