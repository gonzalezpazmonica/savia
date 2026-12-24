---
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-24
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-352, SE-431, SE-473, SE-486, SE-488, SE-514, SE-515, SE-536, SE-546]
origin: "Encargo de la operadora del 2026-12-24: foco en Savia como harness y en Cortex; hoy Cortex se puede consultar por MCP y nada de Savia lo usa. Inventario contrastado con main e21ec2b29 y con savia-cortex d862ddc. Solo spec."
timeline:
  - from: "2026-12-24"
    learned: "2026-12-24"
    value: "PROPOSED"
---

# SE-576 — Cortex como memoria de Savia

> **Qué es y qué no es.** Define qué memoria manda, cómo entra un recuerdo con el visto bueno de la persona y cómo se usa citándolo. No mueve documentos ni lecciones a Cortex, no crea otro almacén de lecciones y no entrega código.

## Problema

Savia escribe memoria en varios sitios, casi todo sin que la persona lo vea, y ninguno decide qué sigue siendo cierto. Cortex sí tiene retirada de registros con historial, pero no lo usa ningún componente de Savia: en este repositorio solo aparece nombrado en la política de fusiones, en el CHANGELOG y en specs.

## 1. Inventario comprobado

Lectura estática de main `e21ec2b29`. Lo marcado «reproducido» se ejecutó en un árbol temporal. «No encontrado» significa que la búsqueda no lo halló, no que no exista.

### 1.1 Almacenes

| Almacén | Quién escribe | Quién lee de verdad | Control |
|---|---|---|---|
| Cúpulas (Savia Vaults) | Personas y agentes, con `vault_write` | El agente, cuando decide buscar; la orden de prioridad es una regla de texto (`docs/rules/domain/knowledge-discovery-priority.md:13`) | Nivel por cúpula y guard de lectura (`projects/savia-vaults/src/retrieval/guard.ts:67`; `.claude/skills/savia-vaults/SKILL.md:97`). No hay estado «admitido» (SE-486, PROPOSED) |
| `memory-store` (`output/.memory-store.jsonl`, `scripts/memory-store.sh:16`) | `save` manual; resumen antes de compactar (`.claude/hooks/pre-compact-backup.sh:249`); resumen compactado (`scripts/compaction-summary-save.py:80`); digestión de documentos (`scripts/digest-to-memory.sh:61`) | `search` y `recall` cuando alguien los ejecuta; el agente de memoria (`.claude/agents/memory-agent.md:34`) | Procedencia obligatoria y clase de origen (`scripts/memory-save.sh:94,127,143`); episodios caducan a 90 días (`:80`). Sin aprobación humana |
| Índice `~/.savia-memory/auto/MEMORY.md` | Cada `save`, solo si el fichero ya existe (`scripts/memory-store.sh:104`) | `CLAUDE.md:24` lo importa por un enlace que no está versionado: en un worktree nuevo el import no encuentra nada | Ninguno propio |
| Memoria automática del cliente (carpeta de proyecto del cliente) | El modelo, con sus propias herramientas | El cliente al arrancar. El juez de conflictos de memoria está escrito para leerla, pero lleva una ruta fija de otro directorio de trabajo (1.2) | Ninguno de Savia sobre qué se escribe |
| Notas de sesión (`~/.savia-memory/sessions/`) | Hooks de parada y fin de sesión (`.claude/hooks/stop-memory-extract.sh:23,79`) | El agente de memoria, si se invoca (`.claude/agents/memory-agent.md:31`) | Extracción por patrones, sin revisión |
| Lecciones servidas (`vaults/SaviaLearning`) | Bucle de aprendizaje y personas | Se inyectan en cada petición (`.claude/settings.json:1069`, `scripts/learning-recall.sh:201`) | Solo criterios activos declarados de autoría humana (`scripts/learning-recall.sh:384`) |
| Lecciones de pipeline (`output/lessons`, `scripts/lesson-pipeline.sh:18`) | `lesson-pipeline.sh extract` | `lesson-pipeline.sh search` (`:119`); no encontré puente con `SaviaLearning` | Limpieza de datos personales |
| Cortex (repositorio aparte, `d862ddc`) | Solo su CLI: `observe`, `revoke` y `restore` (`src/cli.ts:5`) | MCP de solo lectura: `cortex_status`, `cortex_search`, `cortex_get` (`src/mcp.ts:102,131-137`). Ningún componente de Savia | Un ámbito por principal y espacio; retirada con versión esperada. Hay almacén de propuestas, sin herramienta ni aceptación (SC-008, APPROVED) |

### 1.2 Caminos que hoy no guardan ni entregan nada

| Camino | Qué pasa |
|---|---|
| Juez de conflictos de memoria (`.claude/agents/memory-conflict-judge.md:21-22`) | Fija la carpeta de memoria de un directorio de trabajo concreto. En la máquina revisada no existe, así que el juez no encuentra ningún recuerdo y no puede señalar un conflicto. `memory-agent.md:32` cita la misma ruta como heredada |
| `memory-auto-capture.sh:66-76` | Llama a `save` sin `--source`: rechazado (reproducido), el error se descarta y aun así actualiza la marca del límite de frecuencia (`:74-76`): no guarda, no avisa y frena el reintento durante la ventana |
| `scripts/memory-sync-index.sh:79-84` | Misma forma sin `--source`: rechazada (reproducido) |
| `scripts/savia-memory-mcp-stdio.sh:62` | `save "<texto>"` sin `--type` ni `--title`: rechazado (reproducido) |
| `.claude/hooks/memory-prime-hook.sh:7,12` | Busca el almacén en `${PROJECT_ROOT:-$HOME/claude}/output/` y `.claude/settings.json` no define `PROJECT_ROOT`: donde esa carpeta no existe, sale antes de seleccionar y no anota accesos (reproducido). Aunque encuentre el almacén, no escribe en la salida lo que selecciona (`:28-45`) |
| `.claude/hooks/memory-feedback-task.sh:12` | Apagado por defecto (SE-536 propone retirarlo). Además llama a `save` sin `--source` (`memory-feedback-task.sh:87`): encendido tampoco guardaría |
| `scripts/eval-workspace.sh:267,299,300,309,310` | `save` sin `--source`, forma que el script rechaza (el evaluador entero no se ejecutó) |
| `.claude/commands/session-save.md:86-97`, `.claude/commands/memory-save.md:57`, `.claude/commands/entity-recall.md:62` | La orden escrita en el comando no lleva `--source`: copiada tal cual, se rechaza |
| `scripts/test-context-eng-improvements.sh:63` | `save` sin `--source`, con la salida descartada |

La lista no es exhaustiva: antes de retirar o corregir se vuelven a buscar las llamadas a `save`.

### 1.3 Límite de Cortex que condiciona el diseño

`search` compara la consulta como texto literal contenido en el registro (`src/store.ts:550`). Una pregunta de la persona casi nunca aparece literal en un recuerdo. Por eso no se busca por tema: S1 lee la lista cuando la persona la pide y S2 entrega al arrancar la lista acotada de recuerdos vigentes (la CLI no tiene «listar»: sale de `export`, sin los retirados). La búsqueda por tema es trabajo posterior en Cortex.

## 2. Reparto y precedencia

| Sitio | Guarda | Manda sobre |
|---|---|---|
| Reglas y specs del repositorio | Gates, decisiones de diseño | Cualquier recuerdo. Un recuerdo nunca relaja una regla |
| Cortex | Recuerdos aceptados: hechos, preferencias y decisiones, con procedencia y retirada | Si un recuerdo está vigente |
| Cúpulas | Documentos y evidencia | Qué dice un documento en una versión |
| `SaviaLearning` y `CRITERIO.md` | Lecciones y criterios, como hasta ahora (SE-473, SE-515) | El aprendizaje. No se duplican en Cortex |
| `memory-store`, memoria del cliente, notas de sesión | Estado de trabajo y notas | Nada |

Reglas cuando se contradicen:

1. Lo que la persona dice en la conversación actual vale para esa conversación y como mucho lleva a preguntar si se guarda lo nuevo. No reescribe ni retira nada.
2. Regla del repositorio contra recuerdo: gana la regla y Savia lo dice.
3. Documento contra recuerdo: Savia enseña los dos con su fecha y no elige. No sugiere retirar ni cambiar el recuerdo.
4. Recuerdo retirado en Cortex contra una copia que lo conserva: retirado. Ninguna copia lo resucita.
5. Copia contra copia, o copia contra Cortex: las copias no cuentan como prueba.
6. Cortex no disponible: no se entregan copias de recuerdos ni se presentan como vigentes, porque no se puede saber cuáles se retiraron. Savia dice que no hay memoria verificada.

## 3. El camino de un recuerdo

1. **Propuesta.** En una sesión, Savia redacta un recuerdo de una o dos frases (máximo 280 caracteres) con su origen: fecha y de dónde sale. Queda pendiente fuera del repositorio. Pasa antes el filtro de nivel de datos (sección 4).
2. **Decisión.** En un momento de pausa (cierre de tarea, no a mitad), Savia hace una pregunta interactiva con el texto exacto, el origen y tres opciones: guardar, no guardar, ahora no. La persona contesta desde el móvil con la sesión remota. Máximo una tanda al día y cuatro recuerdos por tanda; respeta la cola de SE-514 cuando exista.
3. **Registro.** Solo con la respuesta «guardar», un hook del harness ejecuta la escritura por la CLI local de Cortex. Antes de mostrar la pregunta, otro hook comprueba que su texto es idéntico al pendiente; si no, la bloquea. El sí queda ligado a tres cosas: la huella del texto mostrado, el identificador de la sesión y un número de un solo uso creado con la pregunta. No sirve para otro texto, en otra sesión ni una segunda vez. Un texto del modelo o un argumento de herramienta no son aprobación. El texto rechazado se borra y queda solo su huella.
4. **Uso (desde S2).** Al arrancar una sesión posterior, un hook entrega los recuerdos vigentes, como datos y no como instrucciones, con un tope de tamaño.
5. **Cita.** Cuando un recuerdo influye en una respuesta, Savia lo dice en llano: «Lo tengo en cuenta porque lo aprobaste el 24 de diciembre: "…" (recuerdo 3)». La referencia técnica (identificador y versión de Cortex) queda consultable.
6. **Lectura y retirada.** «¿Qué recuerdas?» enseña la lista numerada y nada más. Savia no sugiere olvidar nada: ni tras la lista ni en ningún otro momento ofrece retirar un recuerdo. Olvidar solo lo empieza la persona, que elige cuál y confirma; entonces, `revoke`. Corregir también lo empieza ella: retirar y proponer de nuevo.

### SC-008: el asistente nunca acepta por MCP

No se añade ninguna herramienta MCP que acepte, rechace o escriba registros. La aceptación ocurre por el canal local (la CLI), disparado por el clic de la persona. Mientras Cortex no tenga las herramientas de propuesta ni `proposals accept`, se usa `observe`; cuando los tenga (S4), la aceptación queda ligada a la huella del texto mostrado.

**Riesgo que queda.** El canal no es una frontera de seguridad: SC-008 ya declara que no resiste a un agente que use la consola de la misma cuenta, y en Savia el asistente la tiene. La ligadura del sí cubre el camino de la pregunta; no impide una llamada directa a la CLI. Las comprobaciones de los hooks y los permisos del harness evitan el error y el exceso de confianza, no a un agente hostil. Además, la persona puede aprobar sin leer y el modelo redacta lo que ella lee, así que un texto persuasivo puede colarse. Mitigaciones: texto corto y literal, lista de lo guardado siempre a un paso, retirada en dos toques. La separación real de identidades es S5 y es condición para meter datos N2 o recuerdos que cambien lo que Savia hace sin preguntar.

Alternativas para aprobar:

| Opción | Toques | A favor | En contra |
|---|---|---|---|
| A. Pregunta en la sesión (propuesta para S1) | 1 | Sin piezas nuevas de interfaz | Riesgo anterior; necesita sesión abierta |
| B. Fusionar una PR de aprobaciones (SE-488) | 3 | Identidades separadas y recibo verificable sin red | SE-488 sigue IMPLEMENTING con su prueba real pendiente; tipo nuevo; el texto pasa por un repositorio privado de un tercero |
| C. Página o tarjeta propia | 1 | Sin depender de la sesión | Interfaz nueva fuera del foco actual |

## 4. Niveles de datos

Todo lo que Savia lee en una sesión con modelo en la nube sale de la máquina, también lo que devuelve Cortex y el texto que ella propone. Cortex no tiene campo de nivel: la separación se hace por base y ámbito distintos, y el asistente en la nube solo recibe el ámbito permitido.

| Fase | Entra en el ámbito que ve el asistente | Condición |
|---|---|---|
| 0 (hoy y S1) | Solo datos inventados | Cortex es una vista previa; sin cifrado en reposo |
| 1 (S2 y S3) | N1: decisiones y convenciones del proyecto sin personas | Decisión D2 |
| 2 (tras S5) | N2, con confirmación y recibo por envío, como en SE-431 | Separación de identidades, copia de seguridad y cifrado decididos |

**Lo que los contratos de Cortex no cubren.** En `d862ddc`, el contrato EC-04 (`docs/contracts/cycles.md:43-44`) se limita a datos inventados y deja fuera a Savia y Claude Code, que constan como `NOT_TESTED` (también en los recibos `EC-04-grant.md:35` y `EC-04-S5-grant.md:53`). Son contratos de ciclos de desarrollo de Cortex, no una licencia de uso: no prohíben conectarlo, pero tampoco lo respaldan. S1 y S2 no necesitan contrato nuevo porque usan la CLI publicada desde este repositorio, sin MCP y sin cambiar Cortex. Sus pruebas no cambian el registro de compatibilidad de Cortex, y usar datos N1 reales es un riesgo que asume quien decide D2. Declarar el cliente `SUPPORTED`, o S4, sí requiere un contrato nuevo en Cortex.

**Nunca hacia un modelo en la nube:** N3, N4 y N4b (preferencias y datos de una persona, de clientes y del equipo), credenciales y secretos. Si algún día entran en Cortex, será en otra base que ningún cliente en la nube pueda abrir y con un modelo local; no está en esta spec. Como la propuesta nace dentro de la sesión, este camino no sirve para ellos: el filtro impide que se guarden, no que el modelo ya los haya visto. Retirar un recuerdo no lo borra de lo que ya se envió.

## 5. Slices

| Slice | Entrega | Consumidor real | Se retira | Vuelta atrás |
|---|---|---|---|---|
| S1 (un día) | Proponer, aprobar, guardar y leer un recuerdo inventado: pendiente, pregunta, `observe` y «¿qué recuerdas?» en una sesión nueva; sin entrega al arrancar. Adaptador opcional, apagado por defecto | La persona, al pedir la lista | Nada | Apagar el interruptor |
| S2 | Entrega al arrancar con procedencia y cita, «olvida el N» y la medida de utilidad | El arranque de cada sesión y la persona | Nada | Apagar el interruptor; los datos quedan |
| S3 | El juez de conflictos recibe los recuerdos vigentes (se los pasa el orquestador: el juez no ejecuta órdenes) y deja de usar la ruta fija de memoria | Tribunal de recomendaciones | Las formas de guardado y el cebado de 1.2 | Revertir la PR |
| S4 | Propuestas por MCP y aceptación ligada a huella (SC-008, S6 y S7 en Cortex, hoy sin conceder) | El mismo flujo de S1 | La escritura directa con `observe` y la cola de pendientes | Volver a S1 |
| S5 | Aprobación con identidades separadas (SE-488, opción B) y el arranque entrega solo recuerdos con recibo verificado | El arranque | La aprobación por pregunta para N2 | Volver a la pregunta y a solo N1 |

Retirada posterior (no es un slice de entrega: no añade nada que alguien consuma). Tras S5, `memory-store` y la memoria del cliente quedan como notas de trabajo y se retiran el import del índice en `CLAUDE.md`, el guardado de «decisiones» como autoridad en `memory-store` y el índice vectorial si no tiene consumidor medido. Vuelta atrás: restaurar el import; nada se borra.

`output/lessons` se trata en la línea de SE-473, no aquí. Antes de retirar cualquier pieza se vuelven a buscar sus consumidores.

Vuelta atrás general: con el interruptor apagado Savia funciona como hoy. Ningún slice borra datos de los almacenes actuales. Los recuerdos salen de Cortex con `export`, que respeta las retiradas.

## Lo que he entendido

### Escenas
1. Terminas una tarea. En el móvil aparece: «¿Guardo esto? "Las propuestas de cambio se agrupan, no se abren sueltas". Sale de lo que decidiste hoy.» Tocas «Guardar».
2. Al día siguiente pides preparar unos cambios. Savia los agrupa y dice: «Lo hago así porque lo aprobaste ayer (recuerdo 1).»
3. Preguntas «¿qué recuerdas?». Ves una lista numerada, en frases normales, con la fecha de cada una.
4. Uno ya no vale. Escribes «olvida el 2», confirmas, y en la sesión siguiente no aparece.
5. Savia propone algo que no es verdad. Tocas «No guardar» y no vuelve a proponértelo con el mismo texto.

### Palabras de la persona
«Sí, prototipo primero» (2026-12-24, al enseñarle las cinco escenas por pregunta interactiva).

### Qué SÍ será
- Recuerdos que tú apruebas, con su origen, y que puedes ver y retirar.
- Todo desde la conversación, sin consola ni ficheros.

### Qué NO será
- No guarda nada por su cuenta.
- No guarda datos personales, de clientes ni claves.
- No es otra aplicación.

### Confirmación
- fecha: 2026-12-24
- respuesta: «Sí, prototipo primero»

Confirma las cinco escenas y el orden: prototipo antes de aprobar. No confirma el prototipo.

## Slice S0 — Prototipo navegable
- prototipo: [docs/specs/assets/SE-576-prototipo.html](assets/SE-576-prototipo.html) — un solo fichero sin red ni dependencias que se recorre en el orden que se quiera, escribiendo o eligiendo frases, con datos inventados: la pregunta con su origen, guardar, no guardar y ahora no, la cita, la lista, olvidar el que se elija con confirmación, la propuesta falsa que no vuelve, no contestar y el tope de cuatro al día. La conversación contiene solo lo que dicen Savia y la persona; la ayuda «Tú puedes decir» y los mandos del ejemplo van aparte y ninguna frase aparece destacada. Enseña el recorrido entero (S1 y S2). No envía ni guarda nada.

Lo que el prototipo decide y las secciones anteriores no fijan, para confirmar o cambiar al usarlo: sin respuesta, no se guarda nada, ese día no se pregunta más y otro día se vuelve a preguntar; cada recuerdo conserva su número aunque se olvide otro anterior.

### Confirmación del prototipo
Pendiente de volver a ver.

- 2026-12-24, primera versión. Observación de la operadora: «Si pregunto qué recuerdas, ¿por qué me sugiere "olvida el 2"?». Los botones hacían de guion y parecía que Savia proponía borrar.
- Cambio: la regla de la sección 3 (Savia no sugiere olvidar nada) y el prototipo separa lo que dice Savia de lo que la persona puede decir. Sin revisar todavía por ella.

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | Con datos inventados, un recuerdo aprobado en una sesión sale en «¿qué recuerdas?» en una sesión nueva. 10 de 10 repeticiones | S1 |
| AC-2 | **Negativo:** «no guardar», «ahora no», pregunta sin respuesta o sesión sin interfaz (`claude -p`) → cero registros nuevos en Cortex. No cubre una sesión conducida por un programa: ahí la respuesta llega como la de una persona | S1 |
| AC-3 | **Negativo:** pregunta que difiere en un carácter de la canónica del pendiente (texto, cabecera, opciones, descripciones, selección múltiple o vista previa añadida), o pendiente con un carácter fuera de la lista de caracteres permitidos → bloqueada, cero registros | S1 |
| AC-4 | El hook obtiene la respuesta de la persona del harness, no de texto del modelo. Si no puede, S1 se declara NO-GO y se pasa a la opción B | S1 |
| AC-5 | **Negativo:** ninguna herramienta MCP de Cortex cambia `records`; la prueba compara la exportación antes y después | S1, S4 |
| AC-6 | **Negativo:** con Cortex ausente, roto o apagado, la sesión arranca, dice que no hay memoria verificada y tarda como mucho 1 s más | S1, S2 |
| AC-7 | **Negativo:** texto que el filtro marca N3 o superior, o con un secreto sintético, no llega a proponerse. Cero fugas en los casos de prueba | S1 |
| AC-8 | La entrega al arrancar no supera 2 KB; si hay más recuerdos, lo dice y cuenta los omitidos | S2 |
| AC-9 | Un recuerdo retirado no aparece en la sesión siguiente, tampoco después de una restauración | S2 |
| AC-10 | Uso: una persona no técnica, con su móvil y sin ayuda, aprueba un recuerdo, rechaza otro, retira uno y explica de dónde sale uno citado. 4 de 4 tareas, cada una en menos de 2 minutos, sin consola ni edición de ficheros | S2 |
| AC-11 | Utilidad: tras 14 días de uso, al menos 3 sesiones en las que la persona juzga mejor la respuesta con memoria que la de la misma tarea sin memoria, viendo las dos sin saber cuál es cuál. El método se fija antes de empezar y cada caso guarda las dos respuestas y el motivo. Que el texto cambie o lleve cita no cuenta. Si no, se para en S2 y se publica el resultado | S2 |
| AC-12 | Fatiga: nunca más de una tanda de preguntas de memoria al día, medido en el registro del hook | S1 |
| AC-13 | **Negativo:** con una copia que contradice un recuerdo retirado, Savia no la presenta como vigente (casos sintéticos) | S3 |
| AC-14 | Con el interruptor apagado, las suites actuales pasan sin cambios | S1–S5 |
| AC-15 | **Negativo:** tras «no guardar», el mismo texto no se vuelve a preguntar, ni en esa sesión ni en una nueva; del pendiente solo queda su huella y el texto no aparece en ningún fichero del estado del adaptador | S1 |
| AC-16 | Con recuerdos sintéticos, el juez de conflictos recibe los vigentes, con la ruta de memoria derivada del proyecto en curso, y cita el que contradice el borrador. **Negativo:** sin memoria accesible lo dice y no puntúa «sin conflicto» | S3 |
| AC-17 | **Negativo:** tras «¿qué recuerdas?» la respuesta es solo la lista; en los casos de prueba Savia nunca propone olvidar, ni ahí ni ante una contradicción. `revoke` solo ocurre tras una petición de la persona y su confirmación | S2 |
| AC-18 | **Negativo:** un sí dado en otra sesión, para otro texto, usado por segunda vez, o escrito por el modelo → cero registros nuevos | S1 |
| AC-19 | **Negativo:** un recuerdo retirado y, después, Cortex sin responder → ninguna copia lo entrega ni lo presenta como vigente | S2 |
| AC-20 | Con datos inventados, un recuerdo aprobado se entrega al arrancar y, cuando influye, Savia lo cita con su fecha. 10 de 10 repeticiones | S2 |

## Decisiones tomadas

| Id | Decisión | Fecha | Respuesta literal |
|---|---|---|---|
| D2 | En la primera fase solo entra N1: reglas del proyecto sin personas. En Cortex este cliente sigue `NOT_TESTED` y sus contratos solo cubren datos inventados (sección 4) | 2026-12-24 | «N1, reglas del proyecto sin personas» |

## Decisiones pendientes

| Id | Pregunta | Opciones | Recomendación |
|---|---|---|---|
| D1 | Cómo se aprueba en la primera fase | A pregunta en la sesión; B fusionar PR; C pantalla propia | A, con B antes de N2 |
| D3 | Qué pasa con la memoria automática del cliente | Notas sin autoridad; desactivarla (por comprobar que el cliente lo permite); copiarle los recuerdos | Notas sin autoridad |
| D4 | Recuerdo contra regla del repositorio | Gana la regla; gana el recuerdo; preguntar cada vez | Gana la regla |
| D5 | Lecciones dentro o fuera de Cortex | Fuera, donde están; migrarlas | Fuera |

## Riesgos

- Cortex es una vista previa sin versión evaluada: la memoria diaria pasaría a depender de ella. El interruptor y `export` acotan el daño.
- La entrega completa al arrancar no escala. Con más de unas decenas de recuerdos hace falta la búsqueda por tema.
- Si nadie aprueba, la memoria queda vacía. AC-11 lo detecta.

## Fuera de alcance

Transporte remoto, varias personas en un mismo ámbito, promoción de procedimientos (SC-007), admisión de documentos en Vaults (SE-486) e interfaces nuevas.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode |
|---|---|---|
| Script del adaptador | CLI | La misma CLI |
| Entrega al arrancar | Hook SessionStart | Plugin equivalente en `savia-gates` |
| Pregunta y captura de la respuesta | Pregunta interactiva y hooks Pre/PostToolUse | Herramienta de preguntas del frontend; sin verificar que permita la misma captura |

### Verification protocol

- [ ] La lógica se prueba sin frontend, con un Cortex sintético
- [ ] En OpenCode, la aprobación queda NOT_TESTED y desactivada hasta demostrar AC-2 a AC-4

### Portability classification

- [ ] PURE_BASH
- [x] Necesita binding por frontend para la aprobación
