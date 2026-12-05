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
// Se recorre por unidades UTF-16, como la RegExp sin bandera `u`.
const PCT = 0x25;
const PROHIBIDOS_PCT = new Set(["2F", "3F", "26", "3D", "23", "5C", "25"]);
const ABSOLUTO = /^(https?|wss?):\/\/([^/?#*{}@]+)(\/.*)$/;
const SOLO_ORIGEN = /^(https?):\/\/([^/?#*{}@]+)$/;

/** Lo que devuelve compilarPatron: solo `test`, como la RegExp a la que sustituye. */
export interface Coincidor {
  test(ruta: string): boolean;
}

/** Token: código UTF-16 de un carácter literal, o COMODIN. */
const COMODIN = -1;

function unidadComodin(ruta: string, i: number, c: number, login: boolean): boolean {
  if (c === 0x2f || c === 0x3f || c === 0x26 || c === 0x3d || c === 0x23) return false; // / ? & = #
  if (login || c !== PCT) return true;
  return !PROHIBIDOS_PCT.has(ruta.slice(i + 1, i + 3).toUpperCase());
}

export function compilarPatron(patron: PatronUrl, login = false): Coincidor {
  const ruta = esAbsoluto(patron) ? partirAbsoluto(patron).ruta : patron;
  if (!ruta.startsWith("/")) throw new Error(`patrón sin barra inicial: ${patron}`);
  if (ruta.includes("**")) throw new Error(`patrón con **: ${patron}`);
  if (ruta.includes("#")) throw new Error(`patrón con fragmento: ${patron}`);
  // Cada carácter del patrón es literal salvo `*`: nada que escapar.
  const tokens: number[] = [];
  ruta.split("*").forEach((parte, i) => {
    if (i > 0) tokens.push(COMODIN);
    for (let k = 0; k < parte.length; k++) tokens.push(parte.charCodeAt(k));
  });
  return { test: (texto: string) => casaTokens(tokens, texto, login) };
}

/** Simulación del autómata con la lista de estados activos. Estado 2j: listo
 *  para el token j; 2j+1: dentro del comodín j con al menos un carácter consumido
 *  (puede seguir o cerrarse, y cerrarlo activa 2(j+1)). Coste O(texto × activos). */
function casaTokens(tokens: number[], texto: string, login: boolean): boolean {
  const m = tokens.length;
  const sello = new Int32Array(2 * m + 2); // generación en la que se añadió cada estado
  let actual = new Int32Array(2 * m + 2);
  let siguiente = new Int32Array(2 * m + 2);
  let nActual = 1;
  actual[0] = 0;
  for (let i = 0, gen = 1; i < texto.length; i++, gen++) {
    const c = texto.charCodeAt(i);
    let n = 0;
    let unidad = -1; // -1 sin calcular; 0/1 una vez calculada para esta posición
    for (let k = 0; k < nActual; k++) {
      const e = actual[k];
      const j = e >> 1;
      if (j === m) continue; // patrón completo y aún queda texto
      const t = tokens[j];
      if ((e & 1) === 0 && t !== COMODIN) {
        const d = 2 * (j + 1);
        if (t === c && sello[d] !== gen) { sello[d] = gen; siguiente[n++] = d; }
        continue;
      }
      if (unidad < 0) unidad = unidadComodin(texto, i, c, login) ? 1 : 0;
      if (unidad === 0) continue;
      const w = 2 * j + 1;
      if (sello[w] !== gen) { sello[w] = gen; siguiente[n++] = w; }
      const d = 2 * (j + 1);
      if (sello[d] !== gen) { sello[d] = gen; siguiente[n++] = d; }
    }
    if (n === 0) return false;
    const tmp = actual; actual = siguiente; siguiente = tmp;
    nActual = n;
  }
  for (let k = 0; k < nActual; k++) if (actual[k] === 2 * m) return true;
  return false;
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
