// trusted-bin.ts — binarios de confianza para los guards de autoridad (paridad con .claude/hooks/lib/safe-env.sh).
//
// El PATH heredado empieza por directorios que el agente puede escribir (~/.local/bin, ~/.bun/bin…):
// un `git` o un `bash` plantados ahí decidían la exención de projects/ o el veredicto del clasificador.
// Aquí solo se aceptan binarios de directorios del sistema que el usuario actual no puede escribir.
// SAVIA_TRUSTED_BIN_DIRS (separado por «:») sustituye la lista y se acepta tal cual (decisión de la
// operadora, p. ej. macOS con Homebrew). En Windows no hay lista de confianza: devuelve null.
// SAVIA_BASH (ruta del bash que ejecuta el clasificador del gate de soberanía) tiene el mismo modelo:
// se acepta tal cual porque viene del entorno del proceso de OpenCode, que fija la operadora, no el
// agente; quien controla ese entorno ya puede apagar el guard. No debe apuntar a un directorio que el
// agente pueda escribir.
import { accessSync, constants, statSync } from "node:fs";

const DEFAULT_DIRS = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/local/bin", "/opt/homebrew/bin", "/opt/local/bin"];

function isDir(p: string): boolean {
  try { return statSync(p).isDirectory(); } catch { return false; }
}

function writable(p: string): boolean {
  try { accessSync(p, constants.W_OK); return true; } catch { return false; }
}

export function trustedDirs(env: NodeJS.ProcessEnv = process.env): string[] {
  const explicit = !!env.SAVIA_TRUSTED_BIN_DIRS;
  const list = explicit ? String(env.SAVIA_TRUSTED_BIN_DIRS).split(":") : DEFAULT_DIRS;
  const root = typeof process.getuid === "function" && process.getuid() === 0;
  const out: string[] = [];
  for (const d of list) {
    if (!d || !d.startsWith("/") || !isDir(d) || out.includes(d)) continue;
    if (!explicit && !root && writable(d)) continue;
    out.push(d);
  }
  return out;
}

// Variante con lista de partida inyectable (tests) y red de seguridad: si ningún directorio sirve,
// /usr/bin:/bin. La usa el gate de soberanía para fijar el PATH del binario que decide la exención.
export function trustedBinDirs(env: NodeJS.ProcessEnv = process.env, defaults: string = DEFAULT_DIRS.join(":")): string[] {
  const explicit = !!env.SAVIA_TRUSTED_BIN_DIRS;
  const list = (explicit ? String(env.SAVIA_TRUSTED_BIN_DIRS) : defaults).split(":");
  const root = typeof process.getuid === "function" && process.getuid() === 0;
  const out: string[] = [];
  for (const d of list) {
    if (!d || !d.startsWith("/") || !isDir(d) || out.includes(d)) continue;
    if (!explicit && !root && writable(d)) continue;
    out.push(d);
  }
  return out.length ? out : ["/usr/bin", "/bin"];
}

// Ruta absoluta de `name` en un directorio de confianza, o null si no hay.
export function trustedBin(name: string, env: NodeJS.ProcessEnv = process.env, platform: string = process.platform): string | null {
  if (platform === "win32") return null;
  for (const d of trustedDirs(env)) {
    const p = `${d}/${name}`;
    try {
      if (statSync(p).isFile()) { accessSync(p, constants.X_OK); return p; }
    } catch { /* siguiente */ }
  }
  return null;
}
