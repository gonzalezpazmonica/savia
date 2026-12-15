// Revisión R1-2: la carrera «listar → leer» del indexador. Tras listar, la nota pasa a ser un enlace
// a un destino externo; el indexador no debe indexar el contenido del destino.
import { describe, it, expect, vi } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

const hook = vi.hoisted(() => ({ after: undefined as undefined | ((dir: string) => void) }));
vi.mock('node:fs', async (orig) => {
  const actual = await orig<typeof import('node:fs')>();
  const readdirSync = ((...args: unknown[]) => {
    const out = (actual.readdirSync as (...a: unknown[]) => unknown)(...args);
    hook.after?.(String(args[0]));
    return out;
  }) as typeof actual.readdirSync;
  return { ...actual, default: { ...actual, readdirSync }, readdirSync };
});

import { RagService } from '../../../src/rag/service.js';
import { HashEmbedder } from '../../../src/rag/embedder.js';
import { readActive, domeDir } from '../../../src/rag/store.js';
import type { ResolvedRagConfig } from '../../../src/rag/types.js';

const long = (s: string) => `${s}. `.repeat(12);

describe('Revisión R1: carrera del indexador', () => {
  it('R1-2: no se indexa el destino de un enlace puesto tras el recorrido', async () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-aud2-race-'));
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-aud2-race-home-'));
    const vault = path.join(root, 'D');
    fs.mkdirSync(vault);
    const secret = path.join(root, 'N3.md');
    fs.writeFileSync(secret, long('contenido reservado gorrion'));
    const a = path.join(vault, 'a.md');
    fs.writeFileSync(a, long('nota normal'));
    let swapped = false;
    hook.after = (dir) => {
      if (!swapped && dir === vault) { swapped = true; fs.rmSync(a); fs.symlinkSync(secret, a); }
    };
    const svc = new RagService({
      domes: () => [{ name: 'D', path: vault, confidentiality: 'N2', rag: { enabled: true, model: 'm', inlineSyncBudget: 0 } }],
      home,
      embedderFactory: (cfg: ResolvedRagConfig) => new HashEmbedder(64, cfg, cfg.model),
    });
    try { await svc.sync('D'); } catch { /* abortar también es válido */ }
    hook.after = undefined;
    expect(swapped).toBe(true);
    const active = readActive(home, 'D').active;
    let blob = '';
    if (active) {
      const dir = path.join(domeDir(home, 'D'), active);
      for (const f of fs.readdirSync(dir)) blob += fs.readFileSync(path.join(dir, f)).toString('latin1');
    }
    expect(blob).not.toContain('gorrion');
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(home, { recursive: true, force: true });
  });
});
