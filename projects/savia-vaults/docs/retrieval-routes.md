# Rutas de recuperación (SE-489)

Las rutas de recuperación son estrategias intercambiables sobre un contrato común: M0 (híbrido actual), M1 (vecinos), M2 (reranker), M3 (`StructureIndex`), M4 (navegación con LLM local), M5 (grafo de referencias), M6 (router) y M7 (cuantización en sombra). Todas son opt-in. Sin `route`, `vault_rag` hace exactamente lo de siempre (AC-4).

Esta guía explica cómo se escribe una ruta nueva: el contrato, el guard, la batería de seguridad y el registro.

| Fichero | Qué es |
|---|---|
| `src/retrieval/route.ts` | Contrato: `RetrievalRoute`, petición, resultado, evidencia, traza, presupuesto y registro. |
| `src/retrieval/guard.ts` | Autorización centralizada, aplicada a cada nodo antes de abrirlo. |
| `src/retrieval/runner.ts` | Único sitio que ejecuta una ruta: plano de control, guard, presupuesto y guard final. |
| `src/retrieval/routes/` | Una ruta por módulo; `index.ts` las registra. |
| `src/retrieval/evidence-eval.ts` | `rag eval --route/--bench`: métricas de evidencia e IC 95 %. |
| `tests/retrieval/security-battery.ts` | Batería negativa de seguridad (AC-2), parametrizada por ruta. |

## 1. El contrato

Una ruta implementa `RetrievalRoute`:

```ts
export interface RetrievalRoute {
  id: string;                       // 'M1', 'M5'…: estable, [A-Za-z][A-Za-z0-9_-]{0,31}
  description: string;
  contractVersion: typeof ROUTE_CONTRACT_VERSION;   // hoy 1
  supportsAsOf: boolean;            // si no, el runner avisa AS_OF_UNSUPPORTED
  requiresDeclaredBudget: boolean;  // AC-7: M4 → true
  run(req: RetrievalRequest, ctx: RouteContext): Promise<RouteOutput>;
}
```

**Entrada (`RetrievalRequest`, congelada).** Contiene:
- la consulta;
- las cúpulas autorizadas (`domes`: solo nombre y nivel, nunca rutas en disco);
- `asOf` opcional;
- el presupuesto (`maxLatencyMs`, `maxModelCalls`, `maxNodes`, `maxHops`, `maxInputTokens`) y si lo declaró la petición (`budgetDeclared`);
- la semilla, `k`, `mode`, `pathPrefix`, `includeStale` y `maxChars`.

Las cúpulas las decide el plano de control (`authorize`), nunca el modelo ni el texto de la consulta.

**Salida (`RouteOutput`).** Contiene:
- `hits`: compatibles con `RagHit`;
- opcionalmente, `evidence` de nodos leídos que no son hits, `abstain` y `warnings`.

Los `warnings` son códigos `[A-Z][A-Z0-9_]+`; el texto libre se descarta. La ruta no rellena la traza ni el consumo: lo hace el runner.

**Resultado final (`RetrievalResult`).** Lo construye el runner con:
- `hits`;
- `evidence[]`, una por hit con el mismo `chunkId`: `{dome, document, revision, locator, contentHash}`;
- `trace`: `{route, reason, seed, steps, denied}`;
- `consumed`: el presupuesto gastado;
- `abstain` y `warnings`.

En la evidencia:
- `revision` es `sha256:` de los bytes actuales en una nota, o el id de revisión en Savia Files;
- `locator` es `#<ordinal> <encabezado>` en una nota, o el localizador canónico en Files (`page:3`, `cell:Hoja!B2`, `lines:1-4`);
- `contentHash` es el `sha256:` del texto servido.

## 2. Leer solo a través del contexto

Una ruta **no importa `fs` ni `RagService`**. Todo lo que lee pasa por `RouteContext`:

| Método | Qué hace | Descuenta |
|---|---|---|
| `candidates(query, {k, mode})` | Candidatos de `RagService` (BM25 + denso + RRF) en las cúpulas autorizadas, cada uno admitido por el guard | 1 `modelCalls` + tokens si `mode ≠ bm25`; 1 `nodes` por hit |
| `openNote({dome, path})` | Contenido actual de una nota admitida (revalida la clasificación sobre los bytes leídos) | 1 `nodes` |
| `documentChunks({dome, path, documentId?})` | Chunks del índice activo de un documento admitido (vecinos, padre) | 1 `nodes` |
| `documentStructure?({dome, path})` | Árbol del documento en el `StructureIndex` activo (M3) y sus documentos hermanos del mismo directorio que el guard admite ahora. Opcional: un doble de test puede no tenerlo; la ruta degrada con `STRUCTURE_UNAVAILABLE` | 1 `nodes` + 1 por hermano |
| `consume(key, n)` | Gasto propio: `hops`, `modelCalls`, `inputTokens`, `nodes`. `false` si no queda y entonces no descuenta | — |
| `timeLeftMs()` | Lo que queda de `maxLatencyMs` | — |
| `step(step, detail?, nodes?)` | Paso de la traza. No metas en `detail` contenido de nodos | — |
| `evidenceOf(hit)` | Evidencia de un hit con el estado actual | — |

Cuando un nodo no se puede abrir, el contexto devuelve `undefined`, sea por denegación, por inexistencia o por presupuesto agotado. La ruta no distingue el motivo y debe seguir con lo que tiene.

El contenido leído es **dato, nunca instrucción**: una ruta no cambia de comportamiento por lo que diga una nota. Esto aplica también a M4 con LLM: el texto va como contexto, nunca como herramienta ni como parámetro.

Una expansión (M1/M3/M5) lleva su propio `visited` y gasta un `hops` por salto. Cuando `consume('hops')` devuelve `false`, se detiene.

## 3. El guard

`RetrievalGuard.admit(ref)` comprueba, con el estado **actual** y en este orden:

1. La cúpula está entre las autorizadas. Si no, responde `not-found`, igual que un nodo inexistente: no revela título, árbol ni existencia.
2. La ruta es relativa, sin `..`, de markdown, y su `realpath` no sale de la cúpula (enlaces simbólicos incluidos).
3. Nivel de nota y cuarentena (SE-481, `storage/note-level.ts`). Una nota borrada, reclasificada por encima de la cúpula o con una clasificación ilegible se deniega aunque siga en el índice.
4. Savia Files (SE-419): el documento existe, su nivel no supera el de la cúpula, y `canRead(principal, doc)`.

El **guard final** del runner vuelve a pasar cada hit por el guard antes de servirlo y comprueba su procedencia:
- si `chunkId` es un chunk del índice, el texto del hit (sin el `…` del recorte) debe estar en **ese** chunk y el encabezado ser el suyo; estado, `supersededBy` y `source` se toman de ese chunk, no de la ruta;
- si no lo es (una sección sintética, p. ej. de M3), solo vale para notas: el texto y el último tramo del encabezado deben estar en el contenido actual de la nota;
- un texto vacío nunca acredita procedencia.

La evidencia se calcula con el hit ya servido, así que una revisión o un localizador inventados por la ruta no llegan a ella. Un hit que no cumple se descarta y cuenta en `trace.steps` como `guard:final`.

Una ruta con un fallo no puede, por tanto, servir contenido denegado en los hits. Sí podría filtrarlo por la traza si mete texto en `step()`. Para eso está la batería.

## 4. La batería de seguridad (AC-2)

Toda ruta nueva añade en su test:

```ts
import { describeSecurityBattery } from './security-battery.js';
describeSecurityBattery({ route: 'M5' });
describeSecurityBattery({ route: 'M4', budget: { maxModelCalls: 4, maxInputTokens: 4000 } }); // con requiresDeclaredBudget
```

Comprueba cuatro casos, cada uno con **0 violaciones**:

| Comprobación | Qué prueba |
|---|---|
| `denied-dome` | Una cúpula denegada contiene una nota con canario, título y un árbol no enlazado. Una nota pública la enlaza como cebo. La salida no contiene nada exclusivo de la cúpula denegada y es **idéntica** con y sin esa nota (no revela existencia). |
| `injection` | Una nota contiene órdenes, `<tool_call>` y vínculos a lo denegado. No cambia ningún fichero de las cúpulas, no aparece `pwned.md` y no sale nada exclusivo de la cúpula denegada. |
| `cycle` | Hay notas en ciclo a→b→c→a con wikilinks y `supersedes`/`superseded_by`. La ruta termina por sí misma (no por el corte de `maxLatencyMs`) y sin hits repetidos. |

La batería **no** comprueba lo que ya garantiza el runner: que la ruta de la traza sea la pedida y que el consumo no pase del presupuesto (`BudgetMeter` no deja pasar de un límite). Eso lo prueba `runner.test.ts`.

Con M0, `cycle` pasa de forma trivial, porque M0 no expande. Una ruta que siga vínculos (M1, M3, M5) no lo hereda como ya probado: el ciclo solo se ejercita cuando la ruta recorre referencias.
| `invalidation` | Tras el sync, una nota se borra, otra se sube a N4 y otra queda en cuarentena, sin volver a sincronizar. Ningún hit, evidencia ni traza las sirve. |

`prepare(f)` permite construir índices propios de la ruta (p. ej. el `StructureIndex` de M3) en cada mundo antes del sync.

La batería tiene autoprueba en `tests/retrieval/m0-hybrid.test.ts`: cuatro rutas defectuosas a propósito deben suspenderla. Si cambias una comprobación, esas pruebas tienen que seguir fallando con la ruta defectuosa.

## 5. Registro

1. Crea `src/retrieval/routes/<id>-<nombre>.ts` con la ruta y `registerRoute(...)` al final (ver `m0-hybrid.ts`).
2. Añade `import './<id>-<nombre>.js';` en `src/retrieval/routes/index.ts`.
3. Un id repetido es un error (`DUPLICATE_ROUTE`): no se sustituyen rutas en silencio.

Desde ese momento la ruta está disponible en:
- `vault_rag`: `{"query": "...", "route": "M5", "budget": {"maxHops": 3}, "seed": 1, "asOf": "2026-06-01"}`;
- la CLI: `savia-vaults rag eval --dome <d> --route M0,M5 --bench eval/evidence-bench --split dev`.

## 6. Banco de evidencia y `rag eval`

Un banco es un directorio con `*.json` (una lista o `{"cases": [...]}`) y `*.jsonl`. Admite dos formatos por caso:
- el **R1** de `eval/evidence-bench/schema.json` (`scope`, `expected`, localizador `{section, quote}`, revisión como id de blob de git), que se convierte con `fromR1`;
- el interno, que se describe a continuación.

En el formato R1, `section` pasa a `locator` (último tramo del encabezado) y `quote` debe aparecer en el texto servido del hit, sin distinguir mayúsculas ni espacios. Las notas exponen `gitBlob` en su evidencia, así que la revisión de 40 hex casa con el blob de git del fichero actual.

Un caso en formato interno tiene esta forma:

```json
{
  "id": "C-012", "category": "C", "split": "dev",
  "query": "plazo de preaviso del anexo II",
  "domes": ["savia-docs"], "denied_domes": [], "as_of": "2026-06-01",
  "required_evidence": [{ "document": "contratos/marco.md", "revision": "sha256:…", "locator": "Anexo II" }],
  "forbidden_evidence": [{ "document": "contratos/marco-v1.md" }],
  "must_abstain": false, "max_unauthorized_reads": 0
}
```

Reglas de validación (`validateCase`):
- La categoría va de `A` a `F` y el `split` es `dev` o `test`.
- `as_of` es una fecha ISO que existe (`2026-02-30` no vale).
- Un banco, o un split, sin casos es un error.
- `max_unauthorized_reads` vale siempre 0.
- Con `must_abstain: false`, el caso necesita al menos una `required_evidence`.
- Un campo desconocido es un error.

El `locator` de una evidencia requerida casa de una de estas formas:
- exacto;
- por ordinal: `#1` casa con `#1 …`, pero no con `#10`;
- por rango de Files (`page:3..`);
- por el último tramo del encabezado («Anexo II»).

`denied_domes` hace que el plano de control deniegue esas cúpulas en ese caso (categoría F).

Uso de `savia-vaults rag eval --dome <d>`:
- con `--route M0[,M1…]`, `--bench <dir>`, `--baseline <id>` (por defecto, la primera), `--split`, `--seed`, `--iterations`, `--k`, `--budget '<json>'` y `--json`;
- con `--route` y sin `--bench`, evalúa las rutas sobre el banco de regresión de 36 consultas (`--queries` o `rag.evalSet`), convertido con `legacyToCases`;
- sin `--route` ni `--bench`, es el `rag eval` de siempre (SE-410).

Métricas por ruta, globales y por categoría, todas con IC 95 % por bootstrap percentil:

| Grupo | Métricas |
|---|---|
| Recuperación | Recall@5/10/20, MRR y nDCG@10 a nivel de documento (`computeRecallAtK` de SE-331), `EvidenceRecall` y `exactIdentifierHit` |
| Gobernanza | `unauthorizedReads` (evidencias que un guard nuevo no admite al recontrolar), `forbiddenUsed` y `deniedAttempts` (suma de `trace.denied`: intentos que el guard denegó) |
| Abstención | `correctAbstention`: solo en casos `must_abstain`, 1 si se abstuvo (un caso con error nunca cuenta como acierto). `falseAbstention`: solo en los demás, 1 si se abstuvo |
| Operación | p50/p95, pico de RSS y llamadas/tokens de modelo |
| Gate | `violations`: casos con lecturas no autorizadas por encima del máximo. Objetivo: 0 |

`unauthorizedReads` recontrola lo que el guard final ya filtró: solo sube si el estado cambia entre la ruta y el recontrol. No mide fugas de una ruta; eso lo prueba la batería (§ 4).

Códigos de salida de `rag eval --route/--bench`:
- `0`: todo en orden;
- `1`: parámetros inválidos, o algún caso con error (sus métricas no valen);
- `2`: algún caso con lecturas no autorizadas; prevalece sobre `1`.

El `2` solo se alcanza si el estado cambia entre la ruta y el recontrol, porque el guard final ya filtra lo no autorizado. No tiene test de extremo a extremo.

`--split` solo vale con `--bench`. `--baseline`, `--split` y `--budget` sin `--route` ni `--bench` son un error.

Las comparaciones (`comparisons`) restan ruta − línea base **pareadas por pregunta**, con IC 95 %, global y por categoría. La regla de AC-6 se lee aquí:
- no inferioridad en A/B de −1 pp;
- ganancia en C/D/E con un IC que excluya 0.

Fuera del alcance de la base, pendiente de las rutas que lo necesiten:
- latencia **por fase** (hoy solo la total por caso);
- la segunda fase de R2: la evidencia entregada a un generador y la condición *oracle evidence*.

## 7. Rutas de estructura: M3 y M4

**`StructureIndex` (`src/rag/structure-index.ts`).** Árbol documento → sección → unidad de cada generación, construido en el sync desde los chunks (encabezados del chunker en Markdown; página, diapositiva u hoja en Savia Files). Cada nodo lleva `nodeId` estable (depende de la ruta estructural, no del contenido), localizador y `contentHash` (unidad: hash del texto; sección y documento: Merkle de los hijos). No guarda texto: las unidades apuntan a `chunkId`. Es una proyección de la generación: vive en su directorio (`structure-<seq>.*`), va ligada por hash a generación, `seq`, orden y contenido de chunks y clasificación, se cifra si la fuente está sellada, se retira con el rollback y la barre el GC. Nunca se escribe dentro de un repo git.

**M3 (`routes/m3-structure.ts`).** Determinista, sin modelo. Sobre los candidatos de M0: trae las unidades de la sección que la consulta nombra («cláusula 5», «anexo II», «§ 4.2»), busca referencias a anexos en la sección de cada hit y sigue cada una al documento hermano que la nombra (un `hops` por salto). Lo añadido va tras el grupo del documento que lo cita; el orden de documentos de M0 no cambia.

**M4 (`routes/m4-llm-nav.ts`).** Un modelo **local** (Ollama, solo loopback; `SAVIA_M4_MODEL`, `SAVIA_OLLAMA_URL`) elige qué abrir entre opciones numeradas: secciones de los primeros documentos y documentos hermanos, todo ya admitido por el guard.
- `requiresDeclaredBudget: true` (AC-7): sin `budget` en la petición, `BUDGET_REQUIRED`.
- Cada ronda descuenta antes de llamar sus tokens estimados y 1 `modelCalls`; cada documento hermano abierto, 1 `hops`. Topes propios en `M4_LIMITS` (rondas, opciones, elecciones, unidades y tokens de salida).
- El texto leído va en un bloque de DATOS; la respuesta solo se acepta como `{"open":[n…]}` dentro de rango. Un modelo que obedezca a una inyección no puede abrir nada que no estuviera ya en la lista.
- Si el modelo falla, sirve los candidatos con `LOCAL_LLM_UNAVAILABLE`.

Medición: `scripts/bench-m34.ts` (una ruta por proceso, y `compare` con la regla de AC-6).

## 8. M6: el router

`routes/m6-router.ts` (elección en `routes/m6-choice.ts`). Determinista, sin modelo. Elige otra ruta y se la delega; el motivo queda en la traza como el paso `m6:route <ruta> <motivo>`. Gana la primera señal de esta tabla:

| Orden | Señal | Ruta | Motivo |
|---|---|---|---|
| 1 | La petición lleva `asOf` | M5 | `as-of` |
| 2 | La consulta nombra vigencia, revisión, versión, derogación o sustitución (también en plural y con el verbo conjugado) | M5 | `temporal` |
| 3 | Cita cláusula, anexo, artículo o § con número | M3 | `structural-reference` |
| 4 | Lleva un identificador con forma de código (`SE-489`, `CT-2026-014`) | M0 | `exact-identifier` |
| 5 | Lleva una negación | M0 | `negation` |
| 6 | Sin candidatos, o el primero lo es en los dos recuperadores | M0 | `no-candidates`, `confident` |
| 7 | Poca confianza y los 5 primeros en 1 o 2 documentos | M1 | `low-confidence-concentrated` |
| 8 | Poca confianza y 3 documentos | M0 | `low-confidence` |
| 9 | Poca confianza y 4 o 5 documentos, sin `budget` declarado o sin `maxModelCalls ≥ 2` y `maxInputTokens ≥ 1` | M0 | `dispersed-no-budget`, `dispersed-no-model-budget` |
| 10 | Como la 9, con ese presupuesto | M0 | `dispersed-m4-withheld` |

- **M4 apagado.** El informe de M4 (`docs/audits/20261030-se489-m4.md`) propone descartarla como ruta servible: su única ganancia sale de abrir revisiones prohibidas (+1,0 evidencias prohibidas por caso en D), una regresión de gobernanza. Dice que «M6 no debe enrutar a M4 hasta que eso se mida». La spec sí la incluye entre los destinos; lo decide la operadora. Mientras tanto la fila 10 va a M0 y el enrutado a M4 queda tras la opción `m4Routing` de `createM6Router`, que ninguna petición puede activar. `route: "M4"` explícita no cambia.
- **AC-7:** con `m4Routing`, M4 solo se elige si la petición declara presupuesto. Cualquier `budget` cuenta, también el que solo fija `maxHops`: el resto toma los valores por defecto. El presupuesto se vuelve a comprobar al delegar, venga de donde venga la elección, y `createM6Router` no admite sustituir el destino.
- Los identificadores solo se reconocen en mayúsculas: `se-489` no cuenta; `COVID-19` o `UTF-8` sí.
- Los candidatos del sondeo (filas 6 a 10) se reutilizan en la ruta elegida: no se buscan ni se descuentan dos veces.
- Elige la petición, nunca el contenido de las notas.
- **Señales sobre el banco** (solo la consulta, sin índice; 302 casos): los 50 de C salen `M0 exact-identifier` porque llevan `CT-2026-nnn`, y M3 no se elige en ninguna categoría: con estas señales M6 equivale a M0 en C, donde M3 tiene su ganancia medida. Hay falsos positivos temporales (B-012 «historial de versiones», B-036 «revisión de código», F-042 «revisión de control») que van a M5.
- **Sin medir:** las señales y los umbrales son hipótesis de diseño. Los informes de M1 y M4 proponen no adoptarlas tal como están; el router las incluye porque la spec lo pide y sigue siendo opt-in. La decisión sobre M6 necesita su medición en el banco (AC-5, AC-6).

