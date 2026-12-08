# Auditoría de mutación — PR #1650 (avisos de vault_write y how_to_proceed)

Fecha: 2026-12-01. SHA auditado: `2c49baec0` (fusión de #1650 en `origin/main`); rama de
auditoría derivada de `5c0dccea0`, donde los dos ficheros no han cambiado desde 2c49baec0.
Código bajo prueba: `projects/savia-vaults/src/server/write-warnings.ts` y
`projects/savia-vaults/src/server/how-to-proceed.ts`. Fuera de alcance: `src/server/mcp.ts`
(lo cubre #1714).

Suite de la PR (línea base, 30 tests, verde):
`tests/unit/server/write-warnings.test.ts`, `tests/unit/server/how-to-proceed.test.ts` y
`tests/e2e/write-warnings-how-to.test.ts`.
Suite nueva: `tests/unit/server/write-warnings.mutantes.test.ts` (11 tests, verde).

Método: 25 mutantes dirigidos a las líneas que añadió la PR. Cada uno es una sustitución de
texto exacta (una sola aparición, comprobada) aplicada a una copia del proyecto fuera del
worktree; `node_modules` enlazado. Cada mutante se corre con `npx vitest run` contra la suite de
la PR, contra la nueva sola y contra las dos juntas. Un mutante que hace fallar un test cuenta
como KILLED; un error que no es un test fallido cuenta como CRASHED, que no se suma a KILLED.
El código de producción no se ha tocado.

## Resultado

| Mutante | Qué rompe | Suite de la PR | Nueva sola | PR + nueva |
|---|---|---|---|---|
| W01 | tope de notas `>` → `>=` (500 notas exactas dejan de calcularse) | KILLED | survived | KILLED |
| W02 | sin tope MAX_NOTES (un subconjunto parece completo) | KILLED | survived | KILLED |
| W03 | sin filtro de nivel (se revela una nota superior a la cúpula) | KILLED | survived | KILLED |
| W04 | una nota ilegible relanza y tumba todos los avisos | **SURVIVED** | KILLED | KILLED |
| W05 | sin comprobación de plazo en el bucle de lectura | **SURVIVED** | KILLED | KILLED |
| W06 | `checkDeadline` nunca lanza | **SURVIVED** | KILLED | KILLED |
| W07 | nota escrita no legible → `[]` (falso verde) | KILLED | survived | KILLED |
| W08 | huérfana con `\|\|` en lugar de `&&` | KILLED | survived | KILLED |
| W09 | el autoenlace entra en `resolved` | SURVIVED | survived | EQUIVALENT |
| W10 | tope de vecinas `>` → `>=` (4 en vez de 5) | KILLED | survived | KILLED |
| W11 | las vecinas entrantes (backlinks) salen del orden | KILLED | survived | KILLED |
| W12 | sin filtro `status === 'open'` | SURVIVED | survived | EQUIVALENT |
| W13 | conflicto solo cuando la nota es `sourceA` | KILLED | survived | KILLED |
| W14 | un `title` en blanco del frontmatter tapa el H1 | **SURVIVED** | KILLED | KILLED |
| W15 | regex de H1 sin ancla `^` (`## Sub` cuenta como título) | **SURVIVED** | KILLED | KILLED |
| W16 | título sin quitar acentos | KILLED | survived | KILLED |
| W17 | sin carrera de tiempo (solo el plazo interno) | KILLED | CRASHED | KILLED |
| W18 | ignora `opts.timeoutMs` | KILLED | KILLED | KILLED |
| W19 | sin los plazos internos tras la carga (conflictos, comunidades) | **SURVIVED** | KILLED | KILLED |
| H01 | regex de extensión sin ancla `^` | **SURVIVED** | KILLED | KILLED |
| H02 | `IDEMPOTENCY_CONFLICT` pierde la frase de conflicto | **SURVIVED** | KILLED | KILLED |
| H03 | un código de `FilesError` sin frase recibe una inventada | **SURVIVED** | KILLED | KILLED |
| H04 | `RouteError` sin frase | **SURVIVED** | KILLED | KILLED |
| H05 | `QUARANTINED_PATH` sin frase | **SURVIVED** | KILLED | KILLED |
| H06 | regex de `POLICY_DENIED` sin ancla `^` | **SURVIVED** | KILLED | KILLED |

Puntuación sobre los 23 mutantes no equivalentes: antes 11/23 (48 %); después 23/23 (100 %).

Equivalentes:

- **W09**: `resolved` solo alimenta `ordered`, y el bucle de vecinas parte de
  `seen = {self.path}`, así que la propia nota se descarta igual. Sin efecto observable.
- **W12**: `detectConflicts` (`src/knowledge/conflicts.ts`) construye todos los conflictos con
  `status: 'open'`; solo `resolveConflict` produce `resolved` y aquí no se llama. El filtro hoy
  no puede excluir nada. Se mantiene por si la fuente cambia; no se le añade test porque
  necesitaría un doble de `detectConflicts`.

W17 con la suite nueva sola da CRASHED: sin la carrera, la promesa del temporizador se rechaza
sin que nadie la consuma y vitest lo informa como «Unhandled Error: timeout» con todos los tests
en verde. No cuenta como muerte; lo mata la suite de la PR (test del `list` que nunca vuelve).

## Qué no cubría la suite de la PR

- **Plazo (W05, W06, W19)**: el test de lecturas lentas espera 50 ms después de la respuesta, y
  en ese tiempo un cálculo sin plazo todavía no ha leído las 200 notas: `reads < 200` pasa aunque
  el cálculo siga en segundo plano. El test nuevo espera a que terminarían las 600 ms de lecturas.
  Ningún test llamaba a `computeWriteWarnings` con un plazo que venciera después de la carga.
- **Notas ilegibles (W04)**: la fuente de los tests nunca listaba una nota que luego no se pudiera
  leer, así que el `catch` que la descarta no se ejercitaba.
- **Título (W14, W15)**: no había caso de `title` en blanco ni de `##` como primera cabecera.
- **how_to_proceed (H01-H06)**: la suite fija las ramas principales con los lanzadores reales,
  pero no `IDEMPOTENCY_CONFLICT`, `RouteError`, `QUARANTINED_PATH`, el `undefined` de los códigos
  de `FilesError` sin frase ni las anclas `^` de las regex de texto.

## TDD (rojo contra mutante)

Cada test nuevo falla contra su superviviente (salida de vitest sobre la copia mutada) y pasa
sobre el código real (11/11):

```
W04  FAIL write-warnings.mutantes.test.ts > W04: una nota ilegible no tumba los avisos de las demás
W05  FAIL write-warnings.mutantes.test.ts > W05/W06: tras agotar el plazo el cálculo deja de leer, también en segundo plano
W06  FAIL write-warnings.mutantes.test.ts > W05/W06: tras agotar el plazo el cálculo deja de leer, también en segundo plano
     (W06 lo mata también W19: el plazo se comprueba también después de cargar)
W14  FAIL write-warnings.mutantes.test.ts > W14: un title de frontmatter en blanco no tapa el H1
W15  FAIL write-warnings.mutantes.test.ts > W15: un «## subtítulo» no es el título de la nota
W19  FAIL write-warnings.mutantes.test.ts > W19: el plazo se comprueba también después de cargar (conflictos y comunidades)
H01  FAIL write-warnings.mutantes.test.ts > H01: «Extension not allowed» dentro de otro mensaje de seguridad no es un error de extensión
H02  FAIL write-warnings.mutantes.test.ts > H02: IDEMPOTENCY_CONFLICT recibe la frase de conflicto de versión
H03  FAIL write-warnings.mutantes.test.ts > H03: un código de FilesError sin frase no inventa orientación
H04  FAIL write-warnings.mutantes.test.ts > H04: RouteError orienta a quitar o corregir route
H05  FAIL write-warnings.mutantes.test.ts > H05: QUARANTINED_PATH real del almacén recibe su frase
H06  FAIL write-warnings.mutantes.test.ts > H06: POLICY_DENIED a mitad de un mensaje ajeno no recibe frase
```

El test de H05 usa el `VaultStorage.write` real sobre una nota en cuarentena, igual que la suite
de la PR hace con `POLICY_DENIED` e `INVALID_CLASSIFICATION`.

## Defectos del código

Ninguno. Una observación sin arreglo: la regex `/max depth\b/` de `how-to-proceed.ts` no lleva
ancla `^`, al contrario que las demás. Hoy no se puede explotar: los mensajes de
`SecurityError` que interpolan texto (`Access denied: ${part}`, `Extension not allowed: ${ext}`)
llevan un segmento de la lista de rutas denegadas, que configura quien administra la cúpula, o la
extensión; un fichero `x.max depth` da «Extension not allowed: .max depth», pero la rama de
extensión, anclada, se evalúa antes y gana. Si alguna vez un mensaje interpola texto libre de la persona usuaria, conviene anclarla
(`/^Path exceeds max depth\b/`).
