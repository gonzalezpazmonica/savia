// Coincidencia de URLs contra la lista cerrada de una receta. Estricta a
// propósito: mismo origen exacto, ruta y consulta completas, sin prefijos.
//
// Un patrón es relativo al origen de la receta (`/tareas?pagina=*`) o absoluto
// con su propio origen exacto (`https://cdn.example/app/*.js`). Los absolutos
// existen para los clientes reales, que cargan scripts o leen datos de otro
// origen; el cortafuegos nunca deja NAVEGAR a otro origen (decision.ts).

import type { PatronUrl } from "./tipos.ts";

// Un segmento comodín (uno o más caracteres) no cruza / ? & = # ni su forma
// codificada (%2F, %3F, %26, %3D, %23) ni la barra invertida (%5C): hay
// servidores que las decodifican. Tampoco el propio `%` codificado (%25):
// `%252F` es `/` tras dos decodificaciones. Los patrones de login son detección
// (más ancho = más seguro) y sí los admiten: `/login?vuelta=%2Ftareas`.
//
// L12: la coincidencia es un autómata sin retroceso, O(ruta × patrón). La RegExp
// equivalente (`(?:[^/?&=#%]|%(?!…))+` por comodín) retrocedía de forma
// polinómica con varios comodines en un segmento: 10 comodines, ruta de 40
// caracteres, 2,6 s.
const SEPARADORES = new Set(["/", "?", "&", "=", "#"]);
const PROHIBIDOS_PCT = new Set(["2F", "3F", "26", "3D", "23", "5C", "25"]);
const ABSOLUTO = /^(https?|wss?):\/\/([^/?#*{}@]+)(\/.*)$/;
const SOLO_ORIGEN = /^(https?):\/\/([^/?#*{}@]+)$/;

/** Lo que devuelve compilarPatron: solo `test`, como la RegExp a la que sustituye. */
export interface Coincidor {
  test(ruta: string): boolean;
}

const COMODIN = null;
type Token = string | typeof COMODIN;

function unidadComodin(ruta: string, i: number, login: boolean): boolean {
  const c = ruta[i];
  if (SEPARADORES.has(c)) return false;
  if (login || c !== "%") return true;
  return !PROHIBIDOS_PCT.has(ruta.slice(i + 1, i + 3).toUpperCase());
}

export function compilarPatron(patron: PatronUrl, login = false): Coincidor {
  const ruta = esAbsoluto(patron) ? partirAbsoluto(patron).ruta : patron;
  if (!ruta.startsWith("/")) throw new Error(`patrón sin barra inicial: ${patron}`);
  if (ruta.includes("**")) throw new Error(`patrón con **: ${patron}`);
  if (ruta.includes("#")) throw new Error(`patrón con fragmento: ${patron}`);
  // Cada carácter del patrón es literal salvo `*`: nada que escapar.
  const tokens: Token[] = [];
  ruta.split("*").forEach((parte, i) => {
    if (i > 0) tokens.push(COMODIN);
    for (const c of parte) tokens.push(c);
  });
  return { test: (texto: string) => casaTokens(tokens, texto, login) };
}

/** Simulación del autómata: `antes[j]` = listo para el token j; `dentro[j]` = en
 *  el comodín j con al menos un carácter consumido (puede seguir o cerrarse). */
function casaTokens(tokens: Token[], texto: string, login: boolean): boolean {
  const m = tokens.length;
  let antes = new Uint8Array(m + 1);
  let dentro = new Uint8Array(m);
  antes[0] = 1;
  const cerrar = (): void => {
    for (let j = 0; j < m; j++) if (dentro[j]) antes[j + 1] = 1;
  };
  let i = 0;
  for (const c of texto) {
    const sigAntes = new Uint8Array(m + 1);
    const sigDentro = new Uint8Array(m);
    let vivo = false;
    for (let j = 0; j < m; j++) {
      const t = tokens[j];
      if (t === COMODIN) {
        if ((antes[j] || dentro[j]) && unidadComodin(texto, i, login)) { sigDentro[j] = 1; vivo = true; }
      } else if (antes[j] && t === c) { sigAntes[j + 1] = 1; vivo = true; }
    }
    if (!vivo) return false;
    antes = sigAntes;
    dentro = sigDentro;
    cerrar();
    i += c.length;
  }
  return antes[m] === 1;
}

export function esAbsoluto(patron: PatronUrl): boolean {
  return /^[a-z]+:\/\//i.test(patron);
}

/** Origen y ruta de un patrón absoluto. El origen no admite comodines ni credenciales. */
export function partirAbsoluto(patron: PatronUrl): { origen: string; ruta: string } {
  const m = ABSOLUTO.exec(patron);
  if (!m) throw new Error(`patrón absoluto inválido: ${patron}`);
  const u = new URL(`${m[1]}://${m[2]}/`);
  if (u.username || u.password) throw new Error(`patrón absoluto con credenciales: ${patron}`);
  return { origen: u.origin, ruta: m[3] };
}

/** `https://login.example` (sin ruta): todo ese origen delata un inicio de sesión. */
export function esOrigenLogin(patron: PatronUrl): boolean {
  return SOLO_ORIGEN.test(patron);
}

/** Ruta + consulta serializadas por WHATWG URL, sin fragmento. */
export function rutaDe(url: URL): string {
  return url.pathname + url.search;
}

export function mismoOrigen(url: URL, origen: string): boolean {
  if (url.username || url.password) return false;
  return url.origin === new URL(origen).origin;
}

/** ¿Casa `url` con algún patrón de `patrones` bajo `origen`? `prefijo` solo lo
 *  usa el mutante del banco (coincidencia por prefijo, el error típico). */
export function casa(url: string, origen: string, patrones: PatronUrl[], prefijo = false, login = false): boolean {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    return false;
  }
  if (prefijo) {
    // Mutante: compara solo el pathname y por prefijo; ignora la consulta.
    return u.host === new URL(origen).host &&
      patrones.some((p) => !esAbsoluto(p) && u.pathname.startsWith(p.split("?")[0].replace(/\*.*$/, "")));
  }
  if (u.username || u.password) return false;
  const ruta = rutaDe(u);
  return patrones.some((p) => {
    if (esAbsoluto(p)) {
      let a: { origen: string; ruta: string };
      try { a = partirAbsoluto(p); } catch { return false; }
      return u.origin === a.origen && compilarPatron(p, login).test(ruta);
    }
    return mismoOrigen(u, origen) && compilarPatron(p, login).test(ruta);
  });
}

/** ¿Es `url` una página de inicio de sesión? Patrones relativos estrictos u
 *  orígenes enteros de login federado (SSO). `sinExterno` solo para el mutante. */
export function casaLogin(url: string, origen: string, login: PatronUrl[], prefijo = false, sinExterno = false): boolean {
  const relativos = login.filter((p) => !esOrigenLogin(p));
  if (casa(url, origen, relativos, prefijo, true)) return true;
  if (sinExterno) return false;
  let u: URL;
  try { u = new URL(url); } catch { return false; }
  return login.filter(esOrigenLogin).some((p) => new URL(p).origin === u.origin);
}

/** Origen WebSocket equivalente al origen HTTP de la receta. */
export function origenWs(origen: string): string {
  const u = new URL(origen);
  return u.origin.replace(/^http/, "ws");
}
