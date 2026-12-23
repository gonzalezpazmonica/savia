import * as fs from 'node:fs';
import * as path from 'node:path';
import { SecurityError } from './index.js';

/**
 * Auditoría Codex (P1): lectura y escritura dentro de la raíz de una cúpula sin seguir enlaces
 * simbólicos en el último tramo y comprobando, sobre el descriptor ya abierto, que el fichero
 * real sigue dentro de la raíz. Cierra la carrera entre «comprobar la ruta» y «usarla».
 */

const NOFOLLOW = fs.constants.O_NOFOLLOW ?? 0;

function openNoFollow(full: string, flags: number, mode?: number): number {
  try {
    return fs.openSync(full, flags | NOFOLLOW, mode);
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code === 'ELOOP') {
      throw new SecurityError('PATH_OUTSIDE_DOME: enlace simbólico no permitido');
    }
    throw e;
  }
}

/** El descriptor abierto es un fichero regular y es el mismo que la ruta real, dentro de la raíz. */
function assertContained(fd: number, full: string, realRoot: string): fs.Stats {
  const st = fs.fstatSync(fd);
  if (!st.isFile()) throw new SecurityError('PATH_OUTSIDE_DOME: no es un fichero regular');
  const real = fs.realpathSync(full);
  if (real !== realRoot && !real.startsWith(realRoot + path.sep)) {
    throw new SecurityError('PATH_OUTSIDE_DOME: el fichero real queda fuera de la cúpula');
  }
  const rs = fs.statSync(real);
  if (rs.ino !== st.ino || rs.dev !== st.dev) {
    throw new SecurityError('PATH_OUTSIDE_DOME: el fichero cambió mientras se abría');
  }
  return st;
}

/** Lee `rel` (relativo a `root`) sin seguir enlaces ni salir de la raíz. */
export function readContainedFile(root: string, rel: string): Buffer {
  const realRoot = fs.realpathSync(root);
  const full = path.join(realRoot, rel);
  const fd = openNoFollow(full, fs.constants.O_RDONLY);
  try {
    assertContained(fd, full, realRoot);
    return fs.readFileSync(fd);
  } finally {
    fs.closeSync(fd);
  }
}

/** El directorio padre real de `abs` sigue dentro de la raíz (antes de abrir o crear nada). */
function assertParentContained(abs: string, realRoot: string): void {
  const parent = fs.realpathSync(path.dirname(abs));
  if (parent !== realRoot && !parent.startsWith(realRoot + path.sep)) {
    throw new SecurityError('PATH_OUTSIDE_DOME: el directorio real queda fuera de la cúpula');
  }
}

/** `writeSync` puede escribir de menos: repite hasta el final o falla, para no firmar lo que no está. */
function writeAll(fd: number, data: Buffer): void {
  let done = 0;
  while (done < data.length) {
    const n = fs.writeSync(fd, data, done, data.length - done, done);
    if (n <= 0) throw new Error(`escritura incompleta: ${done} de ${data.length} bytes`);
    done += n;
  }
}

/**
 * Escribe `abs` (ya dentro de `root`) sin seguir enlaces; no trunca nada hasta verificar el descriptor.
 * Revisión R1-3: el directorio padre se valida con realpath antes de abrir y un fichero creado por
 * esta llamada que no supera la verificación se elimina (Node no tiene `openat`).
 */
export function writeContainedFile(root: string, abs: string, content: string | Buffer): void {
  const realRoot = fs.realpathSync(root);
  assertParentContained(abs, realRoot);
  // Nota nueva: O_EXCL impide seguir un enlace creado en medio; existente: O_WRONLY sin crear.
  const created = fs.lstatSync(abs, { throwIfNoEntry: false }) === undefined;
  let fd: number;
  try {
    fd = openNoFollow(abs, created ? fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL : fs.constants.O_WRONLY, 0o666);
  } catch (e) {
    // La ruta cambió entre la comprobación y el open: fallo cerrado con error de dominio.
    const code = (e as NodeJS.ErrnoException).code;
    if (code === 'ENOENT' || code === 'EEXIST') {
      throw new SecurityError(`PATH_OUTSIDE_DOME: la ruta cambió durante la escritura (${code})`);
    }
    throw e;
  }
  try {
    assertParentContained(abs, realRoot);
    assertContained(fd, abs, realRoot);
    fs.ftruncateSync(fd, 0);
    writeAll(fd, typeof content === 'string' ? Buffer.from(content) : content);
  } catch (e) {
    if (created) { try { fs.unlinkSync(abs); } catch { /* ya no está */ } }
    throw e;
  } finally {
    fs.closeSync(fd);
  }
}
