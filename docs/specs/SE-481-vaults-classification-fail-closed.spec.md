---
status: IMPLEMENTED
priority: P0
developer_type: agent-single
created: 2026-10-30
approved_at: 2026-10-30
author: Savia
phase: D
risk: L3
related_specs: [SE-410, SE-417, SE-419, SE-420, SE-480, SE-482]
origin: propuesta externa «Savia Vaults — del RAG híbrido al contexto gobernado» v0.1 (F0 y primer corte §7.1), verificada contra HEAD 7b434f9ae; decisión de la operadora 2026-10-30 (AskUserQuestion) — clasificación explícita inválida va a cuarentena
timeline:
  - from: "2026-10-30"
    learned: "2026-10-30"
    value: "APPROVED"
    source: "spec-lifecycle:auto"
---
# SE-481 — Vaults: clasificación con cierre seguro y polaridad en la búsqueda léxica

## Problema (verificado contra HEAD 7b434f9ae)

1. **Clasificación explícita rota se sirve como «sin nivel» (H1, CONFIRMADO).**
   - `src/rag/chunker.ts::parseNote()` captura el error del YAML y sigue sin metadatos.
   - `src/storage/note-level.ts::noteLevel()` delega en `parseNote`. Con `confidentiality: [N4` en el frontmatter, el resultado es `undefined`.
   - `exceedsDomeLevel()` devuelve `false` para un nivel ausente **y también para un nivel desconocido** (`N7`, `secreto`).
   - Resultado: una nota que su autora quiso proteger aparece en `vault_read`, `vault_search` y `vault_rag` de una cúpula N2.
2. **El RAG no revalida al servir.**
   - El nivel por nota se comprueba al indexar (`src/rag/indexer.ts`).
   - Los fragmentos de una generación ya construida se sirven sin volver a mirar el nivel actual. Una reclasificación al alza no surte efecto hasta el siguiente sync.
3. **Tipos desalineados.**
   - `src/rag/types.ts` declara `Confidentiality = 'N1'|'N2'|'N3'|'N4'`.
   - `note-level.ts` reconoce también `N4B`, que es un nivel canónico de la ontología N1-N4b del workspace.
4. **Negaciones eliminadas (H2, CONFIRMADO).**
   - `src/rag/retriever.ts` trata `no`, `not`, `ni`, `sin` y `nada` como stopwords.
   - Las consultas «no está permitido X» y «está permitido X» producen la misma consulta BM25.

## Decisión

Una clasificación **explícita** que no se puede interpretar va a **cuarentena**:

- no se indexa;
- no se sirve por ninguna vista;
- deja un diagnóstico reservado a la operadora.

Una nota **sin** clasificación sigue con la semántica heredada (SE-420): sin cambios ni migración.

## Requisitos

### R1 — Parser canónico único

`src/storage/note-level.ts` exporta `parseClassification(relPath, raw): ParsedClassification` con:

```ts
type ClassificationKind = 'ABSENT' | 'VALID' | 'INVALID' | 'UNPARSABLE' | 'UNKNOWN_LEVEL';
interface ParsedClassification { kind: ClassificationKind; level?: 'N1'|'N2'|'N3'|'N4'|'N4B'; diagnostic?: string }
```

Cada caso se clasifica así:

| Caso | Resultado |
|---|---|
| Sin frontmatter, o frontmatter válido sin la clave | `ABSENT` |
| Frontmatter que no parsea y menciona `confidentiality` (comparación textual sin distinguir mayúsculas) | `UNPARSABLE` |
| Frontmatter que no parsea y no menciona la clave | `ABSENT` (semántica heredada) |
| Valor que no es una cadena (lista, objeto, número) | `INVALID` |
| Cadena que no es `N1`..`N4`, `N4B` (sin distinguir mayúsculas; espacios recortados; también `N4b`) | `UNKNOWN_LEVEL` |
| Valor con caracteres de control, bidi o de anchura cero | `INVALID` |

`diagnostic` es un código estable sin contenido de la nota (p. ej. `yaml-unparsable`, `non-string`, `unknown-level`).

Todas las vistas usan esta función y ninguna otra: `VaultStorage`, la búsqueda BM25 por documento, el indexador y el servicio RAG, el grafo, los backlinks, query, list, stats y A2A. `noteLevel()` y `exceedsDomeLevel()` pasan a ser envoltorios de esta función o desaparecen.

### R2 — Cuarentena

- `fileOutOfLevel` y `contentOutOfLevel` devuelven «no servir» cuando el resultado es `UNPARSABLE`, `INVALID` o `UNKNOWN_LEVEL`, en cualquier cúpula y con cualquier nivel de cúpula.
- El indexador no indexa esas notas y las cuenta en el informe de sync como `quarantined`, con su código de diagnóstico.
- `vault_health` muestra el contador por código de diagnóstico, **sin rutas ni títulos**. Las rutas se ven solo por CLI local: `savia-vaults dome quarantine [--dome X]`.
- Escribir por `vault_write` una nota con clasificación explícita inválida se rechaza con un error claro antes de persistirla.

### R3 — Revalidación al servir en RAG

Antes de devolver cada hit, `RagService` revalida la nota de origen con `fileOutOfLevel`:

- se usa la caché por ruta, que está acotada;
- en la clave de la caché entran `mtimeMs`, `ctimeMs` y `size`.

Un hit cuya nota ya no existe, ha quedado fuera de nivel o está en cuarentena se descarta. El descarte se cuenta en `degradation`, sin revelar la ruta. `includeStale` **no** altera esta comprobación, porque solo gobierna la temporalidad.

### R4 — Tipos alineados

`Confidentiality` en `src/rag/types.ts` incluye `N4B`, con el mismo orden que en `note-level.ts`. Ningún otro nivel nuevo.

### R5 — Polaridad y códigos en BM25

- Se quitan de las stopwords `no`, `not`, `ni`, `sin` y `nada`.
- Se verifica que `nunca`, `salvo`, `excepto`, `prohibido` y `never` no están en la lista y que la normalización conserva identificadores con guiones y dígitos (`CT-2026-047`, `E-1047`): o como término completo, o con sus partes indexadas, y que la búsqueda exacta funciona.
- `BM25_VERSION` sube a `v2`, de modo que el índice BM25 se reconstruye sin reembeber.

### R6 — Corpus y baseline

- `eval/fixtures/`: conjuntos sintéticos públicos, sin datos reales:
  - `negation-polarity`, con pares casi idénticos que invierten el sentido;
  - `identifiers-exact`;
  - `malformed-meta`, que incluye el caso `confidentiality: [N4` en una cúpula N2.
- Antes y después del cambio se mide recall@10 y MRR sobre el banco de 36 consultas de `savia-docs` y se dejan las cifras en la PR.
- Si recall@10 o MRR caen más de 0,02, la PR queda en HOLD para la operadora, con la causa medida.

## Criterios de aceptación

- **AC-1:** una nota `confidentiality: [N4` en una cúpula N2 no aparece en `vault_read`, `vault_search`, `vault_rag`, `vault_list`, `vault_graph`, `vault_query`, backlinks, stats ni A2A. `vault_health` cuenta 1 en `yaml-unparsable`.
- **AC-2:** lo mismo con `confidentiality: N7`, `confidentiality: [N2]` y un valor con carácter de anchura cero.
- **AC-3:** una nota sin `confidentiality` se sirve igual que en main (test de regresión).
- **AC-4:** una nota indexada como N2 y reclasificada a N4 en disco desaparece de `vault_rag` **sin** sync, en la siguiente consulta. Una nota indexada y borrada, también.
- **AC-5:** `includeStale: true` no devuelve ninguna nota en cuarentena ni fuera de nivel.
- **AC-6:** `vault_write` rechaza una clasificación explícita inválida y no escribe nada.
- **AC-7:** la consulta BM25 «no está permitido conectar» puntúa por encima el fragmento con la negación que su gemelo sin ella. `E-1047` devuelve el documento exacto en primera posición.
- **AC-8:** baseline antes/después en la PR. Regresión de más de 0,02 en recall@10 o MRR, HOLD.
- **AC-9:** cada test de AC-1..AC-7 falla contra main.
- **AC-10:** el fuzz de frontmatter (≥200 casos generados con YAML inválido, Unicode, tipos mezclados) nunca produce `ABSENT` cuando el texto contiene una clave `confidentiality` con valor no canónico.

## Fuera de alcance

- Estados de admisión, ContextBundle, AEK: SE-482.
- Migración o reclasificación masiva de notas existentes.
- Nivel ausente o desconocido de una **cúpula** en el registro del servidor: el filtro de salida a la nube (`src/security/egress.ts`, SE-436 §5) no la bloquea. Deuda declarada en la revisión de la PR #1714; pendiente de decisión.
- OCR, reranker y ANN.

## Rollback

Revert de la PR. El índice BM25 v2 se reconstruye solo a v1 al bajar la versión. La cuarentena no persiste estado propio: depende del contenido de la nota. Un revert **reabre** la exposición de notas mal clasificadas, así que antes de revertir hay que corregir esas notas (`dome quarantine` las lista).

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| Servidor MCP savia-vaults | `~/.claude.json` mcpServers (stdio) | `opencode.json` mcp (stdio), mismo binario |
| Lógica de clasificación | `projects/savia-vaults/src/storage/note-level.ts` | idéntica (mismo servidor) |

### Verification protocol

- [ ] Funciona en runtime OpenCode (mismo servidor MCP; sin código por frontend)
- [ ] Tests vitest cubren el servidor; los frontends solo lo consumen
- [ ] No añade hooks

### Portability classification

- [x] **PURE_BASH** (equivalente: lógica en el servidor MCP, independiente del frontend)

## Enmienda propuesta 2026-11-28: el esquema de entidades falla cerrado y se comprueba de verdad (R7)

> **Estado de la enmienda: PROPOSED.** No cambia el estado de esta spec (IMPLEMENTED); vale cuando la operadora la apruebe y fusione la PR que la trae. Es un requisito nuevo, R7, con el mismo patrón que H1: un error de lectura no puede convertirse en «sin datos».
> Origen: análisis de fabio-rovai/open-ontologies del 2026-11-28 (commit `ef583f5ed2`, MIT), patrones `vocab_check.py` (vocabulario cerrado) y `shacl.py::_focus_nodes` (una forma que no selecciona nada no es conformidad). No se adopta ningún código, motor ni dependencia. Verificado en main 232c55af6.


**Motivo de la versión:** decisión humana — la operadora decidió el 2026-11-28, en pregunta interactiva: «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto» (cita literal más abajo, en «Decisión de la operadora»).
### Decisión de la operadora (2026-11-28, pregunta interactiva)

> «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto»

Esta enmienda cubre «Esquema de Vaults falla cerrado». «Estado certified» va como enmienda de SE-086 y «Gate de no cubierto» en SE-541.

**Motivo de la versión:** decisión humana — 2026-11-28: «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto» (la cita ya constaba arriba, en la pregunta interactiva).

### Problema (verificado en main 232c55af6)

Rutas relativas a `projects/savia-vaults/`.

1. **Un YAML ilegible desaparece en silencio.** `src/schema/registry.ts:39-45`: el `catch {}` vacío de `loadAll()` descarta el fichero y el tipo deja de existir sin aviso.
2. **Un directorio que falta deja el registro vacío.** `registry.ts:36` sale sin error si `schemaDir` no existe, y `src/knowledge/query.ts:37` e `src/knowledge/introspector.ts:37` construyen el registro con `config.schemaDir || ''`.
3. **`validate()` no tiene ningún llamador en `src/`.** Solo lo llama `tests/unit/schema-registry.test.ts:53-79`. `vault_write` (`src/server/mcp.ts:419-428`) escribe y calcula avisos (`src/server/write-warnings.ts`) sin mirar el esquema. El tipado de entidades existe en papel.
4. **Lo que `validate()` comprueba es parcial.**
   - Solo recorre las propiedades del esquema (`registry.ts:72`): un campo que no está en el esquema pasa sin marca, aunque sea una errata (`staus:`).
   - Un `pattern` que no compila se ignora (`registry.ts:96`, otro `catch {}` vacío).
   - El tipo `date` no se comprueba; solo `number` (`registry.ts:82`).
5. **El introspector también traga errores por nota.** `src/knowledge/introspector.ts:48-54`: una nota que no se puede leer se salta sin contarla.
6. **Ningún informe distingue «conforme» de «no comprobado».** Hay 12 tipos en `schema/entities/`; si ninguna nota declara `entity.type: experiment`, nada lo dice, y un recuento de cero errores parece conformidad.

No hay incidente conocido. Es código muerto con la forma de un control.

### R7 — Qué se propone

- **R7.1 Carga que falla cerrada.** `SchemaRegistry` lanza un error con fichero y motivo si el directorio configurado no existe, si un YAML no se puede leer o parsear, si le faltan `type` o `properties`, si dos ficheros declaran el mismo tipo o si un `pattern` no compila. Sin `schemaDir` configurado, el registro queda en estado explícito «sin esquema» (las herramientas de esquema ya responden `No schema configured.`, `mcp.ts:550`), nunca en un registro vacío que parezca válido.
- **R7.2 Vocabulario cerrado.** Dentro de `entity:` y de las propiedades que el tipo declara, un campo que el esquema no conoce sale como `UNKNOWN_FIELD` con el nombre. Los campos generales del frontmatter (`title`, `tags`, `confidentiality`…) no entran: la lista de campos generales es explícita y está en el propio esquema, no en el código.
- **R7.3 Tipos que se comprueban.** `date` se valida como fecha ISO; un tipo de propiedad desconocido en el YAML es error de carga (R7.1).
- **R7.4 «No comprobado» no es «conforme».** El informe lista por tipo `notas`, `conformes`, `con errores` y, si `notas = 0`, `no comprobado`. Una nota que no se puede leer cuenta como `ilegible`, no se salta.
- **R7.5 Dónde se conecta.**
  - **Lint** (S1): `dome schema-lint <cúpula>` en el CLI y en `vault_health`, con salida distinta de cero si hay errores de carga, `UNKNOWN_FIELD`, notas no conformes o ilegibles. Se ejecuta en la CI de las cúpulas que tengan esquema.
  - **Escritura** (S2): `vault_write` devuelve los errores de esquema de la nota escrita en `warnings` con código `SCHEMA_*`. **No bloquea la escritura**: los avisos de escritura son fail-open por diseño (`write-warnings.ts:1-5`) y bloquear exigiría medir antes cuántas notas reales no cumplen. Si un error de carga impide comprobar, el aviso es `schema_unavailable: true`, nunca una lista vacía. Pasar a bloquear se decide con la cifra del lint en la mano, en otra enmienda.

### Slices

| Slice | Entrega | Tier |
|---|---|---|
| S1 | R7.1-R7.4 y el lint de R7.5, con tests de caso negativo; medición en las cúpulas en uso (cuántas notas por tipo, cuántas no conformes) | 2 |
| S2 | Avisos `SCHEMA_*` en `vault_write` | 2 |

### Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-R7-1 | **Negativo:** un `entities/x.yaml` con YAML roto hace fallar la carga con el nombre del fichero (hoy el tipo desaparece) | S1 |
| AC-R7-2 | **Negativo:** `schemaDir` configurado que no existe: error, no registro vacío | S1 |
| AC-R7-3 | **Negativo:** dos ficheros con el mismo `type`, o un `pattern` que no compila: error de carga | S1 |
| AC-R7-4 | **Negativo:** una nota `entity.type: decision` con `staus: accepted` sale como `UNKNOWN_FIELD staus` y además como falta del requerido `status` | S1 |
| AC-R7-5 | **Negativo:** `date: ayer` en un campo `date` es error | S1 |
| AC-R7-6 | Un tipo sin notas aparece como `no comprobado` en el informe y no suma como conforme | S1 |
| AC-R7-7 | **Negativo:** una nota ilegible cuenta como `ilegible` y el lint sale con código distinto de cero | S1 |
| AC-R7-8 | `vault_write` de una nota no conforme devuelve el aviso `SCHEMA_*` y la escritura queda hecha; con el registro roto devuelve `schema_unavailable: true` | S2 |
| AC-R7-9 | Sin esquema configurado, ningún comportamiento actual cambia (la suite de vitest sigue verde) | S1, S2 |

### Fuera

SHACL, OWL, RDF, JSON-LD y cualquier dependencia nueva: el YAML actual basta y lo que falta es conectarlo. Bloquear escrituras por esquema (ver R7.5).

### Riesgos

- **Cúpulas con notas antiguas no conformes** harían fallar la CI del lint de golpe. *Mitigación:* S1 mide primero y la PR trae la cifra; se corrigen las notas o el esquema, nunca se baja el lint.
- **Lista de campos generales incompleta** produciría `UNKNOWN_FIELD` falsos. *Mitigación:* la lista está en el esquema y se revisa con la medición de S1.
