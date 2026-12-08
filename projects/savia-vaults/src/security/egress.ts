// SE-436 §5 (D30-4): N3, N4 y N4b nunca salen a un proveedor de nube, tampoco por las tools MCP `vault_*`.
// El servidor no sabe qué modelo lee lo que devuelve: solo un modelo local declarado (`SAVIA_VAULTS_CLIENT=local`,
// valor exacto) puede leer N3+. Cualquier otro valor, o ninguno, es nube: falla cerrado.
import type { Confidentiality } from '../rag/types.js';

export const CLIENT_ENV = 'SAVIA_VAULTS_CLIENT';

export const LEVEL_NOT_ALLOWED = 'LEVEL_NOT_ALLOWED';

/** Tools que no devuelven contenido de notas (solo metadatos del índice): no cuentan como salida de contenido. */
const METADATA_TOOLS = new Set(['vault_rag_status']);

export function isLocalClient(env: NodeJS.ProcessEnv = process.env): boolean {
  return env[CLIENT_ENV] === 'local';
}

/** Nivel que no sale a la nube. Un nivel desconocido o ausente no se trata aquí (lo decide SE-481). */
export function cloudBlocked(level: Confidentiality | string | undefined): boolean {
  const l = String(level ?? '').trim().toUpperCase();
  return l === 'N3' || l === 'N4' || l === 'N4B';
}

/** Motivo de denegación si una lectura de `dome` (nivel `level`) devolvería contenido N3+ a un cliente de nube. */
export function cloudEgressDenial(dome: string, level: Confidentiality | string | undefined, tool: string | undefined,
  env: NodeJS.ProcessEnv = process.env): string | undefined {
  if (isLocalClient(env) || !cloudBlocked(level) || (tool && METADATA_TOOLS.has(tool))) return undefined;
  return `${LEVEL_NOT_ALLOWED}: la cúpula «${dome}» es ${String(level).trim().toUpperCase()} y su contenido no sale a un `
    + `proveedor de nube. Solo la lee un modelo local (${CLIENT_ENV}=local)`;
}
