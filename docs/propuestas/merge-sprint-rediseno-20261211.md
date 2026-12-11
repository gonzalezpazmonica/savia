# merge-sprint — rediseño del endurecimiento de `merge_at` (2026-12-11)

> Propuesta de gobernanza (núcleo). Decisión de la operadora del 2026-12-11: «Rediseño con diseño
> previo». Sustituye a las piezas p1-1..p1-4 (más de 6 HOLD sin converger). Spec madre: SE-433.
> La rama la sube la autora; la PR la abre y la fusiona la operadora.

## Qué problema queda

Las cuatro piezas parchearon `scripts/merge-sprint.sh` por separado y cada una rompió o dejó
abierto el invariante de la vecina: la segunda comprobación de grant iba después de la reserva
(reserva `submitted` huérfana), `required_ok` leía el código de salida de un `gh` falso que no lo
fijaba (45 bats en rojo), tier 4 relajó el SHA exacto sin decirlo. La causa común: no había un
flujo único con invariantes numeradas. Este documento fija el flujo, qué escribe cada paso y qué
invariante cierra cada hallazgo; después van los tests (rojos contra `origin/main`) y una sola
implementación.

## Flujo de `merge_at <pr> <S>`

`S` es el head que se va a fusionar (tras re-sync si lo hubo). Los pasos son secuenciales y cada
uno solo escribe lo que dice la tabla de estado.

| Paso | Qué hace | Si falla |
|---|---|---|
| M0 | Guarda de modo de prueba (sin cambios) | `die 3` |
| M1 | `wait_ci`: `required_ok` hasta verde. **Fail-closed (I3)** | `FAIL=ci_roja` / `ci_pendiente` |
| M2 | `headRefOid == S` | `FAIL=head_movido` |
| M3 | **Tier 4: `tier4_gate`** (no núcleo, holds de GitHub, Codex exacto, `ci_full`), antes del Codex general para que el motivo siga siendo `tier4_gate` | `FAIL=tier4_gate` |
| M3b | **Codex sobre `S` exacto, todos los tiers (I4)**: `external_ok "$pr" "$S"`, antes de la rama delegada | `FAIL=codex_obsoleto` |
| M4 | Rama delegada: `check_required`, exclusiones, revisiones, HOLD, `changes_requested`; tier 4 añade `ci_full S` | `FAIL=<motivo>` |
| M5 | (absorbido por M3: la puerta tier 4 ya no va después de la rama delegada) | — |
| M6 | Fichero STOP existente (`-e`, vacío incluido) | aparca, `exit 0` |
| M7 | `live_gate` (1.ª revalidación; sin cambios) | `exit` 0/5, nada reservado |
| M8 | Lecturas: estado `OPEN`, metadatos contra manifiesto (AC-18), `isDraft`; `gh pr ready` si era Draft (`READIED`) | `FAIL=no_abierto` / anomalía |
| **M9** | **`live_gate` inmediatamente antes de reservar (I1)**, tras todas las lecturas de red | `exit`; `on_exit` devuelve a Draft |
| M10 | `echo S > resv_head` · `f5 reserve` · `f5 mark_submitted` (`RESERVED_PR=pr`) | `anomaly f5_reserva` |
| **M11** | **`live_gate` tras el sello y antes de la orden (I1, I2)**: último punto de lectura | `exit`; `on_exit` libera la reserva y devuelve a Draft |
| M12 | `ledger MERGE_SENT pr head` y `SENT_PRS += pr`, `RESERVED_PR=""`. Solo escrituras locales | — |
| M13 | **Envío (I5)**: serie `gh pr merge --squash --match-head-commit S`; cola `queue_set` + `enqueuePullRequest(expectedHeadOid=S)` | véase M14 |
| M14 | Observación del estado remoto (sin cambios: el estado remoto manda, no la salida de `gh`) | rechazo verificado: `f5 release`; incierto: anomalía con reserva conservada |
| **M15** | **Tras el envío (I6/I7)**: `record_merge` llama a `post_send_check`: si hay revocación/STOP/delegación retirada → `INCIDENT`, STOP intacto, MERGED registrado, `exit 5` | — |

Entre M11 y M13 no hay lecturas de red: solo `ledger` y `queue_set` (locales). La ventana que
queda (revocación entre la última lectura y que GitHub procese la orden) **no se puede cerrar**
sin transacción con GitHub: se declara y se reconcilia (M15), no se oculta.

### Qué estado escribe cada paso

| Estado | Lo escribe | Lo lee / lo borra |
|---|---|---|
| `ready` del PR (sale de Draft) | M8 (`READIED`) | `park` (vuelve a Draft); `release_unsent` en `on_exit` |
| `resv_head` + reserva F5 `reserved→submitted` | M10 | `release_unsent` (M9/M11 fallidos) o `f5 release` (M14 rechazo verificado); `f5 close` en `record_merge` |
| Evento `MERGE_SENT` en el ledger | M12 | `post_send_check`, `queue_abort`, informe |
| `SENT_PRS` (memoria del run) | M12 | `post_send_check`, `queue_abort` |
| `QUEUED` (memoria del run) | M13 | `on_exit → queue_abort` (sin cambios) |
| Evento `MERGED` + contador del grant + `f5 close` | `record_merge` / `record_merge_core` | reconciliación del siguiente run |
| Evento `INCIDENT` | `post_send_incident` (M15, `queue_abort`) | informe de la operadora |
| Fichero STOP | `halt` **solo si no tiene contenido** (I8); `stop` manual | `stop_gate` |
| Ledger `PARK reason=revalidacion_final` | `release_unsent` | — |

Nada nuevo se persiste fuera del ledger encadenado, las reservas F5 y el fichero STOP: los
registros existentes bastan.

## Invariantes

- **I1 — Autoridad revalidada junto al efecto.** Grant (existe, mismo digest), TTL, STOP, delegación
  y tope se comprueban (a) al entrar en la PR, (b) justo antes de reservar (M9) y (c) tras el sello
  F5 y antes de la orden (M11). Entre (c) y la orden solo hay escrituras locales.
- **I2 — Un gate fallido antes del envío no deja rastro.** Si M9 o M11 salen, ni hay orden remota, ni
  queda reserva `submitted`, ni la PR queda fuera de Draft por este run (`release_unsent`: `f5 release`,
  borrar `resv_head`, `park revalidacion_final`). Nunca se libera lo ya enviado.
- **I3 — CI fail-closed, solo verdes explícitos.**
  - `ci_full(S)`: `gh api --paginate`, todos los check-runs `completed` y `success|skipped|neutral`;
    lista vacía, respuesta ilegible, `pending`, `stale`, `cancelled`, `timed_out`, `action_required`,
    `failure` o valor desconocido → rojo.
  - `main_ci(sha)`: `--paginate` (cada página emite un solo token `pass|fail|pending`); pasa solo si
    hay ≥1 página y **todas** dicen `pass`; cualquier `fail` → `fail`; `pending`, error de `gh` o
    ninguna salida → `pending` (el run para igual: `main_ci_gate` solo sigue con `pass`); token
    desconocido → `fail`.
  - `required_ok(pr)`: cuenta el código de salida de `gh pr checks`. `0` con ≥1 estado y todos
    `pass|skipping` → `pass`; `8` (pendiente de GitHub) con algún `pending` y ningún fallo → `pending`;
    estados vacíos (`CI<TAB>`) → `pending` (K5); línea sin tabulador, estado desconocido, `cancel`,
    `fail` o cualquier otro código (1, 2…) → `fail`. La salida `pass` con código 1 no es `pass`.
- **I4 — Codex APPROVE sobre el SHA exacto, todos los tiers.** SHA completo de 40 hex idéntico, sin
  abreviaturas ni equivalencia (ni `patch-id`, ni `head_equivalent`). Se exige en `plan` (sobre la
  cabeza viva, antes de cualquier otro filtro de tier 4), en el bucle de `run` (sobre la cabeza viva)
  y en `merge_at` (M3, sobre `S`, antes de la rama delegada). Falta → `plan` excluye
  («falta APPROVE de Codex sobre SHA exacto»), `run` aparca `codex_falta`, `merge_at` da
  `codex_obsoleto`. El juez Claude no lo sustituye. `external-review` admite los tiers 1–4 (no núcleo).
- **I5 — El SHA revisado es el SHA fusionado.** `gh pr merge --match-head-commit S` y
  `enqueuePullRequest(expectedHeadOid=S)`; una cabeza movida la rechaza GitHub.
- **I6 — Tras el envío se comprueba la autoridad y un fallo es incidente, no parada limpia.** Si al
  observar `MERGED` hay revocación, STOP o delegación retirada: `INCIDENT` con el motivo íntegro, MERGED
  registrado (es un hecho: cuenta, cierra F5, no se reconcilia como ajeno), sin revert, `exit 5`. El TTL
  caducado después de enviar no es incidente.
- **I7 — Misma garantía en cola.** `MERGE_SENT` al encolar; si `queue_abort` ve `MERGED` de una PR enviada
  por este run, registra `INCIDENT` y `MERGED` (antes `continue` sin rastro).
- **I8 — El STOP no se pierde.** `halt` no sustituye un STOP con contenido; el incidente conserva el
  motivo original. Un STOP vacío (manual) detiene también antes del envío (`-e`, no `-s`).

### Límite declarado (no es un invariante)

Un `gh pr merge` ya enviado no se cancela: si la revocación llega entre M11 y que GitHub lo procese,
la fusión se completa y se trata como incidente (I6). `revoke` solo garantiza que no sale ninguna orden
nueva. El ejecutor no presenta la propagación como parada completa mientras haya `MERGE_SENT` sin
resolver: el informe lista las PR enviadas.

## Cómo se simula `gh` en los bats

El positivo debe devolver **exactamente** lo que devolvería GitHub; con fail-closed, cualquier otra
cosa es un fallo y el caso positivo se vuelve rojo.

1. `gh api --paginate …/check-runs --jq '… @tsv'` (ci_full): líneas `nombre<TAB>completed<TAB>success`.
   `success` literal, no `pass` ni `ok`.
2. `gh api --paginate …/check-runs?per_page=100 --jq <clasificador>` (main_ci): lo que emite el
   clasificador por página: un token `pass`, `fail` o `pending`. Un doble que no ejecuta `--jq`
   devuelve exactamente `pass`; el de `test-merge-sprint-mutants.bats` ejecuta el filtro real sobre un
   JSON de check-runs (control del filtro).
3. `gh pr checks --required` (required_ok): `nombre<TAB>estado` y **código de salida 0** si todo verde
   (como GitHub; 8 si hay pendientes, 1 si hay fallos). Un doble no puede terminar con un `&&` cuyo
   fallo contamine el código; los ganchos de prueba (`on_checks`) redirigen su salida a `/dev/null`
   para no mezclarse con la salida simulada (esa mezcla puso AC-D3 en rojo por `ci_no_verde`, no por
   la revocación que probaba).
4. Codex: `tests/helpers/merge-sprint-codex.bash` registra un recibo APPROVE íntegro y ligado al SHA
   exacto en `external.jsonl`. Las suites lo llaman al registrar cada revisión (`CODEX_FIXTURE=0` lo
   omite para los casos «sin Codex»). Donde el head cambia dentro del run (re-sync), el doble de `gh`
   registra el recibo del head que lee, salvo `CODEX_FIXTURE=0`.
5. Hooks de tiempo/revocación: un doble de `date` detecta `date -u +%FT%TZ` (lo emite `f5 reserve`, es
   decir, entre M9 y M11) y ahí revoca o salta el reloj; así los tests fijan la ventana por orden de
   llamadas reales, sin tocar `f5-state.sh` (cambiar su blob provoca `blob_f5`).

## Trazabilidad: hallazgo → invariante

| Hallazgo | Fuente | Invariante / estado |
|---|---|---|
| Codex solo se exige en tier 4 | Auditoría fusiones P1 | **I4** |
| Equivalencia Codex laxa: `patch-id`, SHA de 9 caracteres | Auditoría fusiones P1 | **I4** para `merge-sprint.sh`. el ejecutor privado (fuera del repo) no se versiona: **no cubierto por esta PR** (I4 es su especificación) |
| `main_ci`/`required_ok` pasan estados no enumerados, `cancel`, salida parcial con exit≠0 | Auditoría fusiones P1; revisión independiente | **I3** |
| `main_ci` sin paginar (>100 check-runs) | revisión independiente; tests de Codex tier4-ci | **I3** |
| Ruta `CLEAN` ignora CI roja | Auditoría fusiones P1 | En `merge-sprint.sh` no hay ruta `CLEAN`: `merge_at` pasa siempre por M1. El ejecutor privado: no cubierto |
| Ejecutor privado sin grants | Auditoría fusiones P1 | No cubierto (privado); I1 define lo que exigiría |
| Empate de mtime entre informes | Auditoría fusiones P2 | No cubierto (privado). `merge-sprint.sh` usa `external.jsonl` encadenado, sin mtime |
| Ventana TTL entre validar y enviar | Auditoría fusiones P2; revisión independiente | **I1**, M9/M11 |
| Fusión enviada que se completa tras revocar | Auditoría autoridad P1 | **I6/I7** + límite declarado |
| `revoke` sale 0 sin acuse (`SIN_ACUSE`) | Auditoría autoridad P1 | No cubierto: `scripts/savia-control.py` (SE-498), otro fichero y otra suite. Propuesta aparte |
| `recheck` del kernel no ordena revocación y efecto | Auditoría autoridad P2 | No cubierto: el kernel no tiene consumidor conectado (SE-496). El ordenamiento de `merge-sprint.sh` es I1+I6 |
| Segundo gate tras la reserva deja `submitted` huérfana | Revisión independiente | **I2** (`release_unsent`, M9 antes de M10) |
| K5: `CI<TAB>` vacío debe ser pendiente | Revisión independiente | **I3** (`required_ok`) |
| AC-D3 en rojo por salida del gancho mezclada | Revisión independiente | Simulación §3; el guion sigue fail-closed con líneas sin tabulador |
| Tier 4 aceptaba SHA «equivalente» sin decirlo | Revisión independiente | **I4** (exacto también en tier 4) |
| Cola: MERGED tras revocar sin INCIDENT | Revisión independiente | **I7** |
| STOP vacío no detiene antes del envío | Revisión independiente | **I8** (`-e`) |
| El incidente sobrescribe el motivo del STOP | Revisión independiente; Codex tdd revocación | **I8** (`halt` conserva) |
| `! grep` sin `|| false` no comprueba nada | Revisión independiente | Convención de los tests nuevos: toda negación lleva `|| false` |
| Ramas subidas con bats en rojo | Revisión independiente | Proceso: no se sube con rojo; tests (commit 2) y código (commit 3) en la misma rama |

## Consecuencias que la operadora debe conocer

1. **Re-sync y Codex exacto.** `run` re-sincroniza la rama con main antes de fusionar (modo serie): el
   head cambia y el recibo de Codex deja de valer (`codex_obsoleto`, la PR se aparca). Tier 4 ya
   funcionaba así; ahora lo hacen todos los tiers. En modo cola no hay re-sync y la cabeza no cambia.
   Dos lecturas posibles: un run en serie solo fusiona PR cuyo head ya está al día de main, o Codex
   revisa tras el último merge. No se resuelve aquí: queda como decisión operativa, sin tocar el criterio.
2. **Un test existente cambia de valor.** `test-merge-sprint-external.bats` «rechaza revisión humana si
   cualquier check-run no termina en success» inyecta `neutral`. Los bats independientes de Codex
   fijan que `ci_full` acepta `neutral` y `skipped` (estados verdes de GitHub). Los dos choques no
   pueden coexistir: el test existente pasa a inyectar `cancelled`, con la misma aserción (`status 3`) y
   título corregido. Es la única aserción preexistente cuyo caso cambia; queda dicho aquí.
3. **Un doble de los bats de Codex gana un stub.** `test-merge-sprint-codex.bats`, caso de
   `merge_at`, extrae la función aislada y ahora llama a `external_ok`: se añade
   `external_ok() { return 0; }` junto a los demás dobles. Las aserciones no cambian.
4. Los ejecutores privados quedan fuera (tabla anterior).

## Enmienda de `docs/rules/domain/autonomous-safety-merge-sprint.md`

Decisión de la operadora del 2026-12-10: Codex en todos los tiers. Se aplica en este mismo commit:

- «Revisión»: «otro proveedor solo se exige al OK externo de tier 4» pasa a «**todo PR del manifiesto
  exige APPROVE de Codex sobre el SHA exacto que se fusiona**; el juez Claude no lo sustituye».
- «Ejecución»: líneas nuevas para I1 (revalidación junto al efecto), I3 (CI fail-closed) y I6/I7
  (incidente tras revocar).
- «Tier 3/4», tier 4: «OK de parte tercera sobre el SHA» se mantiene; Codex ya no es exclusivo de él.
- Eventos de parada: «incidente: fusión completada tras revocación» (parar, `exit 5`, informe).
- Límite declarado: la orden ya enviada no se cancela.

## Ajustes surgidos al implementar (2026-12-11)

Detalles que el diseño no fijaba y que la implementación resolvió; los tests los cubren.

1. `INCIDENT` lleva `kind=fusion_tras_revocacion` y `reason=<motivo íntegro>` (p. ej. `grant_revocado`, o
   `stop: <primera línea del STOP>`). `chain_append` escribe con `ensure_ascii=False` para que el motivo, con tildes,
   figure literal en el ledger; las líneas anteriores siguen verificando (el hash es sobre el texto de cada línea).
2. Un STOP que escribió este mismo run (`halt`, variable `HALTED`) no es revocación. Sin esto, una anomalía propia
   (`cola_head_distinto`) registraba como incidente y como MERGED una fusión que debe quedar sin registrar.
3. `queue_abort` solo registra MERGED e INCIDENT si hay pérdida de autoridad; sin ella se reconcilia en el siguiente
   run por F5, como antes.
4. `MERGE_SENT` es de mejor esfuerzo (aviso por stderr si no se escribe): el rastro duradero del envío es la
   reserva F5 `submitted`, y `post_send_check` usa `SENT_PRS` (memoria del run).
5. Dobles de `gh` de las suites antiguas: sirven la cabeza con `codex_receipt` (recibo de Codex sobre esa cabeza;
   `CODEX_FIXTURE=0` lo apaga); `gh pr checks` sale siempre con código 0 y los ganchos van a `/dev/null`; el patrón
   `*mergeQueue*` capturaba la mutación `enqueuePullRequest` (contiene `mergeQueueEntry`) y ocultaba el encolado en
   dos suites nuevas: pasa a `*"mergeQueue(branch"*`.
6. La enmienda de `autonomous-safety-merge-sprint.md` sigue marcada como pendiente de aplicarse con el parche.
