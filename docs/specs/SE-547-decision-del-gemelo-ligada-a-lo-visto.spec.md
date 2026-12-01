---
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-01
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-490, SE-431, SE-434, SE-498, SE-453]
origin: "Fase 2 del contraste de la tesis de ejecución verificable (2026-12-01), ficha S-VI-1 de la matriz AS-IS de Yema/Cortex/Vaults/Soul. Mutabilidad de las acciones comprobada antes de especificar; reutilización de un id reproducida con un test en rojo en main eb5ce0fe9. Solo spec."
timeline:
  - from: "2026-12-01"
    learned: "2026-12-01"
    value: "PROPOSED"
    source: "orquestadora; encargo de la quema del 2026-12-01 (vi-spec-vaults-soul)"
---
# SE-547 — La decisión sobre una acción del gemelo va ligada a lo que la persona vio

> **Qué es y qué no es.** Hoy la persona aprueba una acción del gemelo de Soul mandando solo `{decision}` a `/gemelo/acciones/{id}/decision`. El grant guarda el hash de la acción, pero el de la que hay *en el momento de decidir*, no el de la que la persona tenía delante. Esta spec hace lo que Space ya hace para aprobar el entorno: la petición lleva el hash visto y, si no casa, `409` sin ningún efecto. Además corrige la causa por la que hoy puede no casar: los ids de acción se reutilizan cuando el estado del gemelo se reinicia. No cambia quién aprueba ni qué ejecuta el ejecutor.

## Ficha (tesis §15.3)

| Campo | Valor |
|---|---|
| `opportunity_id` | VI-OP09 (interacción de garantías), lado Soul. Ficha S-VI-1 de la matriz AS-IS |
| `repo_and_commit` | Savia monorepo, `projects/soul-continuity`, main `eb5ce0fe9` (sin cambios en `src/` hasta `5c0dccea0`). Acciones del gemelo introducidas en `76c740379` (#1477), bajo SE-490 (APPROVED) |
| `existing_capabilities_reused` | `hashAccion` (`src/core/gemelo.ts:282-285`), ya usado por el grant. Patrón de Space `GET pending → {hash}` / `POST approve {hash}` → `409` con la lista nueva (`projects/savia-space` `origin/main` `724eccf2`, `crates/space-server/src/env_approval.rs:9-11, 93-96, 285-300`). `ErrorDecision("CONFLICT")` ya existe (`gemelo.ts:338-341`) |
| `decision` | **Adaptar**: reutilizar el patrón de Space y el hash que el grant ya guarda. Nada nuevo |
| `minimal_alternative` | Solo la parte de causa (D2: ids que no se repiten), sin cambiar el contrato de la API |
| `approval` | pendiente |

## AS-IS comprobado (main eb5ce0fe9, 2026-12-01)

- **Contrato:** `src/contract/openapi.json:496`: `PeticionDecisionAccion = {decision: aprobar|descartar}`, `additionalProperties: false`. No hay campo para lo visto.
- **API:** `src/api/server.ts:909-912` valida el cuerpo y llama a `opDecisionGemelo(o, id, c.decision, dispositivo)`. La vista de una acción (`server.ts:563-566`) expone `contenido` y el `grant`, pero no el hash de la acción mientras está `propuesta`.
- **Núcleo:** `decidirAccion` (`gemelo.ts:349-373`) busca por `id`, y al aprobar calcula `hash: hashAccion(a)` sobre la acción **actual** (`:361`). `hashAccion` = sha256 de `[tipo, elementoId, contenido]` (`:283-284`).
- **¿Muta una acción ya creada?** No en proceso. `tipo`, `elementoId` y `contenido` solo se asignan al crearla en `emitirMensaje` (`gemelo.ts:295-298`); `grep` de asignaciones a esos campos en `src/` sin otros resultados. Al restaurar desde disco, una acción cuyo contenido no es la plantilla de su asunto invalida el estado entero (`gemelo.ts:158-170`). Así que el TOCTOU clásico (la acción cambia bajo el mismo id) **no existe dentro de un mismo estado**. El hueco real es otro:
- **Reutilización de ids.** El id es `a-<ref>-<época>-<seq>-<i>` (`gemelo.ts:297`, prefijo en `server.ts:552,558`). Si el estado del gemelo es ilegible al arrancar, se empieza de cero con `seq: 0` (`server.ts:388-391`, `estadoGemeloVacio` en `gemelo.ts:116-117`), pero la época se conserva (`server.ts:383`). El primer mensaje nuevo vuelve a emitir `a-<ref>-<época>-1-1`, con otro asunto y otro contenido. Una app que tenía en pantalla la acción vieja aprueba la nueva.

### Reproducción (test en rojo, no versionado)

Copia de `src/` de Soul, `node --experimental-strip-types --test s-vi-1.test.ts`:

| Caso | Qué hace | Resultado hoy |
|---|---|---|
| R0 (control) | Mismo estado: emitir una acción, guardar `hashAccion`, aprobar; `grant.hash` = hash visto | **pasa** |
| R1 | Estado A: acción `espera_respuesta` sobre el elemento X (la «vista»). Estado B = `estadoGemeloVacio()` con el mismo prefijo: acción `vence_hoy` sobre Y. Mismo id. Aprobar ese id en B; `grant.hash` debe ser el visto | **falla**: `expected 29f0877b…` (visto) `actual 58953701…` (aprobado) |

R1 entra como test de regresión en S1, a nivel de API (reinicio con estado del gemelo corrupto), y su salida en rojo va en la PR.

## Hipótesis, rivales y falsador

- **Hipótesis:** una aprobación solo es de la persona si se liga al contenido que vio. Con el id como única referencia, cualquier cosa que haga que el id apunte a otra acción convierte su «sí» en un «sí» a otra cosa.
- **Rivales:** (a) las acciones son inmutables y no hay hueco (refutada para el reinicio: R1); (b) el reinicio es tan raro que no compensa (posible: S0 cuenta cuántas veces sale «estado del gemelo ilegible» en los registros reales); (c) basta con que los ids no se repitan (D2 sola, `minimal_alternative`): cierra el caso observado, pero no ata la decisión a lo visto si mañana una acción pasa a ser editable (borradores con IA de la organización, `openapi.json` ya lo anticipa en la descripción de `AccionPropuesta`).
- **Falsador:** si S0 no encuentra ningún reinicio del gemelo en el registro de la operadora ni en el piloto, y la persona decide que las acciones serán siempre plantillas inmutables, se aplica solo D2 y D1 se aplaza.

## Qué decide esta spec

### D1 — Hash visto en la petición (patrón de Space)

- La vista de cada acción (`vistaAccion`) añade `hash`: `hashAccion` de la acción tal como se sirve.
- `PeticionDecisionAccion` pasa a `{decision, hash}` con `hash` obligatorio (`^[0-9a-f]{64}$`), para aprobar y para descartar.
- `decidirAccion` compara `hash` con `hashAccion(a)` **antes** de cualquier cambio de estado. Si no casa: `CONFLICT` (409) con la vista actual de la acción en el cuerpo, como Space devuelve la lista nueva, y cero efectos: ni estado, ni grant, ni ejecutor, ni registro de decisión.
- Idempotencia sin cambios: repetir la misma decisión con el mismo hash devuelve la acción; con otro hash, 409.
- Sin periodo de compatibilidad: una petición sin `hash` da 400. En el monorepo solo la usan los tests y el README de Soul; S0 confirma que no hay otro cliente.

### D2 — Ids que no se repiten (causa)

Un reinicio del estado del gemelo arranca una sub-época nueva: el prefijo de los ids incluye un componente aleatorio que se regenera cada vez que el gemelo empieza de cero, y se persiste con el estado. Una acción vieja pedida por id tras el reinicio da 404, no otra acción.

### D3 — Qué ve la persona

Si su decisión llega tarde: «Esta propuesta ha cambiado desde que la abriste. No se ha hecho nada. Revísala otra vez.» con la versión nueva debajo. Si la acción ya no existe: «Esta propuesta ya no está.» Nada de códigos ni hashes en pantalla.

## Alternativas

| Id | Alternativa | Por qué no |
|---|---|---|
| S-A | ETag / `If-Match` en la cabecera | Equivalente, pero el contrato de Soul es de cuerpo cerrado validado por OpenAPI y Space usa el cuerpo. Se elige lo que ya hay |
| S-B | Hash con dominio propio (`savia-soul/action-decision/v1`) | Cambiaría el hash del grant y obligaría a migrar estados aprobados. `hashAccion` ya cubre tipo, elemento y contenido |
| S-C | Solo D2 (`minimal_alternative`) | Ver rival (c). Queda como salida del falsador |

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Clientes reales de `/gemelo/acciones/{id}/decision` (monorepo, app de Space, móvil) y cuántos «estado del gemelo ilegible» hay en el registro local de la persona. Veredicto: D1+D2 o solo D2 | 1 |
| S1 | D1 y D2 en núcleo, API y `openapi.json`, con R1 a nivel de API como regresión; `test/api/contrato.test.mjs:87-91` pasa a mandar `hash` (no se quita ninguna aserción: se añade el campo y los casos negativos) | 3 |
| S2 | D3 en el cliente que S0 identifique, probado con una persona no técnica en su dispositivo | 2 |

S1 decide qué cuenta como aprobación de la persona: sigue la regla de TDD cruzado en seguridad.

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | S0 entrega la lista de clientes con fichero:línea y el recuento de reinicios, con la decisión | S0 |
| AC-2 | **Regresión R1 (API):** GET `/gemelo`, forzar estado del gemelo ilegible, reiniciar y emitir un mensaje nuevo; POST `aprobar` con el id y el hash vistos antes → 404 (D2) o 409 (D1), y cero efectos: el ejecutor de prueba no se llama, ningún grant, ningún cambio en `GET /gemelo`. Antes: 200 y la acción nueva aprobada (salida en la PR) | S1 |
| AC-3 | **Negativo:** hash de otra acción del mismo estado → 409 con la vista actual en el cuerpo; cero efectos | S1 |
| AC-4 | **Negativo:** sin `hash` o con un `hash` que no es hex de 64 → 400 | S1 |
| AC-5 | **Positivo:** GET y POST con el hash servido → 200, `grant.hash` igual al hash enviado, el ejecutor recibe esa acción | S1 |
| AC-6 | Repetir la misma decisión con el mismo hash → 200 sin volver a ejecutar; con otro hash → 409 | S1 |
| AC-7 | `descartar` también exige el hash y da 409 si no casa | S1 |
| AC-8 | Dos reinicios seguidos del gemelo no producen ningún id ya emitido (prueba con 1 000 reinicios sintéticos) | S1 |
| AC-9 | La suite de Soul (`npm test`) sigue en verde; `contrato.test.mjs` valida el nuevo esquema contra `openapi.json` | S1 |
| AC-10 | Una persona no técnica, en su dispositivo, entiende el mensaje de D3 y vuelve a revisar sin ayuda | S2 |

## Comparador

B (hoy: decisión por id) frente a D (D1+D2) y frente a S-C (solo D2), con el mismo guion: R0, R1 a nivel de API, AC-3 y AC-6. Se registra qué guiones aprueban algo distinto de lo visto en cada variante. Se espera B: 1 (R1); S-C: 0 en R1 y 1 en el caso hipotético de acción editable; D: 0 en todos. Si D y S-C empatan en todos los casos que existen hoy y la persona no prevé acciones editables, gana S-C por coste.

## Fuera de alcance

- Firmar la decisión con la clave del dispositivo (DPoP): es la enmienda de SE-490 sobre el canal.
- Que la IA de la organización redacte borradores: cuando llegue, D1 ya la cubre; su diseño es aparte.
- El STOP del gemelo y la revocación entre ejecutores (SE-498).

## Riesgos

- **Rompe clientes que no manden `hash`.** *Mitigación:* S0 los busca antes; sin periodo de compatibilidad porque aceptar peticiones sin `hash` dejaría el hueco abierto.
- **409 frecuentes si la vista se refresca mucho.** Hoy las acciones no cambian en un mismo estado, así que solo aparecen tras un reinicio. *Mitigación:* S1 cuenta los 409 del piloto.
- **El hash no lleva clave.** Como dice `openapi.json:512` del grant: es coherencia, no firma. Quien escriba el estado local puede fabricarlo. No es el objetivo de esta spec.

## Aprobación

Pendiente de la operadora. Esta spec solo propone.
