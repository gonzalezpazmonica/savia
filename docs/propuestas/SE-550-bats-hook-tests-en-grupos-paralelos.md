---
id: SE-550
title: "SE-550 — BATS Hook Tests en grupos paralelos: de piloto en sombra a check obligatorio"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-551, SE-362]
origin: "Piloto en sombra de la PR #1781 (seis mediciones sobre el mismo SHA). Encargo del operador del 2026-12-03: dejar las ideas en specs para que no se pierdan con la sesión. Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora, 2026-12-03"
---
# SE-550 — BATS Hook Tests en grupos paralelos: de piloto en sombra a check obligatorio

> **Estado: PROPOSED. No implementada.** Define qué falta medir y cómo cambiar el check obligatorio «BATS Hook Tests» sin dejar la cola sin informar. Cambiar un check obligatorio es decisión del operador: esta spec pregunta, no decide.

## Problema

El check «BATS Hook Tests» corre en un solo job todas las suites de hooks, guards y artefactos, en serie. Tarda 20-22 min y es el límite de la espera de cada PR. La PR #1781 añade un workflow separado, `bats-sombra.yml`, que reparte el mismo trabajo en grupos paralelos y lo compara con el job actual sobre el mismo SHA. No es obligatorio y no puede bloquear ni aprobar nada.

Evidencia del cuerpo de la PR #1781 (seis mediciones):

| hecho | dato |
|---|---|
| Equivalencia en modo dinámico | sí, en 4 mediciones (2.ª, 3.ª, 4.ª y 6.ª) con comparador corregido (SHA de la PR y SHA de fusión de #1780) |
| Tiempo de pared | 20,7 → 8,3 min al partir «fijos» en dos (fijos-a 7,3, fijos-b 7,9) |
| Minutos facturados (redondeo por job) | 21 → 26 (27 con el job de autotest); en minutos exactos 20,7 → 20,6 |
| Caso rojo (una prueba rota) | mismo veredicto (fallo), distinta cobertura: la CI para en la primera suite roja (1357 pruebas), la sombra sigue en los demás grupos (1498) |
| Modo FULL | NO VERIFICADO: en ~400 runs de PR y 40 de `push` el paso FULL salió «skipped» |
| Caso rojo con «fijos» dividido | NO VERIFICADO: solo se midió el caso verde |

Lo que no se sabe cuenta tanto como lo que se sabe. Promover un piloto cuyo modo FULL nunca se ha ejecutado a check obligatorio es apostar por lo no medido.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 10:00, el operador abre una PR de documentación. Hoy espera 21 min a que «BATS Hook Tests» termine. Con grupos paralelos esperaría unos 8-9 min. El coste: unos 5 min facturados más por ejecución.
2. Son las 11:30, una PR rompe una suite del grupo b1. La CI actual para en la primera suite roja y el autor ve un fallo; con grupos, los demás grupos siguen y el informe muestra más pruebas ejecutadas. El veredicto es el mismo; el recuento, no.
3. Son las 14:00, una PR toca tantos ficheros que el selector pide la suite completa (modo FULL). Nadie ha medido qué hace el reparto en grupos con unas 1539 pruebas. El operador no quiere descubrirlo en una PR con prisa.
4. Son las 16:00, durante el cambio del check obligatorio, la cola de fusión espera un check con el nombre antiguo que ya no existe. Sin transición, todas las PR quedan en «esperando informe» y nadie fusiona.
5. Son las 17:00, el grupo nuevo falla por una causa de infraestructura. El operador necesita volver al job único en una sola operación y sin editar suites.

### Palabras de la persona

Pendiente. No hay cita literal del operador sobre este diseño; se copiará aquí, con fecha, cuando responda a la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

Antes de pasar a APPROVED, las escenas se enseñan al operador por pregunta interactiva y se copia su respuesta literal, según `docs/rules/domain/comprehension-gate.md`.

### Qué SÍ será

- Una lista de mediciones que faltan, con criterio de éxito escrito antes de medir.
- Un camino de cambio del check obligatorio en dos pasos, con ambos checks informando durante la transición.
- Una reversión de una sola operación.

### Qué NO será

- No cambia el selector de suites (ver SE-551, que trata sus huecos).
- No cambia el contenido de ninguna suite ni baja umbrales.
- No toca la protección de `main` ni `ci.yml` desde esta spec: eso lo hace la implementación, con grant del operador.

## Diseño propuesto

### Mediciones que faltan (M1-M3)

- **M1. FULL real.** Forzar el modo FULL sobre un SHA conocido con `workflow_dispatch` (`sha` y `base` del piloto) sobre una rama de prueba, en la CI y en la sombra, y comparar con `scripts/ci-bats-sombra-compare.py`. Criterio: mismo conjunto de pruebas y resultados en verde, tiempo de pared y minutos registrados. Sin un FULL medido no se promueve.
- **M2. Caso rojo con «fijos» dividido.** Repetir el caso rojo controlado (una prueba rota y revertida con otro commit, sin force) con fijos-a y fijos-b. Criterio: el veredicto agregado es fallo, el job culpable es identificable por nombre, y el informe dice qué grupos siguieron ejecutando.
- **M3. Tres verdes más con fijos dividido.** Las seis mediciones solo tienen un verde con la división de «fijos». Criterio: tres SHA distintos con equivalencia y sin incidencias de evidencia.

Cada medición se publica en el cuerpo de la PR con enlace a los runs, igual que en #1781. Lo que no se pueda medir se marca NO VERIFICADO con motivo, nunca como cero.

### Transición sin dejar la cola sin informar (T1-T3)

1. **T1. Convivencia.** El workflow de grupos pasa a emitir un check agregado con un nombre nuevo (p. ej. «BATS Hook Tests (grupos)») y se mantiene el check antiguo. Ambos informan; solo el antiguo es obligatorio. El workflow de grupos añade en T1 el disparador `merge_group`, con el mismo invariante que `ci.yml` (sin secretos, `contents: read`, base tomada de `merge_group.base_sha`): un check obligatorio que no informa sobre el commit de grupo deja la cola parada (`.github/workflows/ci.yml`, cabecera). Duración: un número acordado de PR (propuesta: 10) sin discrepancias de veredicto.
2. **T2. Cambio de obligatorio.** Solo si el check nuevo ya ha informado sobre commits de grupo de la cola, el operador añade el check nuevo a los obligatorios y, en la misma operación, no retira el antiguo. Con los dos obligatorios, la cola siempre tiene un informe. Duración: otras N PR.
3. **T3. Retirada.** Solo si T1 y T2 no muestran discrepancias, el operador retira el check antiguo. El nombre agregado nuevo no se renombra después: un check obligatorio que cambia de nombre deja la cola esperando.

Cada paso lo ejecuta el operador (protección de rama). La implementación entrega el workflow y el procedimiento, no el cambio de protección.

### Reversión (R1)

Volver al estado anterior es: quitar el check nuevo de los obligatorios (si estaba) y borrar el workflow de grupos. Nada del job antiguo cambia durante T1-T2, así que la reversión no requiere tocar suites. El procedimiento se prueba en seco antes de T2.

### Diferencias conocidas que se documentan, no se esconden

- Con fallos, los grupos ejecutan más pruebas que el job único.
- Los grupos empiezan con disco limpio; una suite que dependa del orden o de ficheros dejados por otra saldrá en M1.
- Los minutos facturados suben porque cada grupo repite la preparación del entorno.

## Criterios de aceptación

Casos positivos:

- **AC-1.** M1 publicada: un run FULL real de la CI y otro de la sombra sobre el mismo SHA, con conjunto de pruebas y veredicto iguales, o la diferencia explicada con causa.
- **AC-2.** M2 publicada: caso rojo con «fijos» dividido; el comparador identifica el grupo culpable y la cobertura distinta.
- **AC-3.** M3 publicada: tres SHA con equivalencia y cero incidencias de evidencia.
- **AC-4.** Con el check agregado nuevo y el antiguo informando a la vez, ninguna PR de prueba queda sin informe de un check obligatorio en ningún instante del cambio.
- **AC-5.** El procedimiento de reversión se ejecuta en seco y deja el repositorio con un solo job BATS y la protección de rama como estaba.

Casos negativos:

- **AC-6.** Si un grupo no llega a ejecutarse (cancelado, omitido o timeout), el check agregado falla; nunca pasa en verde por ausencia.
- **AC-7.** Si el comparador no puede acreditar el reparto (log ausente, grupo sin resultados reconocibles), la medición se declara NO VERIFICADA y no cuenta para la promoción.
- **AC-8.** Un caso rojo en cualquier grupo, incluido fijos-a o fijos-b, produce fallo agregado.
- **AC-9.** Ningún umbral, suite ni selector se modifica para que el agregado pase (`feedback_root_cause_always`).
- **AC-10.** No se promueve mientras FULL siga NO VERIFICADO.
- **AC-11.** El check nuevo no pasa a obligatorio si no ha informado sobre al menos un commit de grupo de la cola de fusión (`merge_group`); la comprobación se hace sobre un commit de grupo real, no solo sobre una PR de prueba.

## Slice S0 — Prototipo navegable

prototipo: informe del comparador con M1 (FULL) y M2 (caso rojo con «fijos» dividido) tal como lo vería el operador, y la pantalla de protección de rama con los dos checks listados.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Cambiar el selector o dónde corren las suites que la CI de PR no ejecuta (SE-551).
- Sustituir BATS o reescribir suites.
- Reducir los minutos facturados con cachés o imágenes propias; puede ser otra spec si el coste importa.
- Cambiar la configuración de la cola de fusión más allá de que el workflow de grupos informe sobre su commit (T1).

## Riesgos

- **Falso verde por ausencia.** Un grupo que no corre y se cuenta como bueno. Mitigación: AC-6 y AC-7.
- **Coste.** +5 min facturados por ejecución en las mediciones. Si el plan de GitHub los factura, con el tope de 6 PR al día son ~30 min más al día como cota inferior: supone una ejecución por PR y la CI corre en cada push. Pregunta 3.
- **Cola sin informar durante el cambio.** Mitigación: T1-T3 con convivencia.
- **Núcleo de autoridad.** Un check obligatorio es gate. Revisión humana de la PR concreta (SE-362) y grant del operador para tocar protección.

## Preguntas para la operadora

Cada una con opciones y recomendación; ninguna se resuelve en esta spec.

1. **¿Cambiar el check obligatorio a los grupos paralelos?**
   - A. Sí, tras M1-M3 y con la transición T1-T3 (recomendada).
   - B. Sí, pero solo para PR sin FULL (el selector decide).
   - C. No: dejar el job único y archivar el piloto.
2. **¿Cuántas PR de convivencia antes de retirar el check antiguo?**
   - A. 10 PR sin discrepancias (recomendada).
   - B. 5 PR.
   - C. Una semana de calendario.
3. **¿Cuánto coste de minutos acepta?**
   - A. Hasta +30 % de minutos facturados (recomendada).
   - B. Sin aumento: solo si el coste se compensa.
   - C. El coste no importa.

## Dependencias y relación

- Parte de la PR #1781 (piloto); no la sustituye.
- Relacionada con SE-551: las suites que el selector no elige no mejoran por repartirlas en grupos.
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
