// SE-436 §5 (D30-4) y P4 del análisis de Vaults (2026-11-28): N3 y N4 nunca salen por MCP a un cliente de nube.
// El servidor no sabe quién lo llama: salvo `SAVIA_VAULTS_CLIENT=local` (modelo local declarado), el cliente es de
// nube (falla cerrado). Prueba de regresión: una búsqueda que devolvía un fragmento N3 deja de devolverlo.
import { afterEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';

const folders: string[] = [];
afterEach(() => { for (const f of folders.splice(0)) fs.rmSync(f, { recursive: true, force: true }); });

const SENTINEL = 'centinela-confidencial-n3';
const long = (s: string) => `${s}. `.repeat(12);
const text = (r: any) => JSON.stringify(r.content ?? r);

async function start(client?: string) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-mcp-egress-'));
  folders.push(root);
  const content: Record<string, [string, string]> = {
    docs: ['N2', `# Pública\n\n${long('el plan de despliegue de la cúpula pública')}`],
    conf: ['N3', `# Confidencial\n\n${long(`el plan de despliegue ${SENTINEL}`)}`],
  };
  const domes: Record<string, unknown> = {};
  for (const [name, [level, body]] of Object.entries(content)) {
    const folder = path.join(root, name);
    fs.mkdirSync(folder, { recursive: true });
    fs.writeFileSync(path.join(folder, 'nota.md'), body);
    domes[name] = { name, path: folder, description: '', confidentiality: level, rag: { enabled: true } };
  }
  const registry = path.join(root, 'domes.json');
  fs.writeFileSync(registry, JSON.stringify({ version: 1, defaultDome: 'docs', domes }));
  const env: Record<string, string> = {
    PATH: process.env.PATH || '', SAVIA_RAG_HOME: path.join(root, 'rag-home'), SAVIA_RAG_TEST_PROVIDER: 'hash',
  };
  if (client !== undefined) env.SAVIA_VAULTS_CLIENT = client;
  const loader = pathToFileURL(path.resolve('node_modules/tsx/dist/loader.mjs')).href;
  const c = new Client({ name: 'egress-e2e', version: '1' });
  await c.connect(new StdioClientTransport({
    command: process.execPath,
    args: ['--import', loader, path.resolve('src/cli/index.ts'), 'serve', '--transport', 'mcp', '--domes', registry],
    cwd: root, env,
  }));
  for (const dome of ['docs', 'conf']) {
    const sync = await c.callTool({ name: 'vault_rag_sync', arguments: { dome } });
    expect(sync.isError, text(sync)).not.toBe(true);
  }
  return c;
}

const QUERY = { queries: ['plan de despliegue'], mode: 'bm25' };

describe('SE-436 §5: N3+ no sale por MCP a un cliente de nube', () => {
  it('sin declarar cliente (nube): vault_rag "*" excluye la N3 y ninguna lectura la devuelve', async () => {
    const c = await start();
    try {
      const all = await c.callTool({ name: 'vault_rag', arguments: { ...QUERY, domes: '*' } });
      expect(all.isError).not.toBe(true);
      expect(text(all)).toContain('cúpula pública');
      expect(text(all)).not.toContain(SENTINEL);
      const byDefault = await c.callTool({ name: 'vault_rag', arguments: QUERY });
      expect(text(byDefault)).not.toContain(SENTINEL);

      const named = await c.callTool({ name: 'vault_rag', arguments: { ...QUERY, domes: ['conf'] } });
      expect(text(named)).not.toContain(SENTINEL);
      expect(text(named)).toContain('denied');

      for (const [name, args] of [
        ['vault_read', { vault: 'conf', path: 'nota.md' }],
        ['vault_search', { vault: 'conf', query: 'despliegue' }],
        ['vault_list', { vault: 'conf' }],
        ['vault_stats', { vault: 'conf' }],
        ['vault_tags', { vault: 'conf' }],
        ['vault_log', { vault: 'conf' }],
        ['vault_diff', { vault: 'conf' }],
        ['vault_wikilink_health', { vault: 'conf' }],
      ] as const) {
        const r = await c.callTool({ name, arguments: args });
        expect(r.isError, `${name}: ${text(r)}`).toBe(true);
        expect(text(r)).not.toContain(SENTINEL);
        expect(text(r)).toContain('LEVEL_NOT_ALLOWED');
      }

      // La N2 se sigue leyendo igual que antes.
      const pub = await c.callTool({ name: 'vault_read', arguments: { vault: 'docs', path: 'nota.md' } });
      expect(pub.isError).not.toBe(true);
      // El estado del índice es metadato (sin contenido): sigue disponible.
      const status = await c.callTool({ name: 'vault_rag_status', arguments: { domes: ['conf'] } });
      expect(status.isError).not.toBe(true);
    } finally {
      await c.close();
    }
  }, 60000);

  it('un valor que no es exactamente «local» cuenta como nube', async () => {
    for (const v of ['cloud', 'Local', ' local', '']) {
      const c = await start(v);
      try {
        const all = await c.callTool({ name: 'vault_rag', arguments: { ...QUERY, domes: '*' } });
        expect(text(all), `SAVIA_VAULTS_CLIENT=${JSON.stringify(v)}`).not.toContain(SENTINEL);
        const read = await c.callTool({ name: 'vault_read', arguments: { vault: 'conf', path: 'nota.md' } });
        expect(read.isError).toBe(true);
      } finally {
        await c.close();
      }
    }
  }, 120000);

  it('con modelo local declarado (SAVIA_VAULTS_CLIENT=local) la N3 se lee', async () => {
    const c = await start('local');
    try {
      // Revisión r1 P1-A: la N3 se lee nombrándola; «*» no la incluye (ver el caso siguiente).
      const named = await c.callTool({ name: 'vault_rag', arguments: { ...QUERY, domes: ['conf'] } });
      expect(named.isError).not.toBe(true);
      expect(text(named)).toContain(SENTINEL);
      const read = await c.callTool({ name: 'vault_read', arguments: { vault: 'conf', path: 'nota.md' } });
      expect(read.isError).not.toBe(true);
      expect(text(read)).toContain(SENTINEL);
    } finally {
      await c.close();
    }
  }, 60000);

  // Revisión r2 P1-1 (corrección y seguridad): `vault_write` no es lectura, pero sus avisos (título duplicado, notas
  // vecinas, conflictos abiertos) citan títulos y valores de OTRAS notas de la cúpula. En una N3+ con cliente de nube,
  // la escritura se hace y los avisos no salen; con modelo local declarado salen como siempre.
  const WRITE = { vault: 'conf', path: 'nueva.md', content: '# Nueva\n\nVer [[nota]].\n' };
  it('vault_write en una cúpula N3 con cliente de nube no devuelve títulos de otras notas en los avisos', async () => {
    const c = await start();
    try {
      const w = await c.callTool({ name: 'vault_write', arguments: WRITE });
      expect(w.isError, text(w)).not.toBe(true);
      expect(text(w)).not.toContain('Confidencial');
      expect(text(w)).not.toContain('NEIGHBOR_NOTE');
      expect(text(w)).toContain('warnings_unavailable');
      expect(text(w)).toContain('LEVEL_NOT_ALLOWED');
    } finally {
      await c.close();
    }
  }, 60000);

  it('vault_write en una cúpula N3 con modelo local declarado sí devuelve los avisos', async () => {
    const c = await start('local');
    try {
      const w = await c.callTool({ name: 'vault_write', arguments: WRITE });
      expect(w.isError, text(w)).not.toBe(true);
      expect(text(w)).toContain('NEIGHBOR_NOTE');
      expect(text(w)).toContain('Confidencial');
    } finally {
      await c.close();
    }
  }, 60000);

  // Revisión r1 P1-A: `SAVIA_VAULTS_CLIENT` se fija en el entorno del servidor MCP, que el guard del motor no ve.
  // Si el servidor está declarado local y la sesión es de nube (OpenCode alternando Ollama y Claude), un «*» que
  // incluyera N3 devolvería N3 a la nube sin que nadie lo pare. Por eso «*» nunca incluye N3+, tampoco en local:
  // una cúpula N3 se lee nombrándola, y esa llamada sí la ve el guard (y la deniega en una sesión de nube).
  it('servidor declarado local: vault_rag "*" (o sin cúpulas) tampoco incluye la N3', async () => {
    const c = await start('local');
    try {
      const all = await c.callTool({ name: 'vault_rag', arguments: { ...QUERY, domes: '*' } });
      expect(all.isError).not.toBe(true);
      expect(text(all)).toContain('cúpula pública');
      expect(text(all)).not.toContain(SENTINEL);
      const byDefault = await c.callTool({ name: 'vault_rag', arguments: QUERY });
      expect(text(byDefault)).not.toContain(SENTINEL);
    } finally {
      await c.close();
    }
  }, 60000);
});
