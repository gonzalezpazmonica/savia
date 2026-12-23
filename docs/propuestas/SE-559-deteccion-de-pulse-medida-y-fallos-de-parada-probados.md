---
id: SE-559
title: "SE-559 — Detección de Pulse medida y fallos de parada probados"
status: APPROVED
priority: P2
developer_type: agent-single
created: 2026-12-07
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-498, SE-518]
origin: "Propuesta externa de la operadora, 2026-12-07, analizada el mismo día. Decisión de la operadora por pregunta interactiva el 2026-12-07: medir y mapear, sin reabrir specs retiradas ni añadir escucha de red. Solo spec, sin implementar."
timeline:
  - from: "2026-12-07"
    learned: "2026-12-07"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-07"
  - from: "2026-12-09"
    learned: "2026-12-09"
    value: "APPROVED"
    source: "operadora, decisión por pregunta interactiva a la orquestadora, 2026-12-09"
---
# SE-559 — Detección de Pulse medida y fallos de parada probados

> **Estado: APPROVED (2026-12-09). Implementación por slices; S0 = P1 y P2.** Una medición y un mapeo de pruebas, con un máximo de tres tests nuevos. No reabre SE-493 ni SE-513, no cambia Pulse y no añade escucha de red.

## Problema

Una propuesta externa de la operadora (2026-12-07) sostiene que un mecanismo de entrega por empuje bajaría mucho la latencia de detección frente a un sondeo periódico. Su cifra es aritmética por construcción: con sondeo cada cierto intervalo, el p95 tiende al intervalo, y el ahorro se calcula contra un comparador que ella misma llama deficiente. No sirve para decidir. Deja dos preguntas legítimas:

1. **¿Cuánto tarda de verdad Pulse en detectar un cambio?** Pulse (SE-518) corre cada pocos minutos, sin modelo en el camino crítico. Nadie ha medido si ese intervalo cuesta algo real.
2. **¿Están probados los fallos de parada y entrega?** La propuesta trae una matriz de fallos: caída antes o después de confirmar, mismo identificador con contenido distinto, mensaje venenoso, reloj desviado, disco lleno, revocación concurrente con ejecución, concesión caducada, retroceso a un componente retirado, sin modelo, sin red. SE-498 y SE-518 tienen casos negativos, pero no consta cuáles de esa matriz están cubiertos. Un grep vacío no prueba que falte un test: hay que mapear.

## Alcance S0

### P1. Latencia de detección medida

Informe de Labs, solo lectura, con PR en borrador que fusiona la operadora:

- Tiempo entre «trabajo terminado / CI en verde / propuesta fusionada» y la primera acción de Pulse: p50, p95 y p99.
- Se excluyen explícitamente las esperas por cuota y por CI: no son latencia de detección.
- Número de pasadas sin efecto.
- Fuente y rango de fechas declarados. Los registros de Pulse son privados de la instalación: solo se publican agregados.
- Si ningún caso medido pierde valor por esperar el intervalo actual, la conclusión es «mantener el sondeo» y se cierra.

### P2. Matriz de fallos contra pruebas existentes

- Tabla caso a caso de los cinco grupos de la matriz externa contra `tests/` (los `test-se498-*` y `test-se518-s0.bats`) y los criterios de aceptación de SE-498 y SE-518: «existe» (con fichero o criterio), «no existe» o «no aplica» (con motivo).
- **Como máximo 3 tests nuevos**, solo para huecos con riesgo real: cada uno falla sobre el código actual y pasa tras el arreglo; un test que ya pasa no se añade.
- Si un caso revela un defecto real, su arreglo es un slice propio con revisión humana del PR concreto (SE-498 es P0).

## Lo que no se hace

- No se reabre SE-493 ni SE-513: la propuesta no aporta consumidor nuevo ni pérdida observada.
- No se añade escucha de red ni webhooks entrantes: SE-518 decidió (escenas E8 y E9) que Pulse no escucha en la red.
- No se cambia el intervalo ni otra propiedad de Pulse sin una enmienda de SE-518 que apruebe la operadora.

## Consumidor

SE-518 (decisión sobre el intervalo), la sesión de coste por turno (S26) con el informe de latencia, y el kernel de SE-498 y la revisión de graduación (S27) con la tabla. Encaja en S23; no abre fase de autoridad nueva.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El informe de latencia declara la fuente y el rango de fechas, y excluye las esperas por cuota y por CI.
- **AC-2.** Da p50, p95 y p99 con n visible; con n insuficiente, declara «inconcluyente».
- **AC-3.** La tabla cubre los cinco grupos de la matriz y cada fila cita fichero de test o criterio, o dice «no aplica» con motivo.
- **AC-4.** Cada test nuevo falla sobre el código actual en un caso que demuestra el hueco y pasa tras el arreglo.

Casos negativos:

- **AC-5.** Lo publicado contiene solo agregados: ni contenido de los registros, ni identificadores de PR o de personas, ni rutas de instalación.
- **AC-6.** No hay más de 3 tests nuevos; un test que ya pasa sin cambio no se añade.
- **AC-7.** Ningún test nuevo debilita un guard de política ni cambia el umbral de un gate.
- **AC-8.** Ninguna línea propone infraestructura nueva ni escucha de red; un cambio va como enmienda de SE-518 y espera a la operadora.
- **AC-9.** Con los registros ausentes o vacíos, la medición devuelve «sin datos», no cero.
- **AC-10.** La medición no modifica ningún registro ni la configuración de Pulse.

## Esfuerzo

S para la medición y el mapeo; M solo si el mapeo revela un defecto real (su arreglo es otro slice).

## Riesgos

- **Falsa cobertura.** Un mapeo con todo «existe» sin leer los tests. Mitigación: cada fila cita fichero o criterio; el revisor comprueba una muestra.
- **Tocar autoridad.** SE-498 es P0. Mitigación: máximo 3 tests, sin código de producción, y cualquier defecto va a un slice con revisión humana.
- **Reabrir lo retirado.** Mitigación: sección «Lo que no se hace» y AC-8.

## Fuera de alcance

- Mecanismos de empuje, brokers o adaptadores de eventos.
- Cambios en los contratos de eventos de Pulse (solo con un defecto observado, como enmienda de SE-518).
- Nuevo libro de efectos o admisión duradera.
- Cambios en avisos o tarjetas de Soul: necesitarían escenas confirmadas (SE-505) y son otra spec.

## Dependencias y relación

- Depende de que el kernel de SE-498 y las pasadas de SE-518 estén en main (lo están).
- Los casos de revocación concurrente se limitan a lo implementado mientras el rediseño de SE-498 R7 siga aparcado.
- No toca a una persona: no necesita escenas ni prototipo (SE-505).

## Resultado S0 (2026-12-09)

- **P2 hecho:** matriz en `docs/specs/assets/SE-559-mapa-de-fallos.md`. Un hueco real (H1, escritura corta en el ledger de Pulse) y 0 tests añadidos; el test y su arreglo van en un slice propio con revisión humana.
- **P1 hecho (2026-12-09):** medido con el latido real de Pulse en local (`scripts/pulse-latencia.py`, solo lectura, sin escucha de red). Método y datos en `docs/specs/assets/SE-559-latencia-pulse.md`. Ventana estable (desde 2026-12-02): n=850, p50 167 s, p95 587 s, p99 601 s; incluyendo la parada del temporizador del 29-11 al 01-12: n=1219, p50 256 s, p95 8625 s, p99 9399 s. Cuota excluida; los tramos CI y fusión no tienen evento en el ledger («sin datos»). Presupuesto de tests: 3 de 3 usados (`tests/bats/se559-latencia-pulse.bats`); el test de H1 necesitará una enmienda del presupuesto o un slice propio.
- **H1 cerrado (2026-12-23):** el arreglo y sus pruebas entraron en `main` con la auditoría externa de Pulse (PR #1836); ya no hace falta la enmienda. Este slice conecta esas pruebas a CI desde `tests/bats/se518-s1-pulse.bats`.

### Evidencia por criterio

| AC | Evidencia |
|---|---|
| AC-1, AC-2 | `docs/specs/assets/SE-559-latencia-pulse.md` («Método», «Datos»); `scripts/pulse-latencia.py`; `tests/bats/se559-latencia-pulse.bats`, tests 1 y 2. Los tramos de CI y fusión quedan «sin datos»: el ledger no los registra |
| AC-3 | `docs/specs/assets/SE-559-mapa-de-fallos.md`, cinco grupos |
| AC-4 | Los tres tests de latencia, sobre una herramienta que no existía; `H3EscrituraParcial` falla sin el arreglo y pasa con él |
| AC-5 | Test 2 (la salida no lleva ids ni rutas); los dos informes publican los datos medidos solo como agregados. La exclusión de identificadores se refiere a esos datos: la PR #1836 y el commit que cita el mapa son referencias a cambios públicos de este repo, no salen del ledger |
| AC-6, AC-7 | 3 tests nuevos; ningún guard ni umbral tocado |
| AC-8 | Sin infraestructura ni escucha de red |
| AC-9, AC-10 | Tests 1 y 3 |
