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

/** Escribe `abs` (ya dentro de `root`) sin seguir enlaces; no trunca nada hasta verificar el descriptor. */
export function writeContainedFile(root: string, abs: string, content: string | Buffer): void {
  const realRoot = fs.realpathSync(root);
  const fd = openNoFollow(abs, fs.constants.O_WRONLY | fs.constants.O_CREAT, 0o666);
  try {
    assertContained(fd, abs, realRoot);
    fs.ftruncateSync(fd, 0);
    fs.writeSync(fd, typeof content === 'string' ? Buffer.from(content) : content, 0, undefined, 0);
  } finally {
    fs.closeSync(fd);
  }
}
