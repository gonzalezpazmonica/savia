# RegExp dinámicos en los plugins de OpenCode: origen del patrón (L12)

Lista base: `tests/baselines/lint-regexp-dinamico.tsv` (lint #1708, `scripts/lint-regexp-dinamico.sh`).
Lección L12: un regex alimentado con entrada controlada lanza SyntaxError o tarda de forma superlineal.
Regla: test con tiempo acotado (menos de 100 ms), tope de tamaño y fallo cerrado.

## Entradas con patrón que puede venir de fuera

### `.opencode/plugins/guards/sycophancy-guard.ts`: `new RegExp(pattern, "i")`

- **Origen:** `scripts/anti-adulation/regex-patterns.json`, clave `obvious`. Es un fichero del repo sin
  protección: cualquier Edit o Write lo cambia. El texto contra el que se prueba es la salida de una
  herramienta, recortada a 200 caracteres.
- **Fallo 1 (permitir):** con un patrón inválido (`[`), `loadObviousPatterns()` lanzaba en el nivel del módulo.
  `savia-foundation.ts` importa el guard, así que caía el plugin entero y, con él, todos los guards
  previos a la herramienta.
- **Fallo 2 (tiempo):** `^(a+)+$` contra 28 «a» y un «!» tardó 1 239 ms.
- **Veredicto: ARREGLADO.**
  - La carga ya no lanza al importar. El error se guarda, y `sycophancyGuard` y `detectSycophancy` lanzan
    en cada llamada (fallo cerrado; `off` sigue desactivando el guard).
  - Tope de 512 caracteres por patrón y de 200 patrones.
  - Se rechazan los cuantificadores ilimitados sobre un grupo que ya los contiene (`isUnsafePattern`).
- **Límite conocido:** la heurística no detecta alternancias solapadas (`(a|a)*`). El recorte a 200 caracteres
  acota el resto.
- **Sigue en la lista base:** son patrones por diseño y no se pueden escapar. La llamada está protegida
  con try/catch, el tope y el rechazo de anidados.
- **Test:** `.opencode/plugins/__tests__/sycophancy-guard-redos.test.ts`.
  - Antes: 1 pass, 11 fail (`Invalid canonical anti-adulation regex …` al importar; 1 239 ms).
  - Después: 12 pass, en 25 ms.

### `scripts/opencode-plugin/savia-gates/lib/shell-bridge.ts`: `new RegExp(matcherExpression(matcher), "is")`

- **Origen:** el campo `matcher` de cada hook en `.claude/settings.json`, que lee `loadHookMap`. Se prueba contra
  la orden que escribe el modelo (`Tool(cmd)`, `Tool:cmd`, `Tool cmd`).
- **Fallo 1 (permitir):** ante un SyntaxError (`Bash(git push*`), `matcherApplies` devolvía false y el hook
  de PreToolUse no corría. La versión de Python (`scripts/dual-cli/hooks.py:55,104`) niega con `INVALID_MATCHER`.
- **Fallo 2 (tiempo):** `Bash(*a*a*a*a*a*a*b)` se traducía a `Bash\(.*a.*a….*b\)`. Con una orden de 60 «a»
  tardaba 1,2 s; con 100, 52 s; con 3 000, más de 120 s (cortado).
- **Veredicto: ARREGLADO.**
  - `runHooksForEvent` bloquea con `INVALID_MATCHER` si el matcher no es una cadena, mide más de
    512 caracteres, tiene cuantificadores anidados o no compila. `matcherApplies` devuelve true en ese caso.
  - Las alternativas de comodines ya no pasan por RegExp: `Tool(glob)` y, desde la revisión r1 (P1-1), también
    las que solo tienen literales, `*`, `.` y `.*` (`Bash *a*b`, `mcp__.*`, `*.cs`). `piecesIn` busca las piezas
    de longitud fija en orden, en tiempo lineal en la orden y con la misma semántica (sin anclar, sin distinguir
    mayúsculas, multilínea).
  - El resto de alternativas siguen siendo expresiones regulares de la configuración (semántica de Claude Code),
    con un único cuantificador ilimitado por alternativa (más: `INVALID_MATCHER`) y evaluadas solo sobre
    candidatos de hasta 4 096 caracteres (más largo: el hook aplica, fallo cerrado). Hoy ningún matcher real
    toma esta vía.
- **Revisión r1, P1-1:** la primera versión solo cubría `Tool(glob)`. `Bash *a*a*a*a*a*a*b` (forma `Tool cmd`)
  tardaba 34,7 s con 100 «a», `Bash .*a.*…*b` 38,2 s, y el matcher real de FileChanged `*.cs|*.py|…`
  5,1 s con 20 000 caracteres de carga útil (cuadrático). Ahora, menos de 100 ms los tres.
- **Comprobaciones:**
  - Los matchers reales de `.claude/settings.json` siguen siendo válidos: 60 claves `matcher`, 58 no vacías,
    27 valores distintos no vacíos, ninguno inválido con `isInvalidMatcher` (recorrido de `hooks.*[].matcher`).
    La cifra «78» de la primera versión no era reproducible (r1 P2-1).
  - El test de paridad cubre 15 casos de `matcher_expression` y 12 más de las alternativas sin paréntesis.
  - `nested-quantifier-parity.test.ts` fija que `hasNestedQuantifier` e `isUnsafePattern` (sycophancy-guard)
    dicen lo mismo en 17 casos (r1 P2-3): los dos paquetes no comparten código en tiempo de ejecución.
- **Sigue en la lista base:** la línea es la misma y solo compila las alternativas que no son de comodines.
  Son expresiones regulares de configuración por diseño.
- **Test:** `scripts/opencode-plugin/savia-gates/__tests__/matcher-redos.test.ts`.
  - Antes: 16 pass, 5 fail (722 ms en el caso de 50 caracteres).
  - Después: 21 pass, en 16 ms.
  - r1, antes: 34 pass, 5 fail (34,7 s, 38,2 s y 5,1 s). Después: 39 pass.

## Entradas construidas solo con constantes (sin cambios)

| Fichero | Línea de la lista base | Por qué es constante |
|---|---|---|
| `.opencode/plugins/guards/block-proposal-as-source.ts` | `new RegExp(pattern.source, pattern.flags)` (l. 53) | Clona cada elemento de `IMPORT_PATTERNS`, una lista de literales regex en las l. 24-30, para reiniciar `lastIndex`. La entrada externa (el contenido escrito) solo es el texto analizado. Los cinco patrones tienen la forma `clave:\s*["']?([^\s"']+)["']?`, sin cuantificadores anidados. **Sin cambios, como pide el encargo.** Se podría sacar de la lista base con `content.matchAll(pattern)`, que clona el regex internamente. |
| `.opencode/plugins/guards/block-force-push.ts` | `rx = (body) => new RegExp(GIT_AT + body, "im")` (l. 47) | `GIT_AT` (l. 38-42) se compone de `S`, `NUM`, `WRAPPERS`, `POSITIONAL`, `PREFIX_WORD`, `WRAPPER`, `SU` y `SSH` (l. 26-37), todos `String.raw` literales. Los `body` de las llamadas `rx(…)` (l. 49, 54, 71, 75, 79) son literales o `PUSH_MAIN` (l. 67, literal). |
| idem | `PUSH_MENTIONS_MAIN = new RegExp(` (l. 60) | Solo `String.raw` con `S`, `WS` (l. 46) y `END` (l. 44). |
| idem | `rx: new RegExp(String.raw\`git${S}+push…\`)` (l. 88, 92, 96) | Solo interpola `S` (l. 26). |
| `.opencode/plugins/guards/block-infra-destructive.ts` | `new RegExp(\`\\bterraform\\s+apply\\b.*${ENV_TOKEN}\`, "i")` (l. 20) | `ENV_TOKEN` es un literal en la l. 12. |
| `.opencode/plugins/lib/leakage-patterns.ts` | `localCfgRx`, `outDateRx`, `privMemRx`, `auditScoreRx`, `debtScoreRx`, `humanMapsRx`, `projRefRx` (l. 15-39) | `part` es la identidad (`const part = (s: string) => s`, l. 13) y solo recibe literales. `PROJ` es `part("pro") + part("jects")` (l. 38). |

## Lint

- Con la lista base actual: `RegExp dinámicos: 29 (en lista base: 29, nuevos: 0)`, rc 0.
- Con la lista base sin las tres entradas del encargo: `nuevos: 3`, rc 1. Las tres siguen apareciendo:
  - `block-proposal-as-source.ts:53` es una constante que el encargo pide no tocar.
  - `sycophancy-guard.ts:91` y `shell-bridge.ts:307` compilan expresiones regulares de configuración por diseño:
    no hay nada que escapar. Ahora están protegidas con tope, rechazo de anidados y fallo cerrado.
  - El lint no tiene un mecanismo de excepción, así que estas entradas deben quedarse en la lista base
    con este veredicto. La poda la decide la orquestadora.

## Pendiente

- Pieza de autoridad (guards): falta la mitad de Codex del TDD cruzado.
- `savia-foundation.ts:runAfterGuards` se traga las excepciones de los after-guards. Por eso, el modo `block`
  de sycophancy-guard y su fallo cerrado no bloquean nada en OpenCode: solo dejan de decir «limpio».
  Este hallazgo queda fuera de este encargo. La revisión r1 (P2-2) lo confirma; queda para una tarea aparte.
