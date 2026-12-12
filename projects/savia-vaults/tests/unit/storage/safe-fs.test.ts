// Auditoría Codex P1 — lectura y escritura sin seguir enlaces ni salir de la raíz de la cúpula.
import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { readContainedFile, writeContainedFile } from '../../../src/security/safe-fs.js';
import { fileServable } from '../../../src/storage/note-level.js';

describe('safe-fs', () => {
  let tmp: string;
  let root: string;
  beforeEach(() => {
    tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'savia-safefs-'));
    root = path.join(tmp, 'D');
    fs.mkdirSync(path.join(root, 'sub'), { recursive: true });
    fs.writeFileSync(path.join(tmp, 'fuera.md'), 'externo');
    fs.writeFileSync(path.join(root, 'ok.md'), 'dentro');
  });
  afterEach(() => fs.rmSync(tmp, { recursive: true, force: true }));

  it('lee un fichero normal', () => {
    expect(readContainedFile(root, 'ok.md').toString()).toBe('dentro');
  });
  it('rechaza un fichero que es un enlace (aunque apunte fuera)', () => {
    fs.symlinkSync(path.join(tmp, 'fuera.md'), path.join(root, 'enl.md'));
    expect(() => readContainedFile(root, 'enl.md')).toThrow(/symlink|enlace/i);
  });
  it('rechaza un fichero dentro de un directorio enlazado fuera', () => {
    fs.mkdirSync(path.join(tmp, 'otra'));
    fs.writeFileSync(path.join(tmp, 'otra', 'x.md'), 'externo');
    fs.symlinkSync(path.join(tmp, 'otra'), path.join(root, 'dirlink'));
    expect(() => readContainedFile(root, 'dirlink/x.md')).toThrow(/fuera|outside/i);
  });
  it('escribir sobre un enlace no toca el destino externo', () => {
    fs.symlinkSync(path.join(tmp, 'fuera.md'), path.join(root, 'enl.md'));
    expect(() => writeContainedFile(root, path.join(root, 'enl.md'), 'pisado')).toThrow();
    expect(fs.readFileSync(path.join(tmp, 'fuera.md'), 'utf-8')).toBe('externo');
  });
  it('R1-3: un directorio intermedio enlazado fuera no deja un fichero creado fuera', () => {
    fs.mkdirSync(path.join(tmp, 'otra'));
    fs.symlinkSync(path.join(tmp, 'otra'), path.join(root, 'enl'));
    expect(() => writeContainedFile(root, path.join(root, 'enl', 'nuevo.md'), 'x')).toThrow(/PATH_OUTSIDE_DOME/);
    expect(fs.existsSync(path.join(tmp, 'otra', 'nuevo.md'))).toBe(false);
  });
  it('escribe un fichero nuevo y sobrescribe uno existente', () => {
    writeContainedFile(root, path.join(root, 'sub', 'n.md'), 'uno');
    writeContainedFile(root, path.join(root, 'sub', 'n.md'), 'dos');
    expect(fs.readFileSync(path.join(root, 'sub', 'n.md'), 'utf-8')).toBe('dos');
  });
  it('una nota que es un enlace no es servible', () => {
    fs.symlinkSync(path.join(tmp, 'fuera.md'), path.join(root, 'enl.md'));
    expect(fileServable(path.join(root, 'enl.md'), 'enl.md', 'N2')).toBe(false);
  });
});
