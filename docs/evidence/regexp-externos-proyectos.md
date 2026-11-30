# RegExp dinámicos en projects/: veredicto por entrada (L10, L12)

> Lista base del lint `scripts/lint-regexp-dinamico.sh` (#1708), entradas de `projects/`. Fecha: 2026-11-30.
> Veredictos: **constante** (el patrón solo puede salir del propio código), **escapado** (la parte externa pasa por un escape completo), **real** (el patrón o la entrada pueden venir de fuera y había fallo).

| Fichero | Llamada | Veredicto | Arreglo |
|---|---|---|---|
| `savia-vaults/src/schema/registry.ts` | `new RegExp(propDef.pattern)` | **real** | Sí |
| `savia-vaults/src/compliance/transparency.ts` | `` `${field}:\\s*(.+)` `` | constante | No |
| `savia-vaults/src/search/identifiers.ts` | `` `(?<!…)${esc}(?!…)` `` | escapado | No |
| `savia-vaults/src/storage/note-level.ts` | `new RegExp(FORBIDDEN.source, 'gu')` | constante | No |
| `soul-continuity/src/api/schema.ts` | `new RegExp(s.pattern)` | constante | No |
| `soul-continuity/src/web/receta/patrones.ts` | `` `^${partes.join(…)}$` `` | **real** (ReDoS por los comodines; lo literal ya iba escapado) | Sí |
| `soul-continuity/src/adapters/oauth.ts` | `` `AADSTS(${ADMIN_CODES.join("|")})\\b` `` | constante | No |
| `soul-continuity/src/web/adaptador/grabacion.ts` (×2) | `` `(^|[^a-z])(${VERBOS})` ``, `` `^(${VERBOS})$` `` | constante | No |

## Trazas

- **transparency.ts**: `extractField` no se exporta. Sus cinco llamadas (líneas 124-125) pasan literales: `ai_system`, `ai_version`, `ai_timestamp`, `ai_signature` y `ai_reviewer`. El bloque analizado es contenido externo, pero eso es la entrada y no el patrón. `field:\s*(.+)` es lineal por cada inicio.
- **identifiers.ts**: `id.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')` escapa todos los metacaracteres de una RegExp sin la bandera `u`. El resto de la plantilla es literal.
- **note-level.ts**: `FORBIDDEN` es un literal regex del mismo módulo (línea 25). Solo se le cambian las banderas.
- **api/schema.ts**: `validar` solo se llama desde `src/api/server.ts` (8 llamadas), con `OPENAPI`. `OPENAPI` se lee de `src/contract/openapi.json`, que va versionado junto al código. Ningún esquema viaja en la petición: el cliente solo aporta el valor. Los 18 `pattern` del contrato están anclados, con clases cerradas y cuantificadores acotados (`{43}`, `{1,64}`…): son lineales sobre el valor.
- **oauth.ts**: `ADMIN_CODES` es un array literal de números (línea 125).
- **grabacion.ts**: `VERBOS` es una cadena literal (línea 30).

## Casos reales

### savia-vaults `schema/registry.ts` (L10 + L12)

- **Origen del patrón:** los YAML de `schemaDir` de la cúpula, es decir, contenido del vault y no del código. Llega por `SchemaRegistry`, desde `knowledge/query.ts` e `introspector.ts`.
- **Fallos:**
  1. La compilación iba en un `try` con el catch vacío: con un patrón inválido, la propiedad dejaba de validarse sin aviso. Era un fallo abierto (L10).
  2. Se recompilaba en cada `validate`.
  3. No había tope de longitud ni defensa contra `(a+)+$` (L12).
- **Arreglo:**
  - Cada patrón se compila una vez, en `loadAll`.
  - Se rechaza el esquema entero si el patrón no es una cadena, si supera 256 caracteres, si tiene un grupo cuantificado sin cota (`+`, `*`, `{`) que contiene otro cuantificador o una alternancia, si encadena dos cuantificadores sin cota (`*`, `+`, `{n,}`) sin un literal obligatorio entre ellos que el átomo del primero no admita (`^a*a*b$`, `^.*.*=$`, `^\d+\d+x$`), o si no compila. El detector vive en `src/schema/pattern-safety.ts`; `registry.ts` lo reexporta.
  - Un esquema rechazado no aparece en `listTypes`. `validate` devuelve `Schema rejected: …` y el motivo queda en `loadErrors()`. Los YAML ilegibles también van a `loadErrors()`; antes los descartaba otro catch vacío.
  - Los valores de más de 1024 caracteres dan error sin evaluar el patrón.
- **Límite honesto:** el detector es una heurística conservadora y no una prueba (L11).
  - Rechaza patrones benignos, como `(a{2})+` o `^a+|b+$`: falla cerrado, con error explícito. Toda clase, escape o grupo que no entiende cuenta como «admite cualquier carácter».
  - La revisión r1 (P1-1) midió con el detector anterior `^a*a*a*a*a*a*a*a*b$` y `"a"×40+"!"` en 3,9 s, y `^.*.*.*.*.*.*=$` con `"x"×100+"!"` en 11,1 s. Ambos se rechazan ahora, junto con `^\d+\d+…x$`, `^(a+)b+$` y `^[^@]+@?[^@]+$`.
  - Lo que queda fuera, medido con valores de 1024 caracteres (el tope): un único cuantificador sin cota sin anclar recorre O(n²) inicios. `[^@]+@[^@]+` sobre 1024 `x` tarda 0,9 ms; `a+b` sobre 1024 `a`, 1,1 ms; `(\w+)x\1`, 1,1 ms. No he medido retrocesos por alternancias solapadas fuera de un grupo cuantificado más allá de `^(a|ab)(c|bcd)(d*)$` (0,0 ms).
  - Los dos esquemas reales del repo (`^CRIT-[0-9]{3}$` y `^[^@]+@[^@]+$`) pasan.
- **La lista base del lint se mantiene:** la línea `const re = new RegExp(propDef.pattern);` se conserva tal cual, porque un patrón de esquema es dinámico por diseño. Ahora va validado.
- **Test:** `projects/savia-vaults/tests/unit/schema-registry-pattern.test.ts` y, para el detector, `tests/unit/pattern-safety.test.ts`.
  - Revisión r1: el test de secuencias contra el detector anterior da `Tests 1 failed | 6 passed (7)`; después, 11 de 11 entre los dos ficheros. Cuatro mutantes del detector (sin la regla de secuencia, sin el rechazo, sin el cierre por separador y con separador opcional) los matan estos tests.
  - Antes: `Tests 4 failed | 1 passed (5)`. Fallaban «patrón inválido», «tope de patrón», «cuantificador anidado» y «tope de valor»; con el código viejo, `listTypes` contenía `thing`.
  - Después: `Tests 5 passed (5)`.

### soul-continuity `web/receta/patrones.ts` (L12)

- **Origen:** el patrón viene de la receta (fichero JSON con plantilla de variables). La ruta contra la que casa es la URL que pide la página en el navegador, así que es externa y la controla el sitio. Pasa por `casa` y `casaLogin`, desde el cortafuegos (`cortafuegos.ts`, `decision.ts`), el ejecutor y la grabación.
- **Lo literal ya iba escapado:** `p.replace(/[.+?^${}()|[\]\\]/g, "\\$&")` tras partir por `*`. El fallo era el comodín: `(?:[^/?&=#%]|%(?!…))+` admite los caracteres del literal que lo sigue, y con k comodines en un segmento el retroceso crece como O(nᵏ).
- **Medición previa:** 10 comodines y una ruta de 40 caracteres tardaban 2,6 s (1,1 s en modo login); 6 comodines y 30 caracteres, 13 ms.
- **Arreglo:** `compilarPatron` devuelve un `Coincidor` (`{ test(ruta) }`) en vez de una `RegExp`. Simula un autómata sin retroceso en O(ruta × patrón) y conserva las mismas reglas:
  - el comodín no cruza `/ ? & = #`;
  - fuera de login prohíbe `%2F %3F %26 %3D %23 %5C %25` (sin distinguir mayúsculas);
  - todo carácter del patrón salvo `*` es literal.
  - Ya no hay `new RegExp` en el fichero: el lint avisa de que esa entrada de la lista base ya no casa.
- **Test:** `projects/soul-continuity/src/web/test/patrones-redos.test.ts`. Mide tiempos con 12 comodines (n = 40, 200 y 5000) y con una ruta de 100 000 caracteres, y fija la semántica: se probaron 14 aserciones con el código viejo y siguen verdes.
  - Antes: `not ok 1 - muchos comodines… duration_ms: 3112 error: 'n=40'`, `# pass 2 # fail 1`.
  - Después: `# pass 3 # fail 0`. `test/patrones.test.ts` sigue en verde.
- **Huella del banco web:** `bench/mapa-mutantes.ts` firma el código de `receta/`. La batería se regeneró con este código: `resultados/bateria-ninguno.json`, con 356 aprobadas y 0 fallidas. Los mutantes, en `resultados/mutantes.json`: 22 de 22 muertos. Huella del código: `33c5ae9fa7b37588`. Comprobable sin regenerar: `huellaCodigo()` de `bench/mapa-mutantes.ts` devuelve `33c5ae9fa7b37588` en la cabeza de la rama, la misma que llevan los dos JSON; la regeneración completa (batería y mutantes con Chrome) no se repitió en la ronda r1.
- **Rendimiento:** con una ruta de 100 000 caracteres, el autómata (lista de estados activos sobre `Int32Array`) tarda 4-5 ms. La primera versión, que reservaba memoria por carácter, tardaba 15-18 ms y pasaba de 100 ms con la suite en paralelo y Chrome cargado.

## Suites, al cierre y sin carga

- **savia-vaults** (`npx vitest run`): 148 ficheros; 1461 tests pasan y 2 se saltan.
  - Durante la batería de Chrome fallaron dos e2e por tiempo (`mcp-files`, `mcp-registry-reload`). Aislados pasan, y sin carga también.
- **soul-continuity, raíz** (`npm test`): 826 tests; 825 pasan, 0 fallan y 1 se salta. El salto depende del entorno y no es de esta rama: la revisión r1, en otra copia, obtuvo 824 pasan y 2 saltados.
- **soul-continuity, web**: `test:unit` 154 de 154; `test:navegador` 11 de 11.
- **Lint L12:** 0 hallazgos nuevos. Queda un aviso: la entrada de `patrones.ts` en la lista base ya no casa. Debe borrarla quien lleve la lista base (#1755).
