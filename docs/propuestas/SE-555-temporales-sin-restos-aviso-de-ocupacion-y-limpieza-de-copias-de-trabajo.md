---
id: SE-555
title: "SE-555 — Temporales sin restos: aviso temprano de espacio e inodos y limpieza de copias de trabajo"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L2
human_surface: true
related_specs: [SE-362]
origin: "El 2026-12-03 el tmpfs de /tmp se llenó dos veces: una por espacio, que tumbó tests, y otra por inodos (95 libres). Lo causaban restos de tests y copias de trabajo de la orquestación. Encargo del operador del mismo día. Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora; encargo integra-20261203-specs"
---
# SE-555 — Temporales sin restos: aviso temprano de espacio e inodos y limpieza de copias de trabajo

> **Estado: PROPOSED. No implementada.** Completa lo que ya existe sin duplicarlo. La causa «los tests dejan basura» la trata la PR #1712 («tests sin basura en /tmp»); esta spec no la repite. Lo que falta es enterarse a tiempo de que el disco temporal se llena y que la orquestación limpie lo suyo.

## Problema

El 2026-12-03 el sistema de ficheros temporal (tmpfs) se llenó dos veces el mismo día:

1. **Por espacio.** Se llenó y hubo tests que fallaron por «no queda espacio», no por defectos de código.
2. **Por inodos.** Quedaban 95 libres con espacio de sobra. Un tmpfs lleno de inodos falla igual que uno lleno de bytes, pero `df` en su forma habitual no lo muestra: hay que mirar `df -i`. Un fallo así se parece a cualquier otro error de escritura y se pierde tiempo buscando en el sitio equivocado.

Las causas observadas fueron dos:

- **Restos de tests.** Suites que crean carpetas temporales y no las borran, ni siquiera al interrumpirlas. Lo trata la PR #1712 (`test(dome-guard): las pruebas limpian sus temporales y fallan sin bun cuando se exige`, abierta). Complementa a #1718 (ya en main), que impide rutas fijas nuevas en `/tmp` dentro de `scripts/`. Esta spec no sustituye ninguna de las dos y no reabre su alcance.
- **Copias de trabajo de la orquestación.** Los trabajadores que orquestan tareas usan copias del repositorio (worktrees) y directorios de trabajo, y esas copias no se retiran de forma fiable al terminar el trabajador. Cada copia de repositorio son decenas de miles de ficheros: lo que antes eran bytes, aquí son inodos. Hoy la regla es que los trabajadores usen un directorio en disco, no `/tmp`; pero lo que no se limpia se acumula también en disco.

Falta lo que habría convertido los dos incidentes en un aviso: nadie mira la ocupación hasta que algo falla.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 8:30, el operador abre una sesión. El arranque muestra una línea: «temporales al 87 % de espacio, inodos al 94 %: quedan unos 400 libres; el mayor consumidor son copias de trabajo de la orquestación». No ha fallado nada todavía.
2. Son las 12:00, el operador ejecuta el doctor. Muestra espacio e inodos libres de cada sistema de ficheros temporal y de la zona de trabajo, con aviso por encima de un umbral y fallo cerca del límite. Sale con código 1 (aviso), no 2.
3. Son las 14:00, un trabajador de orquestación termina y su copia de trabajo sigue ahí. Con la limpieza, al terminar (con éxito, con fallo o interrumpido) la retira, y el aviso no aparece más tarde.
4. Son las 23:00, un trabajador se corta con una señal. La limpieza también se ejecuta en ese caso; lo que no pudo limpiar queda anotado con su ruta y su antigüedad, no se pierde.
5. Son las 8:00, un barrido propone lo que podría borrarse (copias de más de 24 h sin cambios ni ramas sin fusionar), muestra la lista y espera el visto bueno del operador. No borra por su cuenta nada con trabajo sin guardar.

### Palabras de la persona

Pendiente. Se copiará la cita literal del operador, con fecha, tras la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

### Qué SÍ será

- Un chequeo de solo lectura de espacio **e inodos** de los sistemas de ficheros temporales relevantes.
- Ese chequeo en el arranque (una línea, solo si hay aviso) y en el doctor.
- Una limpieza de las copias de trabajo de la orquestación al terminar cada trabajador, y un barrido de las que queden, con lista y confirmación.

### Qué NO será

- No duplica la PR #1712 ni arregla los restos de los tests.
- No borra nada sin confirmación del operador: ni en el arranque ni en el doctor.
- No asume una ruta concreta: los directorios a vigilar salen de la variable de entorno de temporales, del directorio de trabajo de la orquestación y de una lista configurable; nada personal en el repositorio.
- No resuelve el consumo de disco del repositorio ni de la memoria.

## Diseño propuesto

### D1. Chequeo de ocupación

`bash scripts/tmp-capacity-check.sh [--paths P…] [--warn N] [--fail N]`, solo lectura. Para cada ruta: porcentaje de espacio **y** de inodos usados (`df -P` y `df -i -P`), el mayor consumidor de primer nivel si se puede calcular rápido y una línea de estado `OK`, `AVISO` o `CRITICO`. Umbrales por defecto: aviso al 80 %, crítico al 95 %, aplicados a espacio e inodos por separado; el peor decide. Código 0/1/2. Si no puede leer una ruta, `ILEGIBLE`, que cuenta como aviso, nunca como OK. Los umbrales son configurables y su valor se justifica con los dos incidentes (un tmpfs sin inodos falla con espacio libre).

### D2. Dónde se muestra

- **Arranque** (`session-init`): ejecuta D1 solo con ruta rápida y muestra una línea solo si hay aviso o crítico. Si D1 tarda más de un segundo, el arranque lo omite y lo dice; nunca se bloquea.
- **Doctor** (`workspace-doctor.sh`): ejecuta D1 completo y lo muestra siempre.

### D3. Limpieza de copias de trabajo de la orquestación

- **Al terminar cada trabajador**, por la vía normal de la orquestación, con `trap` que cubre éxito, fallo y señales: `git worktree remove` y retirada de su directorio de trabajo bajo la zona de trabajo (nunca fuera de ella), tras comprobar que no hay cambios sin guardar ni commits sin empujar o sin una marca de fin del trabajador.
- **Barrido bajo demanda** `scripts/orchestration-workdirs-sweep.sh`: lista las copias con antigüedad, tamaño y número de ficheros, señala las candidatas a borrar (sin cambios, con marca de fin, más de N horas) y con `--apply` borra solo las que el operador confirma. Sin `--apply` no escribe nada.
- **Anotación.** Lo que no se pudo limpiar se registra en el estado local de la instalación para que el barrido y D1 lo muestren.

Los guiones de orquestación son de la instalación, no del repositorio: esta spec define el contrato (qué debe hacer al terminar un trabajador) y entrega el barrido y el chequeo, no edita los guiones privados. La orquestadora aplica el cambio en los suyos.

## Criterios de aceptación

Casos positivos:

- **AC-1.** D1 sobre un directorio de prueba en un sistema de ficheros con pocos inodos (tmpfs pequeño de prueba) informa el porcentaje de inodos y devuelve AVISO o CRITICO aunque el espacio esté bajo.
- **AC-2.** D1 sobre una ruta con espacio y aviso bajos devuelve OK y sale 0.
- **AC-3.** El arranque muestra una línea con aviso y ninguna sin él.
- **AC-4.** El doctor muestra el estado de cada ruta y sale 1 con un aviso y 2 con un crítico.
- **AC-5.** Tras terminar un trabajador de prueba (éxito, fallo e interrupción por señal), su copia de trabajo ya no existe.
- **AC-6.** El barrido sin `--apply` lista las candidatas y no cambia nada (el árbol de prueba queda byte a byte igual).

Casos negativos:

- **AC-7.** Una copia con cambios sin guardar o con commits sin empujar y sin marca de fin no se borra con `--apply` ni por limpieza automática.
- **AC-8.** Una ruta fuera de la zona de trabajo configurada no se borra nunca (se prueba con un enlace simbólico que apunta fuera).
- **AC-9.** D1 con una ruta inexistente o ilegible no devuelve OK.
- **AC-10.** El arranque no se bloquea si D1 tarda más del límite: se omite y lo dice.
- **AC-11.** Ningún fichero versionado contiene rutas de máquina ni nombres de persona (control de confidencialidad).
- **AC-12.** `--apply` sin confirmación interactiva (ejecución no interactiva) no borra nada.

## Slice S0 — Prototipo navegable

prototipo: salida de D1 sobre las rutas de temporales de una instalación real (espacio, inodos y mayor consumidor) y lista del barrido sin `--apply`, tal como la leería el operador.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Los restos de los tests (PR #1712) y las rutas fijas nuevas en `/tmp` (#1718).
- Cambiar el tamaño del tmpfs o la configuración del sistema operativo.
- Editar los guiones privados de orquestación: se entrega el contrato y los guiones de ayuda.
- Limpiar cachés de herramientas ajenas (gestores de paquetes, compiladores).

## Riesgos

- **Borrar trabajo vivo.** Es el riesgo grande. Mitigación: comprobación de cambios sin guardar y de marca de fin; solo dentro de la zona de trabajo; confirmación del operador en el barrido (AC-7, AC-8, AC-12).
- **Ruido.** Un aviso permanente se ignora. Mitigación: solo se muestra por encima del umbral; umbral con justificación.
- **Coste del chequeo.** `du` sobre árboles grandes es lento. Mitigación: en el arranque solo `df`; el mayor consumidor, solo en el doctor y con límite de tiempo.
- **Falsos OK.** Un sistema de ficheros que no informa inodos (algunos tipos devuelven 0). Mitigación: «no informa» cuenta como aviso, no como OK.

## Preguntas para la operadora

1. **¿Cuándo avisar?**
   - A. Aviso al 80 % y crítico al 95 %, de espacio o de inodos (recomendada).
   - B. Aviso al 70 % y crítico al 90 %.
   - C. Solo crítico.
2. **¿Dónde sale el aviso?**
   - A. En el arranque, solo si hay aviso, y en el doctor (recomendada).
   - B. Solo en el doctor.
3. **¿Quién borra las copias de trabajo viejas?**
   - A. Cada trabajador al terminar, y un barrido con tu confirmación para las que queden (recomendada).
   - B. Solo el barrido.
   - C. Un temporizador diario que borra las de más de 24 h sin cambios, sin preguntar.

## Dependencias y relación

- Complementa la PR #1712 (abierta) y #1718 (fusionada); no las duplica.
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
