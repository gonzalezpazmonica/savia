---
id: SE-551
title: "SE-551 — Selector de suites e inventario de las suites que la CI de PR no ejecuta"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-550, SE-362]
origin: "Hallazgos del 2026-12-03 en la PR #1781 (una suite nueva de tests/bats/ que la propia PR cambia no entra en la selección) y en la revisión de pasos de ci.yml (suites en tests/python/ y tests/*.bats que solo corren en la nocturna salvo paso explícito). Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora, 2026-12-03"
---
# SE-551 — Selector de suites e inventario de las suites que la CI de PR no ejecuta

> **Estado: PROPOSED. No implementada.** Cierra dos huecos: una pieza cambiada sin tocar su test no dispara su suite (el caso de la suite cambiada ya lo cubre #1788), y varias suites, algunas de piezas de autoridad, solo corren en la suite nocturna.

## Problema

La CI de PR no ejecuta todo lo que hay en el repositorio. Dos mecanismos lo causan.

**1. El selector elige lo que la PR cambia solo desde #1788; queda el hueco inverso.** `scripts/ci-select-bats.sh` mira los ficheros cambiados y consulta `tests/bats/.deps.json` (`mappings`, `dir_rules`, patrones y `core_tests`), que la CI regenera en cada ejecución (`bash scripts/ci-bats-deps.sh --generate`, `ci.yml`) a partir de las referencias de cada test y de `tests/bats/.deps-rules.yaml`. El generador mapea fichero referenciado → test, nunca test → sí mismo. La PR #1781 lo mostró: su suite nueva (`tests/bats/test-ci-bats-sombra.bats`, 27 tests) no entró en la selección. Esa premisa quedó corregida en `main` por la PR #1788: `scripts/ci-changed-suites.sh` lista las suites `.bats` y `tests/python/test_*.py` que la PR añade o modifica, `ci-select-bats.sh` autoselecciona las de `tests/bats/` y `scripts/ci-run-suites.sh` ejecuta el resto (un skip cuenta como fallo). Lo que sigue abierto es el caso inverso: una PR cambia la pieza (código fuente) y no toca su suite, y esa suite no está mapeada en `.deps.json` ni tiene paso en `ci.yml`. Una pieza cambiada sin tocar su test no dispara su suite.

**2. Hay suites fuera del selector.** El selector solo conoce `tests/bats/` (150 ficheros). Existen unas 780 suites `tests/*.bats` y suites `tests/python/` que el selector no elige. Algunas corren en la CI de PR porque `ci.yml` tiene un paso explícito para ellas (p. ej. `python3 -m unittest tests/python/test_dome_guard.py`, `test_approval_receipt.py`, `test_merge_sprint_policy.py`). Las demás solo corren en la suite nocturna (`nightly-full-bats.yml`). Caso concreto: los tests de `workflow-hmac-check` (`scripts/workflow-hmac-check.py`, pieza de autoridad) viven según el hallazgo en `tests/python/` y no tienen paso en `ci.yml`: un fallo en ellos no pararía el check obligatorio. Dato a verificar antes de implementar: en `origin/main` de hoy existe el guion y no se ven esos tests (`tests/python/test_workflow_hmac_check*` no aparece); pertenecen a una rama aún no fusionada. El paso de D4 se escribe cuando lleguen, y el glob que falla en vacío evita que quede apuntando a nada. Lo mismo ocurre con las suites de lints en `tests/*.bats`.

La consecuencia es la misma en los dos casos: un cambio en una pieza de autoridad puede fusionarse con su suite en rojo y enterarse a la mañana siguiente. Cada suite fuera de la CI de PR es una garantía que existe en el repositorio y no en el gate.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 9:00, una PR cambia un guion de una pieza de autoridad y no toca su suite, que no está mapeada en `.deps.json` ni tiene paso en `ci.yml`. El check obligatorio sale verde y la suite solo corre de noche. (El caso de una suite nueva o modificada que `.deps.json` no conoce ya lo cierra #1788: esa suite corre.)
2. Son las 10:30, una PR cambia `scripts/workflow-hmac-check.py` y rompe un caso de `tests/python/test_workflow_hmac_check*.py`. El check obligatorio sale verde. La nocturna lo detecta 14 horas después, con otras fusiones encima.
3. Son las 12:00, el operador pregunta «¿qué suites protegen esta pieza?». Hoy no hay un sitio donde mirar: hay que cruzar `ci.yml`, `.deps.json` y la nocturna a mano.
4. Son las 15:00, un agente añade una suite para una pieza de autoridad y olvida el paso de `ci.yml`. Un control en la PR falla y dice «esta suite no corre en PR: añade paso o declara motivo».
5. Son las 17:00, el operador decide que una suite pesada solo debe correr de noche. Lo declara en el inventario con motivo; el control acepta la excepción visible y no la silenciosa.

### Palabras de la persona

Pendiente. Se copiará la cita literal del operador, con fecha, tras la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

### Qué SÍ será

- Un inventario de suites con dueño y paso de CI.
- Un control que falla cuando una suite de una pieza de autoridad no corre en PR y no está declarada como excepción con motivo.
- Un paso explícito para `test_workflow_hmac_check*`.

### Qué NO será

- No sube el umbral ni reduce el modo FULL del selector.
- No mueve la suite nocturna ni la sustituye.
- No convierte toda suite en suite de PR: lo que debe ser solo nocturno se declara así, con motivo.

## Diseño propuesto

### D1. Un test cambiado siempre corre

Ya implementado en `main` por la PR #1788 (`scripts/ci-changed-suites.sh`, `scripts/ci-run-suites.sh` y el paso de `ci.yml`): una suite cambiada o renombrada corre siempre, una borrada se ignora, y el tope de FULL (30 %) cuenta las añadidas. Esta spec no lo reimplementa. Lo que añade sobre D1 es el caso restante: la pieza cambia sin tocar su test. Lo cubre el inventario de D2 (cada suite declara su pieza) y el control de D3, que falla si una suite de una pieza de autoridad no tiene paso de PR.

### D2. Inventario de suites

Un fichero versionado `config/suites-inventory.json` con una entrada por suite:

- `path`, `owner` (rol o pieza, no persona), `piece` (la pieza que protege), `authority` (true/false: pieza de autoridad según `docs/rules/domain/`), `ci_step` (nombre del paso de `ci.yml` o `selector` o `nightly-only`) y, si es `nightly-only`, `reason` obligatorio.

Un generador `scripts/suites-inventory.py --check` recorre `tests/` y los pasos de `ci.yml`, y compara con el inventario. No decide dueños: los propone y una persona los confirma.

### D3. Control que falla

`python3 scripts/suites-inventory.py --check` (en `validate-ci-local.sh` y en la CI de PR) falla si:

- una suite existe en `tests/` y no está en el inventario;
- una suite con `authority: true` tiene `ci_step: nightly-only`;
- una suite declara un `ci_step` que no existe en `ci.yml` o en el selector;
- una suite de autoridad (`authority: true`) con `ci_step: selector` no tiene su pieza mapeada a la suite en `tests/bats/.deps.json` (o un paso explícito en `ci.yml`): sin mapeo, cambiar la pieza no dispara la suite;
- una excepción `nightly-only` no lleva `reason`.

Fail-closed: inventario ilegible, `ci.yml` ilegible o error del generador es fallo, nunca «sin hallazgos».

### D4. Paso explícito para workflow-hmac-check

Un paso en `ci.yml` que ejecuta `python3 -m unittest` sobre los ficheros `tests/python/test_workflow_hmac_check*.py` (la lista se calcula con un glob y falla si el glob no encuentra ficheros, para que un renombrado no lo deje vacío). Cambiar `ci.yml` es acción de la orquestadora o del operador con revisión humana (SE-362); esta spec solo lo propone.

### D5. Primera pasada del inventario

La primera ejecución produce un informe, no una lista final: cuántas suites hay, cuántas tienen paso de CI de PR, cuántas son solo nocturnas, cuántas de ellas son de autoridad. Ese número decide el ritmo; no se asume.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Regresión de #1788: una PR de prueba que añade `tests/bats/test-x.bats` sin entrada en `.deps.json` ve esa suite en la selección y la ejecuta (comprobado con `ci-select-bats.sh --base`); sigue siendo así tras esta spec.
- **AC-2.** Una PR de prueba que cambia solo el código de una pieza de autoridad (`authority: true`) o de una pieza cuya suite tiene paso explícito en `ci.yml`, sin tocar la suite, ejecuta esa suite en la CI de PR (el caso que #1788 no cubre). Solo quedan fuera de esta promesa las suites no de autoridad declaradas `nightly-only` con motivo, o las no de autoridad cuyo selector no tiene mapeo en `.deps.json`: D3 no las fuerza a PR. Una suite de autoridad nunca queda fuera: D3 exige su mapeo o su paso.
- **AC-3.** `suites-inventory.py --check` sobre el repositorio con el inventario completo sale 0 y lista las excepciones nocturnas con su motivo.
- **AC-4.** Con los tests de `workflow-hmac-check` ya en main, un fallo introducido en `scripts/workflow-hmac-check.py` pone en rojo el check de PR, no solo la nocturna.

Casos negativos:

- **AC-5.** Una suite nueva sin entrada en el inventario hace fallar el control, con el nombre de la suite en el mensaje.
- **AC-6.** Una suite de autoridad marcada `nightly-only` hace fallar el control aunque tenga `reason`.
- **AC-7.** Una excepción `nightly-only` sin `reason` hace fallar el control.
- **AC-8.** El glob de D4 sin ficheros hace fallar el paso (no pasa en vacío).
- **AC-9.** `ci.yml` o el inventario ilegibles: el control falla, no sale 0.
- **AC-10.** D1 no puede silenciar una suite roja: una suite cambiada que falla pone en rojo la PR (prueba con una suite deliberadamente rota en una rama de prueba).

## Slice S0 — Prototipo navegable

prototipo: salida de `suites-inventory.py --check` sobre el repositorio actual (sin cambiar nada): recuento por categoría y lista de las suites de autoridad que hoy solo corren de noche.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Reescribir el selector o el grafo de dependencias de `.deps.json`.
- Mover suites entre carpetas.
- Repartir las suites en grupos paralelos (SE-550).
- Decidir qué piezas son de autoridad: se toma de las reglas existentes; si falta una, se pregunta.

## Riesgos

- **Más minutos de CI.** Cada suite añadida a PR cuesta. Mitigación: S0 mide antes; las excepciones nocturnas con motivo existen.
- **Inventario que se pudre.** Un fichero mantenido a mano se desfasa. Mitigación: el control falla si no coincide con `tests/` y `ci.yml`.
- **Dueños inventados.** El generador propone, la persona confirma; no se rellenan dueños por suposición.
- **Núcleo de autoridad.** Toca `ci.yml` y el selector. Revisión humana de la PR concreta (SE-362).

## Preguntas para la operadora

1. **¿Qué se hace con las suites de autoridad que hoy solo corren de noche?**
   - A. Pasarlas todas a la CI de PR, aunque suba el tiempo (recomendada para las de autoridad).
   - B. Pasar solo las que protegen gates y guards, y el resto con motivo.
   - C. Mantener la nocturna y avisar por la mañana.
2. **¿Dónde vive el dueño de cada suite?**
   - A. En `config/suites-inventory.json`, como rol o pieza (recomendada).
   - B. En la cabecera de cada suite.
   - C. No registrar dueños, solo pieza.

## Dependencias y relación

- Relacionada con SE-550: repartir en grupos no soluciona lo que el selector no elige.
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
