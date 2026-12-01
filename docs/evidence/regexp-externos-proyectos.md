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
  - Se rechaza el esquema entero si el patrón no es una cadena, si supera 256 caracteres, si tiene un grupo cuantificado sin cota (`+`, `*`, `{`) que contiene otro cuantificador o una alternancia, si es ambiguo en secuencia (ver abajo) o si no compila. El detector vive en `src/schema/pattern-safety.ts`; `registry.ts` lo reexporta.
  - Secuencias (revisión r2 P1-1): el patrón se lee como árbol y cada rama de la alternancia superior se mira por separado. Dos elementos variables que pueden consumir el mismo carácter forman una tirada salvo que entre ellos haya un literal obligatorio que el primero no admita. Un literal solo es obligatorio fuera de grupos opcionales, alternancias y aserciones; `\x..`, `\u....` y `\c.` cuentan como un solo carácter. Una tirada se rechaza si alguno de sus elementos no tiene cota, o si el producto de sus longitudes y alternativas pasa de 256 (`a{0,999}a{0,999}`, `a?` ×9, `(a|a)` ×9). También se rechazan las retrorreferencias que solapan y todo grupo cuantificado más de una vez con contenido variable, incluido `?` (`(a?a)*`, `(a?){25}`).
  - Lista permitida (revisión r3 P1-1 y r4): el analizador solo acepta lo que modela con exactitud, por unidades UTF-16 como la RegExp sin bandera `u`. Cualquier unidad sustituta (D800-DFFF), literal (`[😀]`, `(?:😀)`) o escapada (`\uD83D`), y `\u{…}`, rechazan el esquema; también los escapes alfanuméricos que no conoce (`\p{L}`, `\e`, `[\q]`), `\x`/`\u`/`\c` mal formados, prefijos de grupo raros, un cuantificador sin átomo y las clases o grupos sin cerrar. Los conjuntos de caracteres son intervalos exactos: el solapamiento entre clases ya no se decide probando una muestra (la muestra no tenía sustitutos, y por eso `[😀]+[😀]+…` pasaba), y un rango con extremo escapado (`[!-\]]`) se lee como rango. Las aserciones solo se aceptan con contenido de longitud fija (`(?!-)`, `(?=px)`); las variables rechazan.
  - Un esquema rechazado no aparece en `listTypes`. `validate` devuelve `Schema rejected: …` y el motivo queda en `loadErrors()`. Los YAML ilegibles también van a `loadErrors()`; antes los descartaba otro catch vacío.
  - Los valores de más de 1024 caracteres dan error sin evaluar el patrón.
- **Límite honesto:** el detector es una heurística conservadora y no una prueba (L11).
  - Rechaza patrones benignos: `(a{2})+`, `^(a+)b+$`, `^(\d+)-(\d+)$` (lo que sigue abierto al salir de un grupo cuenta como «admite cualquier carácter»), `^\S+\s\S+$` (solo un literal separa, una clase no), `(\w+)x\1` y `^(a|ab)(c|bcd)(d*)$`. Falla cerrado, con error explícito.
  - La revisión r2 (P1-1) midió con el detector de r1 patrones aceptados de menos de 60 caracteres que tardaban de 0,7 s a 171 s: `a*(@)?` ×7 (4,3 s), `a*(?:@)?` ×6 (8,2 s), `a*(@|)` ×8 (171 s), `a*(?!@)` ×6, `a*\x40?` y `^a{0,999}` ×4 (8,5 s). Todos se rechazan ahora, con `(a?a)*`, `(a?){25}a{25}` y `(a|a)` ×22, que medí aceptados con el detector de r1.
  - La revisión r3 (P1-1) midió aceptado `^[😀]+` ×7 `x$`: 8,3 s con 81 unidades. En r4 apareció además, sin que ninguna revisora la citara, `^[!-\]]+A` ×7 `x$` (rango con extremo escapado leído como tres literales): 752 ms con 37 caracteres. El fuzz de r4 encontró `(?=a)?-+(?![ab]*?-+\x40)$` (aserción variable, O(n³)): 5,9 s con 1024 unidades. Los tres se rechazan ahora.
  - Revisión r1 de la segunda cadena (cabeza 135e29793): el «Límite honesto» de r4 era falso, porque quedaban fuera esperas de segundos. Medidos aceptados por el detector de r4, extremo a extremo por `SchemaRegistry`:
    - P1-1: `{…}` de más de 32 caracteres leído como literales (su `{` hacía de separador). `^` + `a{` + 31 ceros + `,}` ×7 + `b$` (248 caracteres): 4826 ms con `"a"×40+"!"`. `a{0,` + 31 ceros + `999}` ×4: 2003 ms con 151 unidades.
    - P1-2: un grupo fijo repetible quedaba abierto solo con su último carácter. `^(?:ab)+` ×6 `x$`: 1520 ms con 121 unidades y 37 s con 201; ×8, más de 90 s con 121; `(?:ab)+` ×3 sin anclar, 8,2 s con 601.
    - Hallado en esta ronda, misma causa: un grupo opcional también quedaba abierto solo por su borde. `^(?:ab)?` ×30 `x$`: 78 s con 31 unidades; ×24, 1,9 s con 25.
    - Arreglo: el cuantificador `{…}` se lee sin tope de longitud; todo `{` seguido de dígito que no sea cuantificador, y toda cota de más de 10⁹, rechazan. Un grupo con `max > 1` queda abierto con todo lo que puede consumir; uno opcional añade una entrada de «salto» con su firstSet, que choca con cualquier grupo y con todo átomo variable que admita todo lo obligatorio del grupo. Así `^(?:https?://)?[^/]+$` sigue aceptado, porque `[^/]+` no puede absorber las `/`. Todos los casos anteriores se rechazan ahora. Falsos positivos nuevos, que fallan cerrado: `(?:ab)+a+`, `a{1x}`.
  - Lo que queda fuera es O(n²): un cuantificador sin cota sin anclar, seguido de una cola acotada. Medido en r4 con valores de 1024 unidades (el tope), como el mínimo de 9 repeticiones del peor valor, con la máquina cargada (carga media 38 en 12 núcleos; sin carga, unas 2,5 veces menos):
    - `a+x$`: 2,6 ms (en r2, sin carga, `a+b` daba 1,1 ms).
    - `[^]a{1,}(?<n>b?){2}x$`, el más lento del fuzz: 29 ms; 108 ms con 2048 unidades (×4 al doblar: cuadrático).
    - `(?<n>.{2}é?\x40{1,})?[!-\]]{2}\x40{2}$`: 9,5 ms.
    - Una sola ejecución con la máquina cargada llegó a 166 ms para el primero y el fuzz registró un pico aislado de 537 ms. Son ruido de planificación, pero son el peor caso por llamada que vi.
  - Remedido en r1c2 (carga media 30 en 12 núcleos, 1024 unidades, mínimo de 9): `a+x$` 2,4 ms; `[^]a{1,}(?<n>b?){2}x$` 27 ms; `(?:ab)+x$` 0,7 ms.
  - Fuzz de r1c2: el de r4 no generaba cuantificadores largos ni tiradas de grupos de varios caracteres, ni valores que repitieran su contenido, y por eso no vio P1-1 ni P1-2. Ahora genera las tres cosas. Con el detector nuevo, 100 000 patrones (semilla 1, 101 s): 87 729 compilan y el detector acepta 12 719. El peor tiempo de una sola ejecución fue 181 ms con la máquina cargada; remedidos los cuatro más lentos como el mínimo de 9 con 1024 unidades, ninguno pasa de 8,1 ms (`@{1,}\-{0,` + ceros + `999}\s{0,3}!$`). Un patrón que 135e29793 rechazaba se acepta ahora: `^[ab]{` + ceros + `1}@{0,15}(?<n>\s){0,` + ceros + `999}丂+@{0,999}$`. El detector anterior leía sus cuantificadores largos como literales; ahora se leen como lo que son, el `丂+` obligatorio separa, y el peor valor tarda menos de 0,1 ms. Con el detector de r4 en su sitio, 3000 patrones (semilla 7) bastan para ver P1-1: 5,6 s con `[\x21-\x5d]{0,999}[\x21-\x5d]{0,` + 31 ceros + `999}…`.
  - Fuzz diferencial de r4 (`projects/savia-vaults/scripts/fuzz-pattern-safety.ts`, semilla 1): 200 000 patrones aleatorios de hasta 9 piezas con caracteres fuera del BMP (`😀`, `😁`), CJK, `é`, escapes `\x..`, `\u....`, `\uD83D`, `\u{1F600}`, `\c`, `\0`, clases con rangos de extremo escapado, grupos con nombre, aserciones, retrorreferencias y cotas. 179 132 compilan; 99 663 llevan sustitutos y se rechazan todos. El detector acepta 29 317, y ninguno de ellos lo rechazaba el detector de r3 (04445dc68): r4 no amplía aceptaciones. El fuzz de r2 (377 868 patrones válidos, peor 0,3 ms) no tenía caracteres fuera del BMP, rangos con extremo escapado ni aserciones variables, y por eso no vio estas vías. Es una muestra, no una prueba.
  - Los dos esquemas reales del repo (`^CRIT-[0-9]{3}$` y `^[^@]+@[^@]+$`) pasan.
- **La lista base del lint se mantiene:** la línea `const re = new RegExp(propDef.pattern);` se conserva tal cual, porque un patrón de esquema es dinámico por diseño. Ahora va validado.
- **Test:** `projects/savia-vaults/tests/unit/schema-registry-pattern.test.ts` y, para el detector, `tests/unit/pattern-safety.test.ts`.
  - Revisión r1: el test de secuencias contra el detector anterior da `Tests 1 failed | 6 passed (7)`; después, 11 de 11 entre los dos ficheros. Cuatro mutantes del detector (sin la regla de secuencia, sin el rechazo, sin el cierre por separador y con separador opcional) los matan estos tests.
  - Revisión r2: contra el detector de r1 (526431ba1), el test de los commits rojos (ab15b3080 y 0e91301a2) da `Tests 2 failed | 5 passed (7)` (secuencias con separador no obligatorio y ramas de la alternancia). Con el test tal como quedó en el arreglo (f997c7638, igual en 04445dc68) da `Tests 3 failed | 4 passed (7)`, como midió la revisión r3 (P2-1): el arreglo añadió `^[^@]+@+[^@]+$` a «sigue aceptando patrones habituales», que el detector de r1 rechazaba. Después, 7 de 7, y 14 de 14 con el test del registro. Diez mutantes (sin presupuesto, grupo opcional que separa, aserción que separa, sin escapes `\x`/`\u`, ramas superiores juntas, sin rechazo de anidado con `?`, alternancias sin peso, sin repeticiones de `{n}`, sin cierre por `@+`, y uno de cota alta) mueren todos: el de cota alta se retiró del código porque el presupuesto ya lo cubre.
  - Revisión r3 y r4: el test rojo (a4a7142fb) contra 04445dc68 da `Tests 3 failed | 7 passed (10)` (sustitutos, solapamiento exacto, construcciones no modeladas); el de aserciones variables (d0805e11d) contra 90081f876, `Tests 1 failed | 10 passed (11)`. Después, 11 de 11. Nueve mutantes del detector mueren todos: sin rechazo de sustitutos literales, sin rechazo de `\uD8xx`, `meet` por muestreo de 0-255, prefijo de grupo raro aceptado, escape desconocido aceptado dentro y fuera de clase, rango con extremo escapado leído como literales, sin rechazo de aserciones variables y clase negada sin complemento.
  - Revisión r1 de la segunda cadena: el test rojo (e62441ce7) contra 135e29793 da `Tests 3 failed | 18 passed (21)`; después, 21 de 21. Mutantes que mueren (los dos ficheros): tope de 32 con `{dígito` como literal (2 fallan), `{dígito` no cuantificador como literal (1), sin tope de cota (1), grupo repetible abierto solo por lastSet (2), sin entrada de salto (2), `need` ignorado (2) y `need` con `some` (2). Dos son equivalentes y se documentan, no se matan: `need` con los átomos opcionales y la conversión a ANY que conserva `need`. Si un átomo variable admite todo lo obligatorio del grupo, también admite su lastSet, y entonces la entrada principal (sin `need`) ya choca.
  - Falsos positivos nuevos de r4, que fallan cerrado: cualquier patrón con emoji u otro carácter fuera del BMP, `\p{…}` y `[\d-z]`.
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

- **savia-vaults** (`npx vitest run`): 149 ficheros; 1479 tests, de ellos 2 saltados (r4: 1474; r1c2 añade 2 tests del detector y 1 del registro). En r1c2, con carga media 30, falló por tiempo 1 (`mcp-registry-reload`), que aislado pasa 6 de 6. Con la máquina cargada (carga media de 30 a 40) fallan por tiempo tests e2e y de integración ajenos a la rama, distintos en cada ejecución: en r4, `mcp-registry-reload`, `auth/identity` y `rag/structure-index`; la revisión r1c2 vio `live-transports`, `mcp-registry-reload` y `a2a-users`. Repetidos aislados, pasan.
  - Durante la batería de Chrome fallaron dos e2e por tiempo (`mcp-files`, `mcp-registry-reload`). Aislados pasan, y sin carga también.
- **soul-continuity, raíz** (`npm test`): 826 tests; 825 pasan, 0 fallan y 1 se salta. El salto depende del entorno y no es de esta rama: la revisión r1, en otra copia, obtuvo 824 pasan y 2 saltados.
- **soul-continuity, web**: `test:unit` 154 de 154; `test:navegador` 11 de 11.
- **Lint L12:** 0 hallazgos nuevos. Queda un aviso: la entrada de `patrones.ts` en la lista base ya no casa. Debe borrarla quien lleve la lista base (#1755).
