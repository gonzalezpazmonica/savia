// Carreras de symlink en escritura (VaultStorage.write) y en el indexador RAG.
// Los spies sobre `fs` no funcionan en ESM (vitest 4: "Cannot spy on export"), por eso se
// sustituye node:fs con vi.mock y ganchos controlables; el resto pasa al fs real.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import * as os from 'node:os';
import * as path from 'node:path';

type Hooks = {
  beforeOpen?: (file: string, flags: unknown) => void;
  afterOpen?: (file: string, flags: unknown) => void;
  readdir?: (p: string) => void;
  opens: Array<{ file: string; flags: number }>;
};
const hooks = vi.hoisted((): Hooks => ({ opens: [] }));

vi.mock('node:fs', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs')>();
  const openSync = ((file: unknown, flags: unknown, mode?: number) => {
    hooks.opens.push({ file: String(file), flags: Number(flags) });
    hooks.beforeOpen?.(String(file), flags);
    const fd = (real.openSync as (...a: unknown[]) => number)(file, flags, mode);
    hooks.afterOpen?.(String(file), flags);
    return fd;
  }) as typeof real.openSync;
  const readdirSync = ((p: unknown, ...rest: unknown[]) => {
    hooks.readdir?.(String(p));
    return (real.readdirSync as (...a: unknown[]) => unknown)(p, ...rest);
  }) as typeof real.readdirSync;
  return { ...real, default: { ...real, openSync, readdirSync }, openSync, readdirSync };
});

const fs = await vi.importActual<typeof import('node:fs')>('node:fs');
const { VaultStorage } = await import('../../../src/storage/index.js');
const { HashEmbedder } = await import('../../../src/rag/embedder.js');
const { RagService } = await import('../../../src/rag/service.js');
const { listIndexable } = await import('../../../src/rag/indexer.js');
type VaultConfig = import('../../../src/types.js').VaultConfig;

const TEMP_ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-symlink-race-'));
const dirs: string[] = [];
const tmp = (label: string) => {
  const d = fs.mkdtempSync(path.join(TEMP_ROOT, `${label}-`));
  dirs.push(d);
  return d;
};

beforeEach(() => { hooks.beforeOpen = hooks.afterOpen = hooks.readdir = undefined; hooks.opens = []; });
afterEach(() => {
  hooks.beforeOpen = hooks.afterOpen = hooks.readdir = undefined;
  for (const d of dirs.splice(0)) fs.rmSync(d, { recursive: true, force: true });
});

const vaultConfig = (root: string): VaultConfig => ({
  name: 'race', path: root, confidentiality: 'N2', deniedPaths: [], allowedExtensions: ['.md'], maxDepth: 12,
} as VaultConfig);
const ragCfg = { enabled: true, model: 'hash:test', chunkChars: 1200, overlap: 0.15, halfLifeDays: 0, excludeStatuses: [], inlineSyncBudget: 10 };
function service(root: string, home: string) {
  const dome = { name: 'race', path: root, confidentiality: 'N2' as const, rag: ragCfg };
  const embedder = new HashEmbedder(64, { chunkChars: 1200, overlap: 0.15 }, 'race-hash');
  return new RagService({ domes: () => [dome], home, env: {}, embedderFactory: () => embedder });
}

describe('VaultStorage.write — carreras de symlink', () => {
  it('symlink exterior colocado tras el open: se rechaza y el destino no se toca', async () => {
    const root = tmp('w-dome');
    const outside = tmp('w-out');
    const victim = path.join(outside, 'victim.md');
    const note = path.join(root, 'race.md');
    fs.writeFileSync(victim, 'NO_MODIFICAR');
    fs.writeFileSync(note, 'previo');
    let swapped = false;
    hooks.afterOpen = (file) => {
      if (!swapped && file === note) { swapped = true; fs.unlinkSync(note); fs.symlinkSync(victim, note); }
    };
    await expect(new VaultStorage(vaultConfig(root)).write('race.md', 'atacante')).rejects.toThrow(/PATH_OUTSIDE_DOME/);
    expect(swapped).toBe(true);
    expect(fs.readFileSync(victim, 'utf8')).toBe('NO_MODIFICAR');
  });

  it('nota borrada entre lstat y open: error de dominio, no ENOENT crudo', async () => {
    const root = tmp('w2-dome');
    const note = path.join(root, 'gone.md');
    fs.writeFileSync(note, 'previo');
    // Solo en el open de escritura: la clasificación previa (#1816) también abre la nota, en lectura.
    hooks.beforeOpen = (file, flags) => {
      if (file === note && (Number(flags) & (fs.constants.O_WRONLY | fs.constants.O_RDWR))) fs.unlinkSync(note);
    };
    await expect(new VaultStorage(vaultConfig(root)).write('gone.md', 'x')).rejects.toThrow(/PATH_OUTSIDE_DOME/);
  });

  it('symlink creado en una nota nueva entre lstat y open: error de dominio, no EEXIST crudo', async () => {
    const root = tmp('w3-dome');
    const outside = tmp('w3-out');
    const victim = path.join(outside, 'v.md');
    const note = path.join(root, 'fresh.md');
    fs.writeFileSync(victim, 'NO_MODIFICAR');
    hooks.beforeOpen = (file) => { if (file === note) fs.symlinkSync(victim, note); };
    await expect(new VaultStorage(vaultConfig(root)).write('fresh.md', 'x')).rejects.toThrow(/PATH_OUTSIDE_DOME/);
    expect(fs.readFileSync(victim, 'utf8')).toBe('NO_MODIFICAR');
  });

  it('el open de una nota existente usa O_NOFOLLOW (no abre el destino de un symlink)', async () => {
    const root = tmp('w4-dome');
    const note = path.join(root, 'n.md');
    fs.writeFileSync(note, 'previo');
    await new VaultStorage(vaultConfig(root)).write('n.md', 'nuevo');
    const open = hooks.opens.find(o => o.file === note)!;
    expect(open.flags & fs.constants.O_NOFOLLOW).toBe(fs.constants.O_NOFOLLOW);
    expect(fs.readFileSync(note, 'utf8')).toBe('nuevo');
  });
});

describe('RagIndexer — carreras de symlink y recorrido', () => {
  it('ruta que pasa a symlink exterior tras el open: no se indexa el destino', async () => {
    const root = tmp('i-dome');
    const outside = tmp('i-out');
    const secret = path.join(outside, 'secret.md');
    const target = path.join(root, 'race.md');
    fs.writeFileSync(secret, 'SECRETO_EXTERNO');
    fs.writeFileSync(target, 'contenido interno');
    let swapped = false;
    hooks.afterOpen = (file) => {
      if (!swapped && file === target) { swapped = true; fs.unlinkSync(target); fs.symlinkSync(secret, target); }
    };
    const rag = service(root, tmp('i-home'));
    await rag.sync('race', { rebuild: true });
    expect(swapped).toBe(true);
    expect(rag.activeDocumentChunks('race', 'race.md')).toHaveLength(0);
  });

  it('el open del indexador usa O_NOFOLLOW', async () => {
    const root = tmp('i2-dome');
    const target = path.join(root, 'a.md');
    fs.writeFileSync(target, '# a\n\ntexto');
    await service(root, tmp('i2-home')).sync('race', { rebuild: true });
    const open = hooks.opens.find(o => o.file === target)!;
    expect(open.flags & fs.constants.O_NOFOLLOW).toBe(fs.constants.O_NOFOLLOW);
  });

  it('error de readdir en un subdirectorio: listIndexable lanza (no parece vacío)', () => {
    const root = tmp('l-dome');
    fs.mkdirSync(path.join(root, 'docs'));
    fs.writeFileSync(path.join(root, 'docs', 'k.md'), '# k');
    hooks.readdir = (p) => {
      if (p === path.join(root, 'docs')) throw Object.assign(new Error('lectura denegada'), { code: 'EACCES' });
    };
    expect(() => listIndexable(root)).toThrow('lectura denegada');
  });

  it('error de readdir: sync aborta y conserva el documento activo del índice', async () => {
    const root = tmp('s-dome');
    const home = tmp('s-home');
    fs.mkdirSync(path.join(root, 'docs'));
    fs.writeFileSync(path.join(root, 'docs', 'kept.md'), '# Persistente\n\nSILVER_PINE_9921 dato');
    const rag = service(root, home);
    await rag.sync('race');
    hooks.readdir = (p) => {
      if (p === path.join(root, 'docs')) throw Object.assign(new Error('lectura denegada'), { code: 'EACCES' });
    };
    await expect(rag.sync('race', { rebuild: true })).rejects.toThrow('lectura denegada');
    hooks.readdir = undefined;
    expect(rag.activeDocumentChunks('race', 'docs/kept.md')).not.toHaveLength(0);
  });

  it('error de readdir: status() no se cae y marca la cúpula con una alerta', async () => {
    const root = tmp('st-dome');
    const home = tmp('st-home');
    fs.mkdirSync(path.join(root, 'docs'));
    fs.writeFileSync(path.join(root, 'docs', 'k.md'), '# k\n\ntexto');
    const rag = service(root, home);
    await rag.sync('race');
    hooks.readdir = (p) => {
      if (p === path.join(root, 'docs')) throw Object.assign(new Error('lectura denegada'), { code: 'EACCES' });
    };
    const [st] = await rag.status(['race']);
    expect(st.slo.ok).toBe(false);
    expect(st.slo.alerts.join(' ')).toMatch(/walk-failed/);
  });
});
