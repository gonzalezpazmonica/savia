// Auditoría externa (Codex) de cúpulas y RAG — P1 carrera de symlink al indexar/servir,
// P1 hits de Files sin ACL con Files desactivado, P2 errores de recorrido leídos como borrados.
import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { RagService, type RagDomeRef } from '../../../src/rag/service.js';
import { HashEmbedder } from '../../../src/rag/embedder.js';
import { listIndexable } from '../../../src/rag/indexer.js';
import { readActive } from '../../../src/rag/store.js';
import type { ResolvedRagConfig } from '../../../src/rag/types.js';

const long = (s: string) => `${s}. `.repeat(12);

describe('Auditoría Codex: RAG', () => {
  let root: string;
  let home: string;
  let vault: string;
  let dome: RagDomeRef;

  beforeEach(() => {
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-aud2-rag-'));
    home = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-aud2-rag-home-'));
    vault = path.join(root, 'D');
    fs.mkdirSync(vault);
    dome = { name: 'D', path: vault, confidentiality: 'N2', rag: { enabled: true, model: 'm', inlineSyncBudget: 0 } };
  });
  afterEach(() => {
    fs.chmodSync(vault, 0o755);
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(home, { recursive: true, force: true });
  });

  const service = () => new RagService({
    domes: () => [dome], home,
    embedderFactory: (cfg: ResolvedRagConfig) => new HashEmbedder(64, cfg, cfg.model),
  });

  it('P1: una nota sustituida por un enlace a una nota de otra cúpula no se sirve', async () => {
    const secret = path.join(root, 'N3.md'); // sin frontmatter: «ausente» = hereda el nivel bajo
    fs.writeFileSync(secret, long('contenido reservado zorzal'));
    fs.writeFileSync(path.join(vault, 'a.md'), long('nota normal'));
    await service().sync('D');
    fs.rmSync(path.join(vault, 'a.md'));
    fs.symlinkSync(secret, path.join(vault, 'a.md'));
    const r = await service().search({ queries: ['nota normal'], domes: ['D'], mode: 'bm25', k: 5 });
    expect(r.results[0].hits.map(h => h.path)).not.toContain('a.md');
  });

  it('P2: un subdirectorio ilegible aborta el sync y conserva el índice activo', async () => {
    fs.mkdirSync(path.join(vault, 'sub'));
    fs.writeFileSync(path.join(vault, 'sub', 'b.md'), long('nota en subdirectorio'));
    fs.writeFileSync(path.join(vault, 'a.md'), long('nota raiz'));
    await service().sync('D');
    const before = readActive(home, 'D').active;
    fs.chmodSync(path.join(vault, 'sub'), 0o000);
    try {
      expect(() => listIndexable(vault)).toThrow();
      await expect(service().sync('D')).rejects.toThrow();
      expect(readActive(home, 'D').active).toBe(before);
    } finally {
      fs.chmodSync(path.join(vault, 'sub'), 0o755);
    }
  });
});
