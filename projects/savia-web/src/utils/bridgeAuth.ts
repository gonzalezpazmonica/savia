// SE-528 (lado web del S2). Credenciales solo por cabecera Authorization o por
// la sesión opaca del puente (cookie HttpOnly que esta página no puede leer).

export type SessionMode = 'cookie' | 'memory' | ''

// Mismos nombres que rechaza el puente en la cadena de consulta.
const CREDENTIAL_KEYS = new Set([
  'token', 'access_token', 'auth_token', 'auth', 'bearer',
  'authorization', 'api_key', 'apikey', 'sid', 'savia_bridge_sid',
])

export const LEGACY_LINK_REASON = 'credential_channel_not_supported'

export function authHeaders(token: string): Record<string, string> {
  return token ? { Authorization: `Bearer ${token}` } : {}
}

/**
 * Opciones de fetch al puente: cabecera si hay token y el transporte lo
 * permite (fallo cerrado: http remoto o URL ilegible no llevan el bearer), y
 * cookie de sesión.
 */
export function bridgeInit(token: string, serverUrl: string, init: RequestInit = {}): RequestInit {
  const bearer = isTransportAllowed(serverUrl) ? authHeaders(token) : {}
  return {
    ...init,
    credentials: 'include',
    headers: { ...(init.headers as Record<string, string> || {}), ...bearer },
  }
}

export function hasLegacyCredentialInUrl(search: string): boolean {
  if (!search) return false
  for (const key of new URLSearchParams(search).keys()) {
    if (CREDENTIAL_KEYS.has(key.trim().toLowerCase())) return true
  }
  return false
}

/** Quita de la barra de direcciones las credenciales de un enlace antiguo. */
export function stripLegacyCredentialFromUrl(): boolean {
  const { pathname, search, hash } = window.location
  if (!hasLegacyCredentialInUrl(search)) return false
  const params = new URLSearchParams(search)
  for (const key of [...params.keys()]) {
    if (CREDENTIAL_KEYS.has(key.trim().toLowerCase())) params.delete(key)
  }
  const q = params.toString()
  window.history.replaceState(window.history.state, '', `${pathname}${q ? `?${q}` : ''}${hash}`)
  return true
}

const LOOPBACK_V4 = /^127(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}$/

/**
 * Transporte permitido para enviar credenciales al puente: https siempre;
 * http solo en loopback (127.0.0.0/8, ::1, localhost). Cualquier otra cosa,
 * incluida una URL que no se pueda interpretar, se rechaza (fallo cerrado).
 */
export function isTransportAllowed(serverUrl: string): boolean {
  let u: URL
  try { u = new URL(serverUrl) } catch { return false }
  if (u.protocol === 'https:') return true
  if (u.protocol !== 'http:') return false
  const host = u.hostname.toLowerCase()
  return host === 'localhost' || host === '[::1]' || LOOPBACK_V4.test(host)
}

/**
 * True si la página y el puente son https y del mismo host. La cookie del
 * puente es SameSite=Strict: entre sitios distintos el navegador no la envía.
 * Sin lista de sufijos públicos se exige el mismo nombre (conservador).
 */
export function sameSiteHttps(serverUrl: string, pageHref: string): boolean {
  try {
    const a = new URL(serverUrl)
    const b = new URL(pageHref)
    return a.protocol === 'https:' && b.protocol === 'https:'
      && a.hostname.toLowerCase() === b.hostname.toLowerCase()
  } catch { return false }
}

/**
 * Modo de sesión tras POST /auth/login. Cookie solo si el puente la emitió Y
 * la página es del mismo sitio; si no, el token vive en la memoria de la pestaña.
 */
export function sessionModeFromLogin(body: unknown, serverUrl: string,
                                     pageHref: string = window.location.href): SessionMode {
  const session = (body as { session?: string } | null)?.session
  return session === 'cookie' && sameSiteHttps(serverUrl, pageHref) ? 'cookie' : 'memory'
}
