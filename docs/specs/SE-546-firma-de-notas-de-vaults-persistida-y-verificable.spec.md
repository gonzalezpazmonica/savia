---
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-01
author: Savia
phase: A
risk: L3
human_surface: false
human_surface_exempt: "Sin interfaz nueva: cambia la salida y el código de salida de `savia-vaults verify` y añade campos al recibo de escritura. La redacción de los estados de D4 la revisa la persona en la PR de S1."
related_specs: [SE-286, SE-418, SE-424, SE-444, SE-453, SE-481, SE-485, SE-544]
origin: "Fase 2 del contraste de la tesis de ejecución verificable (2026-12-01), ficha V-VI-2 de la matriz AS-IS de Yema/Cortex/Vaults. Defecto reproducido en esta sesión con un test en rojo y con la CLI real sobre una cúpula sintética, en main eb5ce0fe9. Solo spec."
timeline:
  - from: "2026-12-01"
    learned: "2026-12-01"
    value: "PROPOSED"
    source: "orquestadora; encargo de la quema del 2026-12-01 (vi-spec-vaults-soul)"
---
# SE-546 — Firma de notas de Vaults persistida y verificable, y recibo que no afirma una escritura que git no registró

> **Qué es y qué no es.** Un arreglo de un defecto, no una capacidad nueva. Hoy `write` firma cada nota y tira la firma; `savia-vaults verify` busca una firma que nadie escribe y da FAIL en todas las notas con código de salida 0; y si git no registra la nota, el recibo sale igual. Esta spec alinea las notas con el recibo firmado que Savia Files ya tiene (`savia-files-receipt-v1`) y hace que el recibo diga si la escritura quedó en el historial. No toca la frontera Cortex/Vaults (vigencia y retirada son de Cortex) ni las firmas de aserciones de `provenance.ts`.

## Ficha (tesis §15.3)

| Campo | Valor |
|---|---|
| `opportunity_id` | VI-OP08 (expediente portable) y VI-OP10 (agilidad criptográfica), lado Vaults. Ficha V-VI-2 de la matriz AS-IS |
| `repo_and_commit` | Savia monorepo, `projects/savia-vaults`, main `eb5ce0fe9` (sin cambios en `src/` hasta `5c0dccea0`). Última modificación de `storage/index.ts`: `7929eb58a` (#1600) |
| `existing_capabilities_reused` | `src/files/receipts.ts` (SE-418): dominio versionado, JCS, `algorithm` + `keyId`, registro de claves con rotación. Contrato `clean/findings/unknown` (SE-453). Regla `checker-fail-closed.md` |
| `decision` | **Adaptar**: reutilizar el firmante de Files con un dominio propio para notas. Nada de formato nuevo |
| `minimal_alternative` | Retirar `verify` y el campo `signature` del recibo, y documentar que las notas no llevan firma (V-C) |
| `approval` | pendiente |

## Problema (reproducido en main eb5ce0fe9, 2026-12-01)

### P1 — La firma se calcula y no se guarda

- `src/storage/index.ts:94-95`: `write()` calcula `sha256` y `signContent(content)` (Ed25519 sobre el contenido completo, frontmatter incluido).
- `:105-111`: la firma solo viaja en el `Receipt` devuelto (`src/types.ts:72-78`: `vault, path, contentHash, signature, timestamp`). No se escribe en disco ni en git. El único consumidor, `vault_write` (`src/server/mcp.ts:423`), la reenvía al agente y nadie la conserva.
- `src/cli/main.ts:293-295`: `verify` lee el fichero entero y comprueba `note.frontmatter._signature`. `grep -rn _signature src/` da solo esa línea: ningún código lo escribe.
- La clave (`src/security/index.ts:151-184`) es una sola, global, en `~/.savia-vaults/keys`, sin `algorithm`, sin `keyId` y sin rotación. Files ya resolvió eso para sus recibos.

Corrección a la matriz AS-IS: el alcance firmado es coherente entre `write` y `verify` (los dos usan el contenido completo). El defecto es solo de persistencia. Si se guardara la firma dentro del frontmatter, sí se rompería el alcance, porque la firma se firmaría a sí misma; por eso D1 la saca del fichero.

### P2 — `verify` falla en silencio

`verify` imprime `FAIL` por nota y sale con código 0 (`main.ts:286-298`, sin `process.exit`). Cualquier error al leer cuenta como FAIL sin motivo (`catch { fail++ }`). Viola las reglas 1 y 2 de `checker-fail-closed.md`: un comprobador que falla no puede salir como si pasara.

### P3 — El recibo afirma una escritura que git no registró

`src/storage/index.ts:98-103`: `git add` y `git commit` van en un `try` cuyo `catch` está vacío («non-fatal»). Si el commit falla, la nota queda en el árbol de trabajo, fuera del historial, y el recibo sale igual que si hubiera ido bien. `delete()` repite el patrón (`:129-143`). El recibo de Files sí distingue `pending | committed | failed` y lleva `commitSha` (`files/receipts.ts:15,23-24`).

### Reproducción (test en rojo, no versionado)

Copia aislada de `projects/savia-vaults` con `HOME` temporal; fichero `tests/repro/v-vi-2.test.ts`, vitest:

| Caso | Qué hace | Resultado hoy |
|---|---|---|
| R0 (control) | `write('a.md', body)` y `verifySignature(body, receipt.signature)` | **pasa**: la firma del recibo es válida |
| R1 | Lo mismo que `verify` (`main.ts:293-295`) sobre la nota recién escrita: `frontmatter._signature` definido y válido | **falla**: `expected undefined to be defined` |
| R2 | Hook `pre-commit` que sale con 1; `write('b.md')` debe lanzar error o devolver un recibo marcado como no duradero | **falla**: devuelve un recibo normal |

Con la CLI real (`tsx src/cli/index.ts verify -p <cúpula>`) tras una sola escritura: `FAIL: a.md` · `Verified 1 notes: 0 OK, 1 FAIL` · código de salida 0. R1 y R2 entran como tests de regresión en S1, y su salida en rojo va en la PR.

## Hipótesis, rivales y falsador

- **Hipótesis:** el recibo de una nota no sirve como prueba de nada mientras no se pueda volver a verificar después y mientras pueda afirmar una escritura que no está en el historial.
- **Rivales:** (a) nadie usa `verify` ni la firma, y lo correcto es retirarlas (V-C); (b) otro camino escribe `_signature` (descartada: `grep` sin resultados y R1 en rojo); (c) el fallo de commit es inocuo porque el siguiente commit arrastra la nota (falso para `git add -- <ruta>` concreta: la nota sigue fuera del historial hasta que otra escritura la añada, y el recibo intermedio ya mintió).
- **Falsador:** si en S0 aparece un consumidor que ya conserva `receipt.signature` y verifica por otro camino, P1 se reduce a documentar ese camino y arreglar `verify`. Si nadie ejecuta `verify` ni lee la firma (S0, búsqueda en el monorepo, en Space y en la configuración de la operadora), se aplica V-C y no se construye D1.

## Qué decide esta spec

### D1 — Recibo de nota firmado con el firmante de Files

- Nuevo dominio `savia-vaults-note-receipt-v1\n`. Mismo esquema que Files: `UTF8(dominio) + JCS(recibo sin signature)`, Ed25519, firma en base64url, `algorithm` y `keyId`, clave elegida por el registro y nunca por el recibo.
- Clave propia de notas, separada de la de Files y de la actual de `VaultSecurity`, con registro y rotación como `files/receipts.ts:35-142`. Se reutiliza el código: el firmante recibe el dominio y el directorio por parámetro, sin duplicarlo.
- Campos firmados: `dome`, `path`, `contentHash` (sha256 del contenido completo), `blob` (id de objeto git de la nota), `status`, `commitSha` si existe, `at`.
- Persistencia: un registro de recibos en la propia cúpula (`.savia-vaults/receipts/notes.jsonl`, una línea por escritura) que entra en el mismo commit que la nota. La nota no se toca: nada de `_signature` en el frontmatter.

### D2 — Durabilidad declarada

- `write` hace `add` + `commit` y comprueba después que `HEAD:<ruta>` tiene el `blob` esperado. Si lo tiene, `status: committed` con `commitSha`. Reescribir el mismo contenido (commit vacío) también cuenta como `committed`: la nota ya está en `HEAD`.
- Si el commit falla, la llamada devuelve error `COMMIT_FAILED` con la causa de git, y no devuelve recibo `committed`. La nota escrita en el árbol se deja tal cual y `verify` la informa (D3). No se revierte el fichero: borrar trabajo de la persona es peor que dejarlo visible.
- `delete` sigue la misma regla.

### D3 — `verify` con resultado tipado y fallo cerrado

Por nota, uno de: `ok` (último recibo válido y `contentHash` igual al fichero), `modificada` (recibo válido, contenido distinto: típico de una edición a mano en Obsidian), `sin_recibo` (nota anterior a esta spec o creada fuera de Savia), `firma_invalida`, `fuera_del_historial` (nota sin commit), `unknown` (no se pudo leer o verificar, con motivo). Resumen con los seis contadores. Código de salida: 0 solo si todo es `ok`, `modificada` o `sin_recibo`; 1 si hay `firma_invalida` o `fuera_del_historial`; 2 si hay `unknown`. Salida `--json` con el contrato de SE-453 (`clean/findings/unknown` + `gaps[]`).

### D4 — Qué ve la persona

`verify` dice en una línea por nota qué pasa y qué hacer: «modificada fuera de Savia desde la última escritura firmada», «sin recibo: es anterior a la firma de notas», «no está en el historial: haz commit o vuelve a escribirla». Nada de hashes en la salida normal; sí en `--json`.

## Alternativas

| Id | Alternativa | Por qué no |
|---|---|---|
| V-A | Firma en `_signature` del frontmatter | El alcance se firma a sí mismo; cualquier editor que reordene el YAML la rompe; ensucia notas de la persona |
| V-B | Firma solo en el mensaje del commit | Sin `keyId` ni rotación; `git commit --amend` la pierde; no portable con `okf-export` |
| V-C | Retirar `verify` y `signature` (`minimal_alternative`) | Válida si S0 no encuentra consumidor. Se queda como salida del falsador |
| V-D | Commit firmado de git (`gpg`/`ssh`) | Depende de la configuración de cada operador; no cubre el contenido de la nota por sí misma |

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Consumidores reales de `receipt.signature` y de `verify` (monorepo, Space, configuración local de la persona, documentación `docs/USAGE.md:183-189`). Tabla con veredicto: D1 o V-C. Si V-C, la spec vuelve a la persona | 1 |
| S1 | D2 y D3 con R1 y R2 como regresión (rojo antes en la PR), y D1 si S0 lo confirma. Firmante de Files parametrizado por dominio, sin romper `tests/unit/files/receipts.test.ts` | 3 |
| S2 | `docs/USAGE.md` y `CLAUDE.md` del proyecto (que aún dice «Ed25519 pendiente») al día; nota de migración: las notas antiguas salen `sin_recibo`, no FAIL | 1 |

S1 es pieza de autoridad (decide qué se da por verificado): sigue la regla de TDD cruzado en seguridad, con tests de Claude y del proveedor independiente.

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | S0 entrega la lista de consumidores con fichero:línea y la decisión D1/V-C | S0 |
| AC-2 | **Regresión P1:** `write` y después `verify` sobre una cúpula de prueba → `ok`, código 0. Antes: `FAIL`, código 0 (salida en la PR) | S1 |
| AC-3 | **Negativo:** cambiar un byte de la nota tras escribirla → `modificada`; cambiar un byte del recibo en `notes.jsonl` → `firma_invalida`, código 1 | S1 |
| AC-4 | **Negativo:** un recibo con `keyId` que no está en el registro, o firmado con una clave retirada antes de su `at` → `firma_invalida` | S1 |
| AC-5 | **Regresión P3:** con un hook `pre-commit` que falla, `write` devuelve `COMMIT_FAILED` y ningún recibo `committed`; `verify` informa la nota como `fuera_del_historial`, código 1 | S1 |
| AC-6 | Reescribir el mismo contenido → recibo `committed` con el `commitSha` de `HEAD` | S1 |
| AC-7 | Rotar la clave de notas: los recibos anteriores siguen dando `ok` | S1 |
| AC-8 | Una nota sin recibo (cúpula creada antes de esta spec) → `sin_recibo`, código 0. Un fichero ilegible → `unknown` con motivo, código 2 | S1 |
| AC-9 | `verify --json` valida contra el esquema de `gate-result-contract.md` (SE-453) | S1 |
| AC-10 | La suite de `projects/savia-vaults` (`npx vitest run`) sigue en verde, incluidos `files/receipts.test.ts` y `no-weak-hash.test.ts` | S1 |
| AC-11 | Con dos `HOME` de prueba, las claves de notas son disjuntas y un recibo de uno no verifica en el otro | S1 |

## Comparador

B (comportamiento actual: recibo efímero, `verify` siempre FAIL con código 0, commit silenciado) frente a D (D1-D3), con las mismas cúpulas sintéticas: R0-R2 y AC-2 a AC-8. Se mide (a) qué casos clasifica bien cada uno y (b) la latencia de `write` p50/p95 sobre 200 escrituras. Presupuesto: D no añade más de 20 ms al p95 de `write` en esta máquina; si lo supera, se mide dónde (firma, `hash-object`, comprobación de `HEAD`) antes de tocar nada.

## Fuera de alcance

- Vigencia, retirada y `pending_revalidation` de notas: son de Cortex (SC-007, ADR-003).
- Firmas de aserciones (`src/knowledge/provenance.ts:130-146`): usan la clave global actual. Migrarlas es otra decisión; esta spec no rompe ese camino.
- Manifiesto de hashes en `backup` y `okf-export` (ficha V-VI-1): spec aparte si aparece consumidor.
- A2A sin TLS (`src/server/a2a.ts:233`).

## Riesgos

- **Fricción con la edición a mano.** Toda nota editada en Obsidian sale `modificada`. *Mitigación:* no es fallo (código 0) y la salida lo explica (D4).
- **Crecimiento de `notes.jsonl`.** Una línea por escritura. *Mitigación:* S1 mide el tamaño tras 10 000 escrituras sintéticas; si pasa de 5 MB, se compacta al último recibo por ruta en un commit propio.
- **Dos claves en el mismo proceso** (Files y notas) y una tercera heredada. *Mitigación:* el registro es la única fuente de confianza, igual que en Files; la heredada solo queda para `provenance.ts`.
- **La misma cuenta puede reescribir clave y registro.** Igual que en Files: detección, no prevención. La integridad del servidor la trata SE-544.

## Aprobación

Pendiente de la operadora. Esta spec solo propone.
