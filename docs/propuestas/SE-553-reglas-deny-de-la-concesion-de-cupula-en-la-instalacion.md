---
id: SE-553
title: "SE-553 — Reglas deny de la concesión de cúpula: proponerlas, verificarlas y avisar si faltan"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-436, SE-362]
origin: "La concesión diaria de cúpula (PR #1784, SE-436 S5b) solo está protegida de verdad por reglas deny de la configuración del operador, y hoy nadie las instala. Decisión del operador del 2026-12-03: «Límite declarado». Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora, 2026-12-03"
---
# SE-553 — Reglas deny de la concesión de cúpula: proponerlas, verificarlas y avisar si faltan

> **Estado: PROPOSED. No implementada.** La concesión de cúpula es un fichero que el operador crea para dejar pasar un acceso hasta la medianoche local. Quien pueda escribir ese fichero se concede acceso a sí mismo. El guard no puede impedirlo desde dentro: lo impide la configuración del operador. Esta spec hace que esa configuración se proponga, se verifique y se vigile. No edita ninguna configuración por su cuenta.

## Problema

La PR #1784 (SE-436 S5b) añade `scripts/dome-grant.sh` y hace que el guard de cúpulas (versión Python y plugin TypeScript) respete una concesión vigente en lugar de preguntar. La concesión es un fichero bajo un directorio de estado de la instalación (`dome-grants/`). Es una protección real solo si un agente no puede crear o editar ese fichero por su cuenta. Estas reglas cubren las vías directas, y viven en la configuración del operador (fuera del repositorio, porque la configuración personal no se versiona). Por sí solas no bastan (ver «Límite de las reglas»):

- `deny`: `Edit(//**/.savia/dome-grants/**)`
- `deny`: `Write(//**/.savia/dome-grants/**)`
- `deny`: `Bash(*/.savia/dome-grants*)`
- `ask`: la regla de `scripts/dome-grant.sh` (conceder es una acción del operador, con aviso).

Hoy ningún instalador ni `/profile-setup` las instala, ningún control las comprueba y ningún doctor avisa si faltan. Decisión del operador: «Límite declarado». Es decir, la documentación dice con exactitud que la concesión se apoya en estas reglas y que sin ellas la protección no existe; esta spec cierra el tramo que falta entre «declarado» y «verificable».

### Límite de las reglas

Las reglas `Edit`, `Write` y `Bash(...)` filtran la herramienta y el texto de la orden, no el efecto sobre el disco. Un agente puede escribir el fichero por una vía indirecta: un intérprete (`python3 -c`, `node -e`) que abre la ruta, una ruta construida en tiempo de ejecución (variables, concatenación, enlaces simbólicos) que el patrón `Bash(*/.savia/dome-grants*)` no ve, o un guion que escribe otro proceso. Ninguna de esas vías pasa por `Edit` ni `Write`. Solo una restricción efectiva del sandbox cubre el efecto, y solo si se cumplen tres cosas a la vez: el sandbox está activado, la salida «ejecutar sin sandbox» está cerrada (`allowUnsandboxedCommands` en falso o equivalente) y el directorio de concesiones queda fuera de las rutas escribibles del agente. Ni siquiera eso cubre todo: el sandbox solo envuelve las órdenes de shell. Los servidores MCP y los plugins o hooks escriben desde procesos que quedan fuera de él; esa vía no está cubierta por esta spec y se declara como límite abierto. Hasta que se pruebe, la concesión no se presenta como protegida: las reglas reducen la superficie, no la cierran.

Dos precisiones de método. Primero, la forma `//**/` es la correcta para rutas absolutas fuera del proyecto, porque `**/` no casa en worktrees situados fuera del proyecto. Segundo, hay que cubrir `Edit` y `Write` por separado; con una sola no basta. Ambas salen de errores ya vividos.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 9:00, el operador instala Savia en una máquina nueva. El instalador, al final, enseña las cuatro reglas, explica en una frase para qué sirven («sin ellas, un agente podría concederse a sí mismo acceso a una cúpula») y pregunta si las añade. El operador responde sí; el instalador las escribe en su configuración personal y lo comprueba.
2. Son las 11:00, el operador responde no. El instalador no insiste. Anota que la concesión queda sin protección y el doctor lo mostrará como aviso, no como fallo.
3. Son las 14:00, un agente intenta `Write` en `~/.savia/dome-grants/hoy.json`. Con las reglas, la acción se deniega. Sin ellas, se escribiría y el guard dejaría pasar el acceso. El doctor de esa mañana ya había avisado de que faltaban.
4. Son las 16:00, el operador ejecuta `/profile-setup` en una instalación existente. El perfil le propone las reglas que faltan, una a una, con el texto exacto, y verifica cuáles quedaron.
5. Son las 18:00, el operador cambia de usuario del sistema y la configuración personal es otra. El doctor lo detecta: en esta cuenta faltan reglas.

### Palabras de la persona

Pendiente. La decisión «Límite declarado» (2026-12-03) está recogida en el origen; el operador responderá con su cita literal y fecha a la pregunta interactiva sobre este diseño. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

### Qué SÍ será

- Un conjunto de reglas con nombre, versión y texto exacto, en un único sitio del repositorio.
- Una propuesta interactiva en instalador y `/profile-setup`: se muestran, se pide aprobación, se escriben solo con aprobación y se verifican.
- Un chequeo de solo lectura que dice qué reglas faltan.
- Un aviso del doctor cuando faltan reglas o la condición de sandbox (D6).

### Qué NO será

- No escribe en la configuración del operador sin su aprobación en esa pasada.
- No añade las reglas por una vía silenciosa (hook, actualización, arranque).
- No convierte un hallazgo en cambio de configuración: es propuesta (investigación = propuesta, `autonomous-safety`).
- No sustituye la guarda del propio guion ni el sandbox del sistema operativo.
- No cubre las escrituras por servidores MCP ni por plugins o hooks: quedan fuera del sandbox y se declaran como límite abierto.
- No cubre configuraciones de otros frontends distintos del documentado (ver Preguntas).

## Diseño propuesto

### D1. Fuente única de las reglas

Un fichero versionado `config/dome-grant-deny-rules.json` con la lista de reglas: `id`, `tipo` (`deny`/`ask`), `patron`, `razon` en una frase y `version`. Es el único lugar donde se escriben; instalador, perfil y doctor lo leen. Las rutas son patrones genéricos (`//**/.savia/dome-grants/**`), nunca rutas de una máquina concreta.

### D2. Verificador de solo lectura

`bash scripts/dome-grant-rules-check.sh` lee la configuración del operador (el fichero de ajustes de usuario y, si existe, el local del proyecto), calcula la unión de reglas efectivas y compara con D1. Salida: para cada regla, `PRESENTE`, `FALTA` o `ILEGIBLE`. Código 0 solo si todas están presentes; 1 si falta alguna; 2 si no pudo leer. No escribe nada. Ruta de configuración por parámetro y por entorno, con valor por defecto genérico, para probarlo con ficheros de prueba.

### D3. Propuesta en instalador y `/profile-setup`

Ambos llaman a D2. Si falta algo, muestran las reglas que faltan con su `razon`, preguntan por la vía interactiva y, con «sí», las añaden con una edición mínima de la lista (sin reordenar ni borrar otras) y vuelven a ejecutar D2. Con «no», registran la negativa en un estado local y no vuelven a preguntar en la misma sesión. Cambiar los ajustes del operador por el instalador está permitido solo por su aprobación expresa en esa pasada.

### D4. Aviso del doctor

`workspace-doctor.sh` y el aviso de arranque muestran una línea de aviso (no fallo) mientras D2 no salga 0: «concesión de cúpula sin reglas deny: faltan N» y, si falta la condición de sandbox de D6, «sin control de sandbox: faltan M condiciones». Con D2 en 2 (no se pudo leer), también aviso, con el motivo.

### D5. Límite declarado

La documentación de la concesión enlaza a esta spec y repite el límite: con solo las reglas, la concesión está protegida contra escrituras directas; contra las indirectas hace falta además la condición de sandbox de D6, y las vías por MCP y por plugins o hooks quedan fuera de ambas (límite abierto). Una instalación sin las reglas no tiene ni la protección directa.

### D6. Control del sandbox para las vías indirectas

El conjunto de D1 incluye, además de las reglas, una condición de sandbox con tres comprobaciones, todas necesarias: (1) sandbox activado; (2) salida sin sandbox cerrada (`allowUnsandboxedCommands` en falso o equivalente del frontend), porque con ella abierta un agente reintenta la orden fuera del sandbox; (3) el directorio `dome-grants/` fuera de las rutas escribibles del agente. La (3) sola no cuenta: con el sandbox desactivado o la salida abierta no protege nada. D2 las comprueba leyendo la configuración de sandbox del operador (misma lectura de solo lectura) y informa cada una como `PRESENTE`, `FALTA` o `ILEGIBLE` junto a las reglas. Las vías por MCP y por plugins o hooks no pasan por el sandbox: no se cubren aquí y la documentación (D5) lo dice. D3 la propone con la misma aprobación interactiva. La documentación de la concesión (D5) solo dice «protegida» cuando reglas y condición de sandbox están presentes y la prueba del AC-12 pasa; con solo las reglas, dice «protegida contra escrituras directas».

## Criterios de aceptación

Casos positivos:

- **AC-1.** Con una configuración de prueba que contiene las cuatro reglas, D2 devuelve 0 y marca las cuatro como PRESENTE.
- **AC-2.** El instalador y `/profile-setup`, con la configuración de prueba vacía y respuesta afirmativa, escriben las cuatro reglas y D2 devuelve 0 después.
- **AC-3.** El doctor muestra el aviso con una configuración de prueba sin reglas y no lo muestra con las cuatro; con las cuatro y sin la condición de sandbox (D6), muestra el aviso de sandbox.
- **AC-4.** Con una regla ya presente y otra ausente, la edición añade solo la ausente y no duplica ni reordena nada.

Casos negativos:

- **AC-5.** Con respuesta negativa, la configuración de prueba queda byte a byte igual.
- **AC-6.** Sin respuesta interactiva posible (ejecución autónoma, no interactiva), no se escribe nada y el estado es «pendiente»; nunca se asume sí.
- **AC-7.** Con una configuración ilegible o JSON roto, D2 sale 2 y el instalador no escribe sobre ella.
- **AC-8.** Con solo `Edit` y sin `Write`, D2 marca `Write` como FALTA (cada tipo se comprueba por separado).
- **AC-9.** Una regla con la forma `**/` en lugar de `//**/` no cuenta como presente (comprobación de patrón exacto, no de subcadena).
- **AC-10.** Con la regla `ask` ausente y las `deny` presentes, D2 sale 1.
- **AC-11.** Ningún fichero versionado contiene rutas de máquina ni nombres de persona (control del gate de confidencialidad).
- **AC-12.** Con las cuatro reglas presentes y la condición de sandbox ausente (sandbox desactivado, salida sin sandbox abierta o ruta escribible), D2 sale 1 y la documentación no dice «protegida». Con la condición presente, una escritura indirecta de prueba (intérprete que abre una ruta construida bajo `dome-grants/`, en un directorio de prueba) falla por el sandbox, no por las reglas; si la escritura tiene éxito, la prueba falla. Caso negativo de la salida: la misma escritura indirecta reintentada sin sandbox también falla; si la orden se ejecuta fuera del sandbox y escribe, la prueba falla y D2 no puede dar la condición por presente.

## Slice S0 — Prototipo navegable

prototipo: salida de D2 sobre una configuración de prueba con una regla presente y tres ausentes, y el texto de la propuesta que vería el operador en el instalador.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Modificar la guarda de `dome_guard.py` o del plugin TypeScript.
- Cambiar `scripts/dome-grant.sh` o su duración (medianoche local).
- Proteger otros directorios de estado con reglas análogas (puede ser una spec posterior si el patrón se repite).
- Escribir la configuración sin aprobación.

## Riesgos

- **Sensación de seguridad.** Que el doctor muestre «todo presente» no prueba que la regla funcione en cada frontend, ni que cubra escrituras indirectas. Mitigación: prueba que intenta la escritura prohibida, directa e indirecta, con la configuración de prueba, además de la lectura (AC-12, D6).
- **Coincidencia de patrón.** Las reglas son frágiles ante cambios del formato de ajustes. Mitigación: D2 compara con el formato actual y AC-9 lo fija; si el formato cambia, falla con 2, no con 0.
- **Fricción.** Una pregunta más en la instalación. Se acepta; una sola pregunta agrupada.
- **Configuración del operador.** Editar los ajustes de usuario es una acción sensible. Solo con aprobación, edición mínima, copia previa (D3).

## Preguntas para la operadora

1. **¿Quién escribe las reglas?**
   - A. El instalador y `/profile-setup`, con aprobación en la pasada (recomendada).
   - B. Solo se muestran y las pega el operador.
   - C. Nadie: se mantiene el límite declarado sin control.
2. **¿Cómo avisa el doctor?**
   - A. Aviso en el doctor y en el arranque (recomendada).
   - B. Solo en el doctor.
   - C. Fallo del doctor.
3. **¿Y los demás frontends?**
   - A. Solo Claude Code ahora; OpenCode en una spec posterior (recomendada).
   - B. Los dos a la vez.

## Dependencias y relación

- Depende de la PR #1784 (concesión diaria de cúpula, SE-436 S5b) para el guion y la guarda.
- Relacionada con las reglas deny en rutas absolutas: `//**/` y cubrir `Edit` y `Write` por separado.
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
