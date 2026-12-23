// Revisión del tren A (#1836), hallazgo 5: una escritura corta no puede dejar la nota a medias.
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import * as os from 'node:os';
import * as path from 'node:path';

/** Bytes que acepta cada llamada a writeSync: simula escrituras cortas. */
const CHUNK = 3;
let stuck = false;

vi.mock('node:fs', async (importOriginal) => {
  const real = await importOriginal<typeof import('node:fs')>();
  return {
    ...real,
    writeSync: (fd: number, buf: Buffer, offset: number, length: number | undefined, position: number) => {
      if (stuck) return 0;
      const n = Math.min(CHUNK, length ?? buf.length - offset);
      return real.writeSync(fd, buf, offset, n, position);
    },
  };
});

const fs = await import('node:fs');
const { writeContainedFile } = await import('../../../src/security/safe-fs.js');

describe('safe-fs ante escrituras cortas', () => {
  let root: string;
  beforeEach(() => {
    stuck = false;
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-safefs-corta-'));
  });
  afterEach(() => fs.rmSync(root, { recursive: true, force: true }));

  it('escribe el contenido entero, también con caracteres de varios bytes', () => {
    const body = '---\nconfidentiality: N1\n---\ncuerpo con eñe y más texto\n';
    writeContainedFile(root, path.join(root, 'n.md'), body);
    expect(fs.readFileSync(path.join(root, 'n.md'), 'utf-8')).toBe(body);
  });

  it('si no avanza, falla y no deja una nota nueva a medias', () => {
    stuck = true;
    expect(() => writeContainedFile(root, path.join(root, 'n.md'), 'texto')).toThrow();
    expect(fs.existsSync(path.join(root, 'n.md'))).toBe(false);
  });
});
