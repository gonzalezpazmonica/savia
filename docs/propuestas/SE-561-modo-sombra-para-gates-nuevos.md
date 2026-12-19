---
id: SE-561
title: "SE-561 — Modo sombra para gates nuevos: registrar lo que habría bloqueado, con caducidad obligatoria y promoción aprobada por la operadora"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-08
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-510, SE-550, SE-362]
origin: "Adoptada por la operadora el 2026-12-08 a partir de la lectura del método de ingeniería de despliegue de agentes que Anthropic publicó el 2026-12-07 (el agente procesa casos reales sin actuar antes de entrar en producción). Los gates nuevos de seguridad entran hoy bloqueando directamente y los falsos positivos se descubren con el flujo ya parado. Solo spec, sin implementar."
timeline:
  - from: "2026-12-08"
    learned: "2026-12-08"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-08"
---
# SE-561 — Modo sombra para gates nuevos

> **Estado: PROPOSED. No implementada.** Un gate o guard nuevo puede entrar registrando lo que habría bloqueado, sin bloquear, durante un plazo corto y obligatorio. Después se decide con datos si pasa a bloquear. Los gates de seguridad críticos no pueden entrar en sombra nunca.

## Problema

Los gates y guards nuevos entran bloqueando desde el primer día. Si tienen falsos positivos, se descubren cuando el flujo ya está parado: una persona o un agente atascado, una ronda de parches sobre el propio guard y a veces un arreglo a toda prisa que debilita el gate. La experiencia reciente con guards de shell y lints de contención (varias rondas de la misma clase en una sola PR) muestra el coste.

Ya existen dos piezas sueltas:

- **El registro de bloqueos de SE-510** (`scripts/guard-blocks.sh` y `guard_blocks.py`) apunta lo que un guard bloquea y permite etiquetar cada bloqueo como falso o verdadero positivo. Registra bloqueos **reales**; no sabe qué habría bloqueado un guard que no bloquea.
- **El CI «BATS sombra»** (`.github/workflows/bats-sombra.yml`, piloto de la PR #1781, SE-550) corre en paralelo a un check existente, sin ser obligatorio, y compara resultados. Es sombra **de un check de CI** sobre el mismo SHA. No cubre los hooks y guards que actúan en la sesión de un agente.

Falta la sombra para los gates que bloquean acciones.

## Lo que se propone (resumen)

Un modo `shadow` declarable por gate: ejecuta la misma lógica, escribe en un log local lo que habría bloqueado y deja pasar. Con fecha de caducidad obligatoria, un informe de falsos positivos y de bloqueos reales, y una promoción a bloqueo que aprueba la operadora. Los gates P0 de seguridad quedan excluidos por diseño.

## Diseño propuesto

### D1. Cómo se declara

- Un registro versionado de gates en sombra (`config/shadow-gates.json` o equivalente, ruta a fijar en S1), con una entrada por gate:
  - `gate`: identificador del guard o gate.
  - `since`: fecha de entrada en sombra.
  - `expires`: **fecha de caducidad obligatoria** (D5).
  - `promote_after`: umbral de promoción, en días (`N`) o en PR vistas (`M`), el que se cumpla primero, con máximo duro por `expires`.
  - `class`: clase de riesgo del gate (D2).
  - `owner`: persona responsable de la decisión de promoción (la operadora o su delegada; rol, no nombre en el repo).
- La declaración entra por PR como cualquier cambio, con su propia revisión. Un gate sin entrada en el registro bloquea como siempre: **el modo por defecto es bloquear**, nunca sombra.
- En el código del gate, la sombra es una única función común (`shadow_gate_verdict`), no una lógica copiada en cada guard: el gate calcula su veredicto y la función decide si bloquea o solo registra según el registro. Así el bloqueo del gate no depende de que cada autor recuerde el patrón.

### D2. Qué gates NO pueden empezar en sombra

Los gates de **seguridad crítica P0** nunca empiezan en sombra: bloquean desde el primer día. Lista cerrada inicial, versionada y ampliable solo con revisión humana:

- Secretos y credenciales (fuga de PAT, tokens, claves).
- Push a main o a ramas protegidas, y force push.
- Borrado o escritura fuera de la raíz permitida (borrados recursivos, rutas fuera del proyecto).
- Acciones destructivas de infraestructura.
- Fuga de datos de niveles N3 o superiores.

Si un gate pertenece a esa lista, el registro de sombra lo **rechaza** al validarse (AC-4). Un gate nuevo cuya clase no esté clara se trata como P0 hasta que una persona lo clasifique.

Las clases `P1` y `P2` (calidad, higiene, lints de forma, comprobaciones de proceso) pueden entrar en sombra. La clasificación la hace una persona al declarar el gate; el agente que escribe el gate no se autoclasifica como «no crítico» (principio de no autoaprobación: la clase la confirma la revisión de la PR de declaración).

### D3. Dónde se registra

- Log local **fuera del repo**: bajo el directorio local de estado de la instalación (por ejemplo `~/.savia/shadow-gates/<gate>.jsonl`, ruta configurable por variable de entorno). Nada se versiona, nada sale de la máquina.
- Cada línea: marca de tiempo, gate, evento, herramienta, una **huella con clave local** de la orden o entrada (no la orden en claro, como en SE-510: las órdenes de baja entropía se confirman por diccionario sin clave) y el motivo que habría dado el bloqueo. La entrada en claro solo con una variable de depuración explícita y redactada.
- Solo se añade, no se edita. Se reutiliza el formato y el etiquetado de falsos y verdaderos positivos de `guard_blocks.py` (SE-510 D2), para no tener dos registros distintos con la misma pregunta.
- Si no se puede escribir el log, el gate **sigue en sombra** (deja pasar) pero lo anuncia una vez por sesión y el informe cuenta el hueco: nunca se presenta «0 bloqueos» cuando el registro estaba roto.

### D4. Informe de promoción

`bash scripts/shadow-gate-report.sh <gate>` produce, de solo lectura:

- Días en sombra y PR o sesiones vistas.
- Número de veces que **habría bloqueado**, y cuántas de ellas son falso positivo, verdadero positivo y sin etiquetar (con el etiquetado de SE-510).
- Tasa de falsos positivos sobre lo etiquetado (`DESCONOCIDA` con 0 etiquetados, nunca 0 %).
- Bloqueos reales que habría evitado (verdaderos positivos con su ejemplo sin datos privados).
- Huecos de registro (periodos sin log escrito).
- Una **recomendación**: promover, ampliar la sombra o retirar el gate; es una propuesta.

### D5. Caducidad obligatoria y promoción

- **Toda entrada lleva `expires`** y el validador rechaza una sin ella o con un plazo mayor que el máximo (propuesta: 30 días, a confirmar por la operadora). No hay sombra indefinida.
- Al llegar `expires`, el gate **pasa a bloquear automáticamente** salvo que una persona haya prorrogado la sombra con una decisión registrada y razonada (una prórroga como máximo, y con motivo; una segunda exige retirar o rediseñar el gate). La caducidad actúa por defecto: la inacción promueve, no mantiene la sombra. Esa es la defensa contra el riesgo principal (ver Riesgos).
- La promoción antes de `expires` (cuando se cumple `N` días o `M` PR) la **aprueba la operadora** sobre el informe de D4. Quién promueve: la operadora o su delegada elegible; un agente no promueve ni prorroga un gate. La autorización va por la pregunta interactiva de siempre, mostrando el informe.
- Si el informe muestra una tasa de falsos positivos por encima del umbral declarado, la promoción exige primero corregir el gate; no se baja el umbral del gate para que «salga bien» (patrón prohibido de la regla de causa raíz).
- Promover es un cambio de una línea del registro, por PR. La reversión (volver a sombra) existe solo con motivo y cuenta contra el límite de prórrogas.

### D6. Relación con el CI «BATS sombra»

- **Misma idea, otro nivel.** BATS sombra compara un check de CI contra otro sobre el mismo SHA, sin bloquear. SE-561 cubre gates y guards que actúan sobre las acciones de una sesión.
- No se fusionan ni se sustituyen: el workflow `bats-sombra.yml` y su comparador no cambian. SE-550 gobierna su paso a obligatorio con sus propias mediciones.
- Se reutiliza el **principio**: sombra no obligatoria, sin disparador que la haga bloqueante, comparación posterior y criterio de salida escrito. Y se aplica a SE-561 la misma lección: la sombra tiene fecha de fin y criterio de salida.
- Si un gate de CI nuevo quisiera entrar en sombra, usa el mecanismo de BATS sombra (job separado no obligatorio); SE-561 no añade un segundo mecanismo para CI.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Un gate de prueba clase P2 declarado en sombra registra en el log local, fuera del repo, una línea por cada entrada que habría bloqueado, y deja pasar (código de salida 0).
- **AC-2.** El mismo gate sin entrada en el registro bloquea (modo por defecto).
- **AC-3.** `shadow-gate-report.sh` da días, bloqueos que habría hecho, falsos y verdaderos positivos, tasa con `DESCONOCIDA` cuando no hay etiquetados, huecos de registro y una recomendación.
- **AC-4.** El validador rechaza un gate de la lista P0 (secretos, push a main, borrado fuera de la raíz) declarado en sombra.
- **AC-5.** Al pasar `expires` sin prórroga, el gate bloquea (verificado con fecha simulada).
- **AC-6.** La promoción antes de `expires` solo se aplica con la decisión de la operadora registrada; el informe de D4 se adjunta a la PR de promoción.
- **AC-7.** El log y el informe no contienen órdenes en claro por defecto ni datos privados.

Casos negativos:

- **AC-8.** Una entrada sin `expires`, o con plazo mayor que el máximo, es rechazada por el validador.
- **AC-9.** Un agente no puede promover ni prorrogar un gate: el cambio de registro sin la decisión registrada de la persona hace fallar la validación.
- **AC-10.** Con el log sin poder escribirse, el informe declara el hueco y no presenta «0 bloqueos» como dato.
- **AC-11.** Un gate de clase dudosa se trata como P0: no puede declararse en sombra hasta que una persona lo clasifique.
- **AC-12.** Una segunda prórroga se rechaza.
- **AC-13.** Los gates P0 existentes (credenciales, force push, infraestructura destructiva) no cambian de comportamiento: sus pruebas actuales siguen en verde.
- **AC-14.** El workflow `bats-sombra.yml` y su comparador no cambian con esta spec.

## Esfuerzo

M. Registro y validador con la lista P0 (S1); función común de veredicto y log (S2); informe y promoción (S3). Un piloto con un solo gate no crítico antes de ofrecerlo a más.

## Riesgos

- **Principal: que la sombra sea la forma de no bloquear nunca.** Un gate en sombra «a la espera de más datos» no molesta a nadie y nunca se promueve. Mitigación: caducidad obligatoria con promoción por defecto (D5), una sola prórroga razonada, validador que rechaza entradas sin `expires`, y una línea en el doctor de la instalación con los gates en sombra y los días que les quedan. La operadora ve la lista; un gate en sombra pasado de fecha es un fallo, no un estado.
- **Un gate crítico clasificado como no crítico.** Mitigación: lista P0 cerrada, clasificación humana en la PR de declaración, duda = P0 (AC-4, AC-11), y los gates existentes de seguridad no migran a sombra.
- **Falsa sensación de cobertura.** En sombra el gate no protege: lo que habría bloqueado pasa. Mitigación: plazo corto, solo para clases P1/P2, y el informe cuenta lo que habría ocurrido; una acción dañina en esa ventana no está protegida y se acepta de forma explícita solo para esas clases.
- **Sombra sin tráfico.** Si el gate casi no se ejecuta, el informe no tiene datos para decidir. Mitigación: el informe da el recuento de ejecuciones, no solo de bloqueos; con pocas ejecuciones recomienda ampliar, no promover.
- **Registro que se llena o se pierde.** Mitigación: rotación con tope de tamaño, huecos contados, nada que dependa del log para que el gate funcione.
- **Datos privados en el log.** Mitigación: huella con clave, entrada en claro solo con variable explícita y redactada, log fuera del repo y sin salida de la máquina.
- **Dos registros distintos (SE-510 y este).** Mitigación: se reutiliza el formato y el etiquetado de `guard_blocks.py`; el log de sombra es el mismo esquema con un campo `mode: shadow`.
- **Carga y latencia.** Una función común de veredicto en cada guard añade trabajo. Mitigación: el camino que pasa no lanza intérpretes extra (criterio ya aplicado en `guard-blocks.sh`), con medición de latencia en S2.

## Fuera de alcance

- Los gates de seguridad críticos P0: no tienen modo sombra.
- Cambiar el CI «BATS sombra» o su paso a obligatorio (SE-550).
- Medir las revisoras contra casos congelados (SE-560).
- Reescribir los guards existentes: solo los nuevos pueden declararse en sombra; los actuales siguen bloqueando.
- Decidir quién revisa una PR concreta (SE-362): la sombra no sustituye ninguna revisión.

## Dependencias y relación

- Reutiliza el registro y el etiquetado de falsos positivos de SE-510 (`guard-blocks.sh`, `guard_blocks.py`); no lo duplica.
- Misma idea que «BATS sombra» (SE-550) en otro nivel; no la sustituye ni la cambia.
- Toca el comportamiento de los guards de sesión, que es núcleo de gobernanza: la PR de implementación va a revisión humana explícita (SE-362, tier 3/4).
- Necesita las escenas y el prototipo confirmados antes de implementar (puerta de comprensión): lo vería la operadora en el doctor (lista de gates en sombra con días restantes) y en el informe de promoción. Pendiente de la pregunta interactiva; no se inventa su respuesta.
