import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { VaultStorage } from '../../src/storage/index.js';
import { VaultSecurity } from '../../src/security/index.js';
import type { VaultConfig } from '../../src/types.js';
import { HashEmbedder } from '../../src/rag/embedder.js';
import { RagService } from '../../src/rag/service.js';
import type { Chunk, RagDomeConfig, VirtualSource } from '../../src/rag/types.js';

// Mecanismo: en ESM (vitest 4) no se puede espiar un export de node:fs; se sustituye el módulo
// con ganchos controlables. Contrato y aserciones de los casos no cambian.
const fsHooks = vi.hoisted(() => ({
  open: undefined as undefined | ((realOpen: (...a: unknown[]) => number, file: unknown, flags: unknown, mode?: number) => number),
  readdir: undefined as undefined | ((realReaddir: (...a: unknown[]) => unknown, p: unknown, options?: unknown) => unknown),
}));
vi.mock('node:fs', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs')>();
  const openSync = ((file: unknown, flags: unknown, mode?: number) =>
    fsHooks.open ? fsHooks.open(real.openSync as never, file, flags, mode) : (real.openSync as never as (...a: unknown[]) => number)(file, flags, mode)) as typeof real.openSync;
  const readdirSync = ((p: unknown, options?: unknown) =>
    fsHooks.readdir ? fsHooks.readdir(real.readdirSync as never, p, options) : (real.readdirSync as never as (...a: unknown[]) => unknown)(p, options)) as typeof real.readdirSync;
  return { ...real, default: { ...real, openSync, readdirSync }, openSync, readdirSync };
});

const TEMP_ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'codex-tdd-vaults-symlink-'));
const tempDirs: string[] = [];

function tempDir(label: string): string {
  fs.mkdirSync(TEMP_ROOT, { recursive: true });
  const dir = fs.mkdtempSync(path.join(TEMP_ROOT, `${label}-`));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  vi.restoreAllMocks();
  fsHooks.open = fsHooks.readdir = undefined;
  for (const dir of tempDirs.splice(0)) fs.rmSync(dir, { recursive: true, force: true });
});

function vaultConfig(root: string): VaultConfig {
  return {
    name: 'codex-test', path: root, confidentiality: 'N2', deniedPaths: [],
    allowedExtensions: ['.md'], maxDepth: 12,
  } as VaultConfig;
}

const ragConfig: RagDomeConfig = { enabled: true, model: 'hash:test', chunkChars: 1200, overlap: 0.15, halfLifeDays: 0, excludeStatuses: [], inlineSyncBudget: 10 };

function service(root: string, home: string, files?: { enabled?: boolean }) {
  const dome = { name: 'codex-test', path: root, confidentiality: 'N2' as const, rag: ragConfig, ...(files ? { files } : {}) };
  const embedder = new HashEmbedder(64, { chunkChars: 1200, overlap: 0.15 }, 'codex-hash');
  return new RagService({ domes: () => [dome], home, env: {}, embedderFactory: () => embedder });
}

function virtualFile(text: string): VirtualSource {
  return {
    path: 'files/file_codex', hash: 'sha256:one', mtimeMs: Date.now(),
    chunks: () => [{
      id: 'files/file_codex#0', path: 'files/file_codex', ordinal: 0,
      heading: 'secret reference', text, embedText: text, hash: '',
      meta: { title: 'reference', modified: new Date().toISOString() },
      source: { kind: 'file', documentId: 'file_codex', revisionId: 'rev_1', name: 'reference', locator: { type: 'page', page: 1 } },
    } as Chunk],
  };
}

describe('confinamiento de cúpulas y RAG (Codex)', () => {
  it('el indexador omite un symlink exterior', async () => {
    const root = tempDir('dome');
    const outside = tempDir('outside');
    fs.writeFileSync(path.join(outside, 'secret.md'), 'SECRETO_EXTERNO codex');
    fs.symlinkSync(path.join(outside, 'secret.md'), path.join(root, 'linked.md'));
    const rag = service(root, tempDir('rag'));
    const report = await rag.sync('codex-test');
    expect(report.docs.added).toBe(0);
    expect(rag.activeDocumentChunks('codex-test', 'linked.md')).toHaveLength(0);
  });

  it('el indexador no lee un destino exterior si la ruta cambia a symlink después de open', async () => {
    const root = tempDir('race-dome');
    const outside = tempDir('race-outside');
    fs.writeFileSync(path.join(outside, 'secret.md'), 'SECRETO_EXTERNO codex');
    const target = path.join(root, 'race.md');
    fs.writeFileSync(target, 'contenido interno');
    const rag = service(root, tempDir('race-rag'));
    let replaced = false;
    fsHooks.open = ((realOpen, file, flags, mode) => {
      const fd = realOpen(file, flags, mode);
      if (!replaced && String(file) === target) {
        replaced = true;
        fs.unlinkSync(target);
        fs.symlinkSync(path.join(outside, 'secret.md'), target);
      }
      return fd;
    }) as typeof fsHooks.open;
    await rag.sync('codex-test', { rebuild: true });
    expect(replaced).toBe(true);
    expect(rag.activeDocumentChunks('codex-test', 'race.md')).toHaveLength(0);
    expect(fs.readFileSync(path.join(outside, 'secret.md'), 'utf8')).toContain('SECRETO_EXTERNO');
  });

  it('vault_write rechaza un enlace a fichero exterior y conserva su contenido', async () => {
    const root = tempDir('write-dome');
    const outside = tempDir('write-outside');
    const target = path.join(outside, 'victim.md');
    fs.writeFileSync(target, 'NO_MODIFICAR');
    fs.symlinkSync(target, path.join(root, 'victim.md'));
    const storage = new VaultStorage(vaultConfig(root));

    await expect(storage.write('victim.md', 'contenido atacante')).rejects.toThrow(/PATH_OUTSIDE_DOME/);
    expect(fs.readFileSync(target, 'utf8')).toBe('NO_MODIFICAR');
  });

  it('vault_write no sigue un symlink exterior colocado tras open', async () => {
    const root = tempDir('write-race-dome');
    const outside = tempDir('write-race-outside');
    const target = path.join(outside, 'victim.md');
    const note = path.join(root, 'race.md');
    fs.writeFileSync(target, 'NO_MODIFICAR');
    fs.writeFileSync(note, 'contenido previo');
    const storage = new VaultStorage(vaultConfig(root));
    let replaced = false;
    fsHooks.open = ((realOpen, file, flags, mode) => {
      const fd = realOpen(file, flags, mode);
      if (!replaced && String(file) === note && ((flags as number) & 3) === fs.constants.O_WRONLY) {
        replaced = true;
        fs.unlinkSync(note);
        fs.symlinkSync(target, note);
      }
      return fd;
    }) as typeof fsHooks.open;

    await expect(storage.write('race.md', 'contenido atacante')).rejects.toThrow(/PATH_OUTSIDE_DOME/);
    expect(replaced).toBe(true);
    expect(fs.readFileSync(target, 'utf8')).toBe('NO_MODIFICAR');
  });

  it('una nota que se convierte en symlink deja de servirse sin esperar al sync', async () => {
    const root = tempDir('note-dome');
    const outside = tempDir('note-outside');
    const note = path.join(root, 'guide.md');
    fs.writeFileSync(note, '# Cita\n\nORBITAL_TOKEN_7391 explicación confidencial');
    const rag = service(root, tempDir('note-rag'));
    await rag.sync('codex-test');
    fs.unlinkSync(note);
    fs.writeFileSync(path.join(outside, 'replacement.md'), '# Fuera\n\nORBITAL_TOKEN_7391 texto externo');
    fs.symlinkSync(path.join(outside, 'replacement.md'), note);

    const result = await rag.search({ queries: ['ORBITAL_TOKEN_7391'], domes: ['codex-test'], mode: 'bm25' });
    expect(result.results[0].hits).toHaveLength(0);
  });

  it('Files desactivado no devuelve hits virtuales que siguen en el índice', async () => {
    const root = tempDir('files-dome');
    const home = tempDir('files-rag');
    const source = virtualFile('FROSTED_ARCHIVE_4821 searchable file text');
    const indexer = new (await import('../../src/rag/indexer.js')).RagIndexer({
      dome: 'codex-test', vaultPath: root, home,
      cfg: { enabled: true, model: 'hash:test', chunkChars: 1200, overlap: 0.15, halfLifeDays: 0, excludeStatuses: [], inlineSyncBudget: 10 },
      embedder: new HashEmbedder(64, { chunkChars: 1200, overlap: 0.15 }, 'codex-hash'),
      sources: () => [source],
    });
    await indexer.sync();
    const rag = service(root, home, { enabled: false });
    const result = await rag.search({ queries: ['FROSTED_ARCHIVE_4821'], domes: ['codex-test'], mode: 'bm25' });
    expect(result.results[0].hits).toHaveLength(0);
  });

  it('un error de recorrido aborta sync y conserva los documentos activos', async () => {
    const root = tempDir('walk-dome');
    const home = tempDir('walk-rag');
    fs.mkdirSync(path.join(root, 'docs'));
    fs.writeFileSync(path.join(root, 'docs', 'kept.md'), '# Persistente\n\nSILVER_PINE_9921 dato indexado');
    const rag = service(root, home);
    await rag.sync('codex-test');
    fsHooks.readdir = ((realReaddir, p, options) => {
      if (String(p) === path.join(root, 'docs')) throw Object.assign(new Error('lectura denegada'), { code: 'EACCES' });
      return realReaddir(p, options);
    }) as typeof fsHooks.readdir;

    await expect(rag.sync('codex-test', { rebuild: true })).rejects.toThrow('lectura denegada');
    fsHooks.readdir = undefined;
    expect(rag.activeDocumentChunks('codex-test', 'docs/kept.md')).not.toHaveLength(0);
  });

  it.each([
    ['segmento padre', '../escape.md'],
    ['ruta absoluta', path.join(TEMP_ROOT, 'escape.md')],
    ['byte nulo', 'null\0.md'],
  ])('vault_write no escapa con %s', async (_label, requested) => {
    const root = tempDir('path-dome');
    const outside = path.join(path.dirname(root), 'escape.md');
    fs.writeFileSync(outside, 'EXTERNO_INTACTO');
    const storage = new VaultStorage(vaultConfig(root));
    await expect(storage.write(requested, 'ataque')).rejects.toThrow();
    expect(fs.readFileSync(outside, 'utf8')).toBe('EXTERNO_INTACTO');
  });

  it('la ruta Unicode descompuesta se mantiene dentro de la raíz', async () => {
    const root = tempDir('unicode-dome');
    const security = new VaultSecurity(vaultConfig(root));
    const decomposed = security.contain('e\u0301/nota.md');
    expect(decomposed.abs).toBe(path.join(root, 'e\u0301', 'nota.md'));
    expect(decomposed.abs === root || decomposed.abs.startsWith(`${root}${path.sep}`)).toBe(true);
  });
});
