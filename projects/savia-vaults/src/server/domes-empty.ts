import type { AuthError } from '../auth/index.js';

/**
 * Caso 19 del diseño de vault_domes: si tras filtrar no queda ninguna cúpula pero el
 * registro tenía cúpulas activas, nunca se devuelve []. Devuelve el error a informar,
 * o undefined cuando [] es la respuesta verdadera (registro sin cúpulas activas).
 */
export function emptyDomesError(activeCount: number, denials: AuthError[]): Error | undefined {
  if (activeCount === 0) return undefined;
  const forbidden = denials.find((d) => d.code === 'forbidden');
  if (forbidden) return forbidden;
  return new Error('vault_domes: el registro de cúpulas cambió durante la llamada y no queda ninguna legible; reintenta');
}
