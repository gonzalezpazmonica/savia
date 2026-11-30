// trusted-bin.ts — binarios de confianza para los guards de autoridad (paridad con
// .claude/hooks/lib/safe-env.sh, barrido-rutas 3).
//
// El PATH heredado empieza por directorios que el agente puede escribir (~/.local/bin, ~/.bun/bin…).
// Un `git` plantado ahí que sale 128 hacía creer a los guards que el destino estaba fuera de todo repo.
// Aquí los binarios se resuelven solo desde directorios del sistema que el usuario actual NO puede
// escribir. SAVIA_TRUSTED_BIN_DIRS (separado por «:») sustituye la lista y se acepta tal cual: es
// decisión de la operadora (p. ej. macOS con Homebrew).

import { accessSync, constants, statSync } from "node:fs";
import { join } from "node:path";

const DEFAULT_DIRS = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:/opt/local/bin";

function isDir(p: string): boolean {
  try { return statSync(p).isDirectory(); } catch { return false; }
}

function writable(p: string): boolean {
  try { accessSync(p, constants.W_OK); return true; } catch { return false; }
}

// `defaults` existe para los tests: la lista real del sistema no suele tener directorios escribibles.
export function trustedBinDirs(env: NodeJS.ProcessEnv = process.env, defaults: string = DEFAULT_DIRS): string[] {
  const explicit = !!env.SAVIA_TRUSTED_BIN_DIRS;
  const list = (explicit ? env.SAVIA_TRUSTED_BIN_DIRS! : defaults).split(":");
  const isRoot = typeof process.getuid === "function" && process.getuid() === 0;
  const out: string[] = [];
  for (const d of list) {
    if (!d || !d.startsWith("/") || !isDir(d) || out.includes(d)) continue;
    if (!explicit && !isRoot && writable(d)) continue;
    out.push(d);
  }
  return out.length ? out : ["/usr/bin", "/bin"];
}

export function trustedBin(name: string, env: NodeJS.ProcessEnv = process.env): string | null {
  for (const d of trustedBinDirs(env)) {
    const p = join(d, name);
    try {
      if (statSync(p).isFile()) { accessSync(p, constants.X_OK); return p; }
    } catch {
      // no está o no es ejecutable: siguiente
    }
  }
  return null;
}
