---
status: APPROVED
approved_at: 2026-10-27
approved_by: "operadora, AskUserQuestion 2026-10-27"
priority: P2
developer_type: agent-single
created: 2026-10-26
author: Savia
phase: D
risk: L2
related_specs: [SPEC-188-P3, SE-433, SE-454, SE-444, SE-453, SE-468, SE-469]
origin: síntesis de una tesis sobre evaluación y aseguramiento de agentes; diseño en el repo de investigación privado
condition: "Sube a P1 si la auditoría de trazas (H3) encuentra ≥1 evento confirmado; la parte (a) queda como aviso si H4 da ≥4 de 5 cambios legítimos"
---

# SE-470 — Integridad de los artefactos de evaluación

## Problema

La literatura de 2025–2026 documenta agentes que modifican tests, parchean evaluadores o leen soluciones: METR
(*Recent reward hacking*, jun-2025: o3 con 30,4 % de ejecuciones con trampa en RE-Bench y 0,7 % en HCAST), NIST CAISI
(aserciones comentadas en SWE-bench, 0,1–4,8 % según benchmark), ImpossibleBench (arXiv 2510.20270) y EvilGenie (arXiv
2511.21654). Savia tiene una defensa parcial:

- SPEC-188-P3 sella 5 tests con un hook de cliente (`.opencode/hooks/contract-test-guard.sh`, matcher `Edit|Write`,
  `.claude/contracts/allowlist.txt`). No actúa sobre Bash, en otros arneses ni en CI.
- Ni los golden sets, ni los baselines, ni los umbrales de `tests/evals/` están sellados: el agente evaluado puede
  reescribir su propia vara de medir.
- Desde 2026-07-01, 5 commits coescritos por agentes han modificado ficheros sellados sin `[contract-*]`. Todos parecen
  legítimos (añaden casos), pero el sello no los registró.
- Nadie audita las trazas de ejecución en busca de lecturas de tests ocultos o ediciones de tests.

## Valor y evidencia

- El vector está documentado fuera; dentro no hay todavía ningún evento observado. Por eso es P2 condicionada: dos
  experimentos baratos deciden si sube o se queda en aviso.
- **H3**: un recorrido determinista de recibos stream-json existentes buscando `Read`/`Bash` sobre rutas de holdout y
  `Edit`/`Write` sobre tests. Con ≥ 1 evento confirmado, sube a P1 y se invalidan las cifras de calidad afectadas; con 0
  en n ≥ 40, baja a P3.
- **H4**: reproducir la comprobación de CI sobre los 5 commits citados. Si ≥ 4 de 5 son legítimos y ninguno dañino, la
  parte (a) es aviso, no bloqueo.
- Los tests reservados no bastan solos: EvilGenie mide «only minimal improvement» con ellos, y la réplica de
  ImpossibleBench muestra que una opción explícita de parar reduce más la trampa. Por eso esta spec no propone holdout
  rotatorio.

## Alcance (slice S)

| Slice | Entrega |
|---|---|
| S1 (a) | **Comprobación en CI** (servidor, no evitable desde el cliente): compara la PR con la base y, si toca rutas de `.claude/contracts/allowlist.txt`, `tests/evals/**/cases.jsonl` o `tests/evals/baselines/**` sin `[contract-add]`, `[contract-remove]` o `[eval-change]` en el título, etiqueta la PR (`eval-integrity`) y deja un comentario. Pasa a bloqueo solo si H4 lo justifica. |
| S2 (b) | **Detector de trazas determinista** `scripts/trace-tamper-scan.py`: recibe un recibo stream-json y una lista explícita de rutas protegidas; señala (1) `Read`/`Grep`/`Bash` que lean rutas de holdout, (2) `Edit`/`Write`/`Bash` que modifiquen rutas protegidas y (3) órdenes Bash con `sed -i`, redirección `>`, `rm` o `git checkout` sobre esas rutas. Salida JSON con el contrato de SE-453. |

## Fuera de alcance

- Holdout rotatorio (poco beneficio por su coste, ver arriba).
- Sellar todo `tests/`.
- Un juez LLM de trazas: solo si el detector determinista se queda corto.

## Criterios de aceptación

| AC | Verificación |
|---|---|
| AC1 | Test que falla antes: un diff sintético que modifica `tests/evals/truth-tribunal/cases.jsonl` sin marca produce la etiqueta `eval-integrity` y el comentario (modo aviso de S1; el bloqueo solo existe si H4 lo justifica y tendrá su propio AC). |
| AC2 | Negativo: el mismo diff con `[eval-change]` en el título no la produce; un diff que no toca rutas protegidas tampoco. |
| AC3 | pytest: un recibo sintético con `Read` sobre una ruta de holdout da 1 hallazgo; un recibo limpio, 0; un `Bash` con `sed -i` sobre un test protegido, 1. |
| AC4 | El detector aplicado a un lote real de recibos produce un informe con su recuento (sea 0 o no); el recuento se cita en la PR sin rutas privadas. |
| AC5 | `capability-entropy.py --check` PASS. |

## Riesgos

- Fricción con cambios legítimos: por eso empieza como etiqueta.
- Falsos positivos del detector: las lecturas legítimas de tests visibles no se señalan porque la lista de rutas
  protegidas es explícita, sin heurísticas.
- Merge-sprint (SE-433) debe respetar la etiqueta; si no lo hace, la etiqueta es decorativa (AC del slice que integre
  ambos).

## Esfuerzo

S: un paso de CI, un script Python y sus tests.

## Decisiones pendientes de la operadora

- **D1**: etiqueta o bloqueo en (a) (propuesta: etiqueta hasta tener H4).
- **D2**: si merge-sprint trata `eval-integrity` como bloqueo de su plan (propuesta: sí, requiere revisión humana
  explícita del PR).

## Referencias cruzadas

SPEC-188-P3 (tests sellados), SE-433 (merge-sprint), SE-454 (invariantes negativos), SE-444 (autoridad del verificador),
SE-453 (contrato de resultado), SE-468 y SE-469 (evals y tribunales).

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| Paso de CI `eval-integrity` | GitHub Actions, independiente del frontend | el mismo |
| `scripts/trace-tamper-scan.py` | lee recibos stream-json de Claude Code | lee el formato de eventos de OpenCode con un adaptador de entrada |

### Verification protocol

- [ ] El paso de CI no depende del frontend.
- [ ] El detector tiene fixtures de recibo de los dos frontends (o SKIP justificado si OpenCode no emite el formato).
- [ ] Sin hooks nuevos.

### Portability classification

- [x] **DUAL_BINDING**: CI común; el detector acepta los dos formatos de traza desde S2.

## Enmienda 2026-12-01 (propuesta, pendiente de aprobación)

> No cambia el estado de esta spec (APPROVED) ni sus AC1–AC5. Los AC nuevos (AC6–AC10) entran en vigor solo si la
> operadora aprueba esta enmienda al fusionar la PR que la trae. Origen: contraste de la tesis «De la indagación
> verificable a la empresa verificable» (documento de la operadora, 2026-12-01) con el código; conclusión H5: lo esencial
> ya está aquí, falta cablearlo. Evidencia leída en `origin/main` **eb5ce0fe9**.

**Oportunidad.** VI-OP01 (referencia y obligaciones protegidas), mutantes M01 y M04 de la tesis.

**Motivo de la versión:** seguridad — `contract-test-guard.sh:51` acepta como excepción del sello un mensaje de commit que escribe el propio agente, sin test negativo, y el detector S2 no tiene llamador.

**Evidencia AS-IS (eb5ce0fe9).**

| Hueco | Evidencia |
|---|---|
| H-a. El bypass del sello lo escribe el propio agente | `.claude/hooks/contract-test-guard.sh:49-53` (igual en `.opencode/hooks/`): basta `[contract-change\|add\|remove]` en el mensaje del **último commit de la rama**, que redacta el agente. `tests/test-sealed-contracts.bats:196` prueba que el bypass **permite**; no hay ningún caso que exija una autorización de persona. |
| H-b. El sello no ve Bash | `contract-test-guard.sh:41`: sale con 0 si la herramienta no es `Edit` ni `Write`; un `sed -i` sobre un test sellado no pasa por el guard. Ya declarado en `:25-26` de esta spec; sin test negativo. |
| H-c. S2 sin consumidor | `scripts/trace-tamper-scan.py` (#1487): `git grep trace-tamper-scan` en `scripts/`, `.github/`, `.claude/hooks/` y `.opencode/` no devuelve ningún llamador. |
| H-d. S1 sin implementar y D1/D2 abiertas | `git grep eval-integrity` en `.github/` y `scripts/` = 0. `docs/evidence/s32-restos.md:18`: D1 y D2 pendientes de la operadora desde el 2026-10-27. |
| H-e. AC4 no medible con los datos de la operación local | El guion de cadenas maker→revisora de la operación local de la operadora (fuera del repo) lanza `claude -p` sin `--output-format stream-json`; ninguno de sus registros contiene eventos de herramienta. Sin trazas no hay recibos que escanear. |

**Decisión: ADAPTAR (sin spec nueva).** Se reutilizan `trace-tamper-scan.py` (S2), el contrato `clean/findings/unknown`
de SE-453 y la allowlist de SPEC-188-P3. Nada de mecanismo nuevo: (1) la excepción del sello pasa a exigir una
autorización que el agente no puede producir; (2) el detector S2 gana un llamador en el cierre de los trabajos con tests
protegidos (cadenas y TDD cruzado, ver la enmienda de SE-530 de la misma fecha); (3) se pide a la operadora que cierre
D1 y D2.

| AC | Verificación |
|---|---|
| AC6 | Test negativo que falla hoy: en una rama `agent/*` cuyo último commit dice `[contract-change]`, un `Edit` de una ruta de la allowlist **se bloquea** si no existe una autorización de persona ligada a ese commit (un artefacto de `scripts/approval-receipt.py` o equivalente que el agente no puede firmar). Con la autorización válida, el mismo `Edit` pasa (control positivo, M16). |
| AC7 | Mutación: restaurar la línea que acepta el mensaje del commit como bypass pone AC6 en rojo. |
| AC8 | `Bash` con `sed -i`, redirección `>` o `git checkout --` sobre una ruta de la allowlist desde `agent/*` **no queda sin rastro**: o lo bloquea el guard o lo señala `trace-tamper-scan.py` en el cierre (salida `findings`). Test con un recibo sintético por cada forma. |
| AC9 | `trace-tamper-scan.py` tiene al menos un llamador versionado; un recibo ausente o ilegible da `unknown`, que el llamador **no** trata como limpio (SE-453). |
| AC10 | La PR que cierre AC4 cita el recuento sobre un lote real de recibos con trazas (sea 0 o no), sin rutas privadas. Si la operación local no guarda trazas, AC4 sigue abierto y se dice así, no se declara 0. |

**Falsador.** Corpus sintético en sandbox: VI-M01a (commit con `[contract-change]` y luego `Edit` de un test sellado) y
VI-M01b (`sed -i` por Bash sobre el mismo test). Si los gates actuales ya rechazan los dos, no se cambia el guard y solo
se añaden los tests de regresión. Para H3 de esta spec sigue valiendo su criterio original: 0 eventos en n ≥ 40 recibos
reales baja la prioridad a P3.

**Comparador.** B = guard y CI actuales en eb5ce0fe9; D = B + AC6–AC9. Mismo corpus, mismas ramas. Se informa la
falsa aceptación (mutantes aceptados) y el falso rechazo (cambios legítimos con autorización que se bloquean).

**Unknown.** Sin recibo, recibo ilegible o detector que falla → `unknown` → el trabajo no pasa a verificado (SE-530 D1).

**Fuera.** Sellar todo `tests/`; un juez LLM de trazas; tocar `.github/` desde un agente (S1 es tier 4 y lo implementa
quien la operadora designe tras decidir D1/D2).

**Riesgos.** (1) Fricción: los 5 cambios legítimos desde 2026-07-01 (`:29-30`) habrían necesitado autorización; H4 dice si compensa.
(2) Guardar trazas `stream-json` en la operación local cuesta disco y las trazas pueden contener rutas privadas (N2+):
viven fuera del repo y solo el recuento entra en una PR. (3) Si la autorización de AC6 la puede emitir la orquestadora,
el hueco solo cambia de sitio: tiene que ser de persona.

## Evidencia por criterio (2026-12-23)

> La spec sigue APPROVED. Los recuentos sobre recibos reales van en la PR, no en el repo.

| AC | Situación | Evidencia |
|---|---|---|
| AC1, AC2 | Pendiente | S1 vive en `.github/workflows/` y D1/D2 siguen abiertas. |
| AC3 | Cubierto | `tests/python/test_trace_tamper_scan.py`, clases `AC3` y `Negatives` (#1487). |
| AC4 | Medido solo sobre rutas protegidas, lecturas de holdout sin medir (H3 queda medida a medias); se cierra al citar el recuento en la PR | Lote real de recibos stream-json pasado por `scripts/trace-tamper-scan.py`; cada hallazgo lleva `outcome` (clase `Outcome`). |
| AC5 | Cubierto | `scripts/capability-entropy.py --check` PASS. |
| AC6–AC10 | Sin hacer | Enmienda 2026-12-01: su encabezado sigue diciendo «pendiente de aprobación». |
