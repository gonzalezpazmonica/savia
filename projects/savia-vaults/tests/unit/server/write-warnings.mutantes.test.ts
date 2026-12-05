// Auditoría de mutación de #1650 (docs/evidence/mutacion/pr1650-vaults-avisos.md).
// Cada test mata un mutante que sobrevivía a los tests de la PR; el identificador va en el nombre.
import { describe, expect, it } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import {
  computeWriteWarnings, writeWarningsResult, WarningsUnavailableError, type NoteSource,
} from '../../../src/server/write-warnings.js';
import { howToProceed } from '../../../src/server/how-to-proceed.js';
import { SecurityError } from '../../../src/security/index.js';
import { VaultStorage } from '../../../src/storage/index.js';
import { FilesError } from '../../../src/files/types.js';
import { RouteError } from '../../../src/retrieval/route.js';

type N = { content: string; fm?: Record<string, unknown> };
function source(notes: Record<string, N>, extra: string[] = []): NoteSource {
  return {
    list: async () => [...Object.keys(notes), ...extra],
    read: async (p: string) => {
      const n = notes[p];
      if (!n) throw new Error('Note not found');
      return { path: p, name: p.replace(/\.md$/, '').split('/').pop()!, frontmatter: n.fm ?? {}, content: n.content };
    },
  };
}
const codes = (w: Array<{ code: string }>) => w.map(x => x.code);
const busy = (ms: number) => { const t = Date.now() + ms; while (Date.now() < t) { /* lectura síncrona */ } };

describe('mutantes de write-warnings (#1650)', () => {
  it('W04: una nota ilegible no tumba los avisos de las demás', async () => {
    const s = source({ 'a.md': { content: '# A\n[[no-existe]]' } }, ['ilegible.md']);
    const r = await writeWarningsResult(s, 'a.md', 'N2');
    expect(r).toHaveProperty('warnings');
    expect(codes((r as { warnings: Array<{ code: string }> }).warnings)).toContain('BROKEN_WIKILINK');
  });

  it('W05/W06: tras agotar el plazo el cálculo deja de leer, también en segundo plano', async () => {
    const notes: Record<string, N> = {};
    for (let i = 0; i < 200; i++) notes[`n${String(i).padStart(4, '0')}.md`] = { content: `# Nota ${i}` };
    const base = source(notes);
    let reads = 0;
    const s: NoteSource = { list: base.list, read: async (p) => { reads++; busy(3); return base.read(p); } };
    expect(await writeWarningsResult(s, 'n0000.md', 'N2', { timeoutMs: 60 })).toEqual({ warnings_unavailable: true });
    // 200 lecturas de 3 ms son 600 ms: si el plazo no corta el bucle, al esperar se habrían leído todas.
    await new Promise(r => setTimeout(r, 800));
    expect(reads).toBeLessThan(120);
  });

  it('W19: el plazo se comprueba también después de cargar (conflictos y comunidades)', async () => {
    const base = source({ 'a.md': { content: '# A' } });
    const s: NoteSource = { list: base.list, read: async (p) => { busy(40); return base.read(p); } };
    // La única comprobación del bucle ocurre antes de la lectura lenta; el plazo vence durante ella.
    await expect(computeWriteWarnings(s, 'a.md', 'N2', Date.now() + 15)).rejects.toBeInstanceOf(WarningsUnavailableError);
  });

  it('W14: un title de frontmatter en blanco no tapa el H1', async () => {
    const s = source({
      'a.md': { content: '# Plan Común\n[[b]]', fm: { title: '   ' } },
      'b.md': { content: '# Plan común\n[[a]]' },
    });
    const w = await computeWriteWarnings(s, 'a.md', 'N2');
    expect(w.find(x => x.code === 'DUPLICATE_TITLE')?.target).toBe('b.md');
  });

  it('W15: un «## subtítulo» no es el título de la nota', async () => {
    const s = source({
      'a.md': { content: 'intro\n## Sección común\n[[b]]' },
      'b.md': { content: 'otra\n## Sección común\n[[a]]' },
    });
    expect(codes(await computeWriteWarnings(s, 'a.md', 'N2'))).not.toContain('DUPLICATE_TITLE');
  });
});

describe('mutantes de how-to-proceed (#1650)', () => {
  it('H01: «Extension not allowed» dentro de otro mensaje de seguridad no es un error de extensión', () => {
    const h = howToProceed(new SecurityError('Access denied: Extension not allowed'))!;
    expect(h).toMatch(/ruta relativa/);
    expect(h).not.toMatch(/extensión/);
  });

  it('H02: IDEMPOTENCY_CONFLICT recibe la frase de conflicto de versión', () => {
    expect(howToProceed(new FilesError('IDEMPOTENCY_CONFLICT', 'x'))).toMatch(/vuelve a leer/);
  });

  it('H03: un código de FilesError sin frase no inventa orientación', () => {
    for (const code of ['CHECKSUM_MISMATCH', 'EXPIRED', 'LOCKED'] as const) {
      expect(howToProceed(new FilesError(code, 'x'))).toBeUndefined();
    }
  });

  it('H04: RouteError orienta a quitar o corregir route', () => {
    expect(howToProceed(new RouteError('UNKNOWN_ROUTE', 'x'))).toMatch(/parámetro route/);
  });

  it('H05: QUARANTINED_PATH real del almacén recibe su frase', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'htp-q-'));
    try {
      fs.writeFileSync(path.join(dir, 'q.md'), '---\nconfidentiality: zzz\n---\nx\n');
      const st = new VaultStorage({ name: 'D', path: dir, allowedExtensions: [], deniedPaths: [], maxDepth: 3, maxFileSize: 1_000_000, confidentiality: 'N2' });
      let err: unknown;
      try { await st.write('q.md', '# limpia\n'); } catch (e) { err = e; }
      expect(String((err as Error)?.message)).toMatch(/^QUARANTINED_PATH\b/);
      expect(howToProceed(err)).toMatch(/usa otra ruta/);
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  });

  it('H06: POLICY_DENIED a mitad de un mensaje ajeno no recibe frase', () => {
    expect(howToProceed(new Error('fallo previo: POLICY_DENIED en otra parte'))).toBeUndefined();
  });
});
