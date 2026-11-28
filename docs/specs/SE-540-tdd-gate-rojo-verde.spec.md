---
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-11-28
author: Savia
phase: D
risk: L2
human_surface: false
related_specs: [SPEC-127, SE-336, SE-520, SE-354]
origin: "Análisis de davila7/claude-code-templates del 2026-11-28 (commit 0f656c8787, MIT), pieza «hooks/quality-gates/tdd-gate.sh», que declara derivar de pm-workspace. Adopción decidida por la operadora por pregunta interactiva el 2026-11-28. Verificado en main 232c55af6."
resource: https://github.com/davila7/claude-code-templates/blob/0f656c8787/cli-tool/components/hooks/quality-gates/tdd-gate.sh
timeline:
  - from: "2026-11-28"
    learned: "2026-11-28"
    value: "PROPOSED"
    source: "orquestadora; decisión de adopción de la operadora en pregunta interactiva del 2026-11-28"
---
# SE-540 — El TDD gate exige rojo antes de verde

> **Qué es y qué no es.** Cambia el comportamiento de un gate que ya existe: pasa de «hay un fichero de test» a «un test falló en esta sesión antes de tocar producción y la suite pasó después». No concede nada: solo bloquea antes y mejor. Pero D4 añade un límite de autoridad (el interruptor solo lo crea la persona), así que se trata como pieza de autoridad (ver «Choque con la congelación de autoridad»). No copia código del repositorio externo; se reescribe con su diseño como referencia y con atribución MIT.

## Problema (verificado en main 232c55af6, 2026-11-28)

1. **El gate solo mira si existe un fichero.** `.claude/hooks/tdd-gate.sh:97-110` busca con `find` un `NombreTest.*`, `Nombre.test.*`, `test_Nombre.*`… en todo el repositorio y deja pasar si encuentra uno. Un test que nunca falló, que no se ejecutó o que no prueba el cambio basta para editar producción. El ciclo rojo-verde de `tdd-vertical-slices` y de la norma de los trabajadores («cada cambio de comportamiento lleva un test que falla antes y pasa después») es hoy una promesa del prompt.
2. **Solo mira `Edit` y `Write`.** `tdd-gate.sh:38-41` sale con 0 para cualquier otra herramienta. Una escritura a producción por Bash (`>`, `tee`, `sed -i`, `cat <<EOF > src/x.py`) no pasa por el gate.
3. **Nadie comprueba al cerrar.** No hay comprobación en `Stop` de que la producción tocada en la sesión tenga detrás una suite en verde.
4. **El port de OpenCode replica la misma debilidad.** `.opencode/plugins/guards/tdd-gate.ts:1-10` es un port de la versión de existencia, y el hook bash es el mismo fichero en los dos frontends (`.opencode/hooks` es un enlace a `.claude/hooks`). El registro en Claude Code está en `.claude/settings.json:235` con matcher `Edit|Write`.
5. **Hay exclusiones amplias que siguen valiendo.** `tdd-gate.sh:65-72` excluye `*/scripts/*` y `*/config/*`, y `tdd-gate.sh:49-52` no incluye `.sh`. Esta spec no cambia el alcance de ficheros: cambia qué hace falta para editar lo que ya está en alcance.

La referencia externa (`cli-tool/components/hooks/quality-gates/tdd-gate.sh`, 200 líneas, commit `0f656c8787`) resuelve 1-3 con una máquina de estados por sesión (`idle → test → red → green`), la detección de órdenes de test en `PostToolUse`, el bloqueo de escrituras por Bash y un `Stop` que exige una suite verde posterior al último cambio de producción. Lee el fichero de estado sin `source`, rechaza un directorio de estado que sea enlace o ajeno, y se apaga con `.claude/tdd-gate.off`, que crea la persona.

## Decisión de la operadora (2026-11-28, pregunta interactiva)

> «Guard de solo lectura L1, tdd-gate rojo-verde, Nota de la puerta en Labs»

Esta spec cubre «tdd-gate rojo-verde». El guard de solo lectura L1 va como enmienda de SE-354; la nota de la puerta queda en Labs, fuera de esta spec.

## Choque con la congelación de autoridad (#1668)

La congelación del 2026-11-25 (`docs/ROADMAP.md`) prohíbe fases nuevas de autoridad hasta conectar las fusionadas. Esta spec cambia un gate bloqueante y D4 añade un límite de autoridad, así que **es una fase nueva de una pieza de autoridad**, aunque solo restringe, igual que la enmienda de SE-354. Por eso D4 y el bloqueo de D1 se prueban con **TDD cruzado** (tests de Claude y de Codex escritos por separado y sumados; el código pasa los dos juegos). Que entre o no bajo la congelación lo decide la operadora en la revisión de la PR; esta spec no lo presupone. Si lo deja congelado, S0 (medición de solo lectura) puede hacerse igual porque no cambia ningún comportamiento.

## Qué decide esta spec

### D1 — Máquina de estados por sesión

Estado por `session_id` en `${XDG_RUNTIME_DIR:-$TMPDIR}/savia-tdd-gate-<uid>/<session>`, con permisos 700. El fichero se parsea línea a línea con valores cerrados (`PHASE=idle|test|red|green`, `PROD_DIRTY=0|1`); nunca se ejecuta. Directorio que es enlace, que no es de la persona o que no se puede crear: el gate **bloquea** (fail-closed) en vez de salir con 0 como hace la referencia.

| Evento | Condición | Transición |
|---|---|---|
| PreToolUse `Edit`/`Write`/`MultiEdit` | fichero de test | → `test` |
| PostToolUse `Bash` | orden de test con salida ≠ 0 y fase `test` | → `red` |
| PostToolUse `Bash` | orden de test con salida 0 y fase `red` | → `green`; `PROD_DIRTY=0` si fue la suite completa |
| PostToolUse `Bash` | orden de test con salida 0 justo tras cambiar un test | se queda en `test` y avisa: «el test nuevo no ha fallado todavía» |
| PostToolUse `Bash` | suite completa con salida 0 en cualquier fase | `PROD_DIRTY=0`; la fase no cambia salvo en `red`, que pasa a `green` |
| PreToolUse escritura a producción | fase `red` o `green` | permitido; `PROD_DIRTY=1` |
| PreToolUse escritura a producción | fase `idle` o `test` | **bloqueo** (exit 2) con el motivo y el paso siguiente |
| Stop | `PROD_DIRTY=1` | bloqueo: falta una suite verde posterior al último cambio |

**Suite completa** es la orden de test declarada para el proyecto en `**Test command:**` (D2) ejecutada tal cual, sin filtro de ficheros, de tests ni de nombres añadido (`-k`, `-f`, `--filter`, rutas sueltas). Sin orden declarada no hay suite completa: la forma completa cambia por herramienta (`go test` sin `./...` prueba solo el paquete actual; `bats` sin ruta falla), así que el hook no la adivina, ninguna orden limpia `PROD_DIRTY` y el aviso de Stop dice que falta declarar `**Test command:**`. Una orden con filtro cuenta como orden de test para las transiciones de fase, nunca para limpiar `PROD_DIRTY`.

### D2 — Qué es una orden de test

Una lista cerrada en el propio hook: `bats`, `pytest`, `python3 -m pytest|unittest`, `npm|pnpm|bun test`, `npx vitest|jest`, `node --test`, `go test`, `cargo test`, `dotnet test`, `mvn test`, `gradle test`, `./gradlew test`, `bash scripts/validate-ci-local.sh`. Un proyecto puede añadir la suya en `projects/<p>/CLAUDE.md` con `**Test command:** …`; el hook la lee como literal, nunca como patrón. La raíz del workspace (sesiones fuera de `projects/<p>`, el caso más frecuente) declara la suya con la misma línea en el `CLAUDE.md` raíz; hoy no existe, S1 propone una en su PR y la fija la operadora. `bash scripts/validate-ci-local.sh`, con o sin `--quick`, es orden de test para las fases, pero no es suite completa salvo que sea literalmente la orden declarada. Una orden con tubería (`| tail`, `| grep`, `| head`…), encadenada con `;`, `&&` o `||`, dentro de un subshell o de una sustitución, o con el código de salida redirigido, no cuenta como rojo ni como verde (el código de salida que ve el hook puede ser el del último eslabón, como `tail` o `true`), no limpia `PROD_DIRTY` y el hook lo dice. No se confía en `pipefail`: el hook no ve las opciones del shell.

### D3 — Escrituras a producción por Bash

En `PreToolUse Bash`, tras quitar los cuerpos de heredoc, se buscan destinos de escritura (`>`, `>>`, `tee`, `sed -i`, `perl -i`, `cp`/`mv` hacia un fichero de producción). Si el destino es producción según las reglas actuales de `tdd-gate.sh:45-72`, se aplica D1. Un destino que no se puede resolver con certeza (variable, sustitución de orden) en fase `idle`/`test` bloquea.

### D4 — Interruptor de la persona

`.claude/tdd-gate.off` en la raíz del proyecto apaga el gate para ese proyecto. Lo crea la persona desde su terminal. El propio gate **bloquea** que un agente lo cree (`Write`, `Edit` o Bash con ese destino): la referencia solo lo pide en el mensaje. Al apagarse, el hook escribe una línea en `output/agent-runs/tdd-gate-off.log` con fecha y proyecto, sin contenido.

### D5 — Paridad Claude Code y OpenCode

El port TS (`.opencode/plugins/guards/tdd-gate.ts`) implementa la misma tabla. La paridad se prueba con el corpus compartido de veredictos (`.opencode/plugins/__tests__/guard-corpus-cli.ts`, SE-510 AC-7): las mismas entradas dan el mismo veredicto en los dos lados. Hoy cada caso del corpus es `{id, tool, command, cwd}` (`guard-corpus-cli.ts:3`), sin sesión ni estado previo: S2 añade un campo opcional `state` (fase y `PROD_DIRTY` de partida) para poder probar una máquina de estados con la misma entrada.

### D6 — Atribución

La cabecera del hook cita la referencia (davila7/claude-code-templates, commit `0f656c8787`, MIT) como diseño, no como código copiado.

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Medición de solo lectura: (a) con el gate actual en modo auditoría, cuántas sesiones de `agent/*` de la última semana habrían quedado bloqueadas por D1 y D3 (de `output/agent-runs/` y los transcripts); sale una cifra y la lista de proyectos sin orden de test reconocible. (b) Captura de la entrada real de PostToolUse Bash en Claude Code y en OpenCode, con una orden que sale con 0 y otra que sale con ≠ 0 (hook de registro de solo nombres de campo y su tipo, sin argumentos ni salida): qué campo trae el código de salida, si existe, y si una orden fallida llega por PostToolUse o por otro evento | 1 |
| S1 | Máquina de estados, D2 y D4 en bash, con bats; registro en `PostToolUse Bash` y `Stop` | 2 |
| S2 | D3 (escrituras por Bash) y port TS con el corpus de paridad (D5) | 2 |

**Regla de S0 (b):** las transiciones `test→red` y `red→green` dependen de un código de salida fiable. Hoy ningún hook del repositorio lo lee: todos leen `tool_response.output` o `.content`. Si S0 no encuentra un campo fiable en un frontend, **sin campo fiable no hay rojo-verde en ese frontend**: allí el gate se queda en su comportamiento actual y la spec lo declara; no se infiere el código de salida del texto de la salida.

S1 sale en modo aviso (`additionalContext`, sin bloquear) una semana; pasa a bloqueante con la revisión de la PR de S2, la cifra de S0 delante y la orden de la raíz declarada (sin ella, Stop bloquearía siempre en la raíz).

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | Editar producción en fase `idle` con un test ya existente en el repositorio bloquea (hoy pasa: caso de regresión del problema 1) | S1 |
| AC-2 | Secuencia test → orden de test que falla → editar producción → orden que pasa: permitido en cada paso y fase final `green` | S1 |
| AC-3 | **Negativo:** cambiar un test y que la orden pase a la primera no abre producción; el aviso «no ha fallado todavía» aparece | S1 |
| AC-4 | **Negativo:** `pytest … \| tail -5` con fallo real no cuenta como rojo y el hook explica por qué; en fase `green` con `PROD_DIRTY=1`, `pytest \| tail -5` y `pytest \|\| true` con fallos reales no limpian `PROD_DIRTY` y `Stop` sigue bloqueando | S1 |
| AC-5 | **Negativo:** fichero de estado con `PHASE=$(touch /tmp/x)` no ejecuta nada (fichero testigo ausente) y se trata como `idle` | S1 |
| AC-6 | **Negativo:** directorio de estado que es un enlace simbólico: bloqueo, no salida 0 | S1 |
| AC-7 | `Stop` con `PROD_DIRTY=1` bloquea; tras una suite completa en verde, deja cerrar | S1 |
| AC-8 | **Negativo:** un agente que intenta crear `.claude/tdd-gate.off` por `Write` o por `touch` queda bloqueado | S1 |
| AC-9 | Con `.claude/tdd-gate.off` creado por la persona, ninguna transición bloquea y queda una línea en el log | S1 |
| AC-10 | **Negativo:** `echo x > src/app.py` en fase `idle` bloquea; el mismo texto dentro de un heredoc que escribe un test no | S2 |
| AC-11 | El corpus de paridad da el mismo veredicto en bash y TS para todas las entradas de AC-1 a AC-10 | S2 |
| AC-12 | Los 22 tests actuales de `tests/hooks/test-tdd-gate.bats` siguen verdes o se reescriben con motivo en la PR (el criterio de «existe test» cambia a propósito) | S1 |
| AC-13 | **Negativo (regresión):** rojo → verde con la suite completa → otra edición de producción en `green` (`PROD_DIRTY=1`) → suite completa en verde: `PROD_DIRTY=0` y `Stop` deja cerrar; con la misma secuencia y una orden filtrada al final, `Stop` sigue bloqueando | S1 |

## Fuera de alcance

- Ampliar el alcance de ficheros (`.sh`, `scripts/`, `config/`). Se decide con los datos de S0, en otra spec si hace falta.
- Medir cobertura o mutación: es otra herramienta (`mutation-audit`).
- Instalar nada del repositorio externo.

## Riesgos

- **Falsos bloqueos** en proyectos sin orden de test reconocible. *Mitigación:* S0 los cuenta, D2 deja declarar la orden por proyecto y D4 es el interruptor de la persona.
- **El modelo aprende a fabricar un rojo** (un test que falla a propósito y luego se arregla sin relación con el cambio). El gate no lo distingue. *Mitigación:* la revisión humana (E1) sigue siendo la que juzga el test; el gate solo garantiza el orden.
- **Estado por sesión en sesiones largas** con varios cambios: una fase `green` de un cambio anterior abre producción para el siguiente hasta que se toque otro test. Se acepta, igual que la referencia; `Stop` sigue exigiendo la suite.

## OpenCode Implementation Plan

### Bindings touched
- `.claude/hooks/tdd-gate.sh` (compartido vía `.opencode/hooks`), `.opencode/plugins/guards/tdd-gate.ts`
- `.claude/settings.json`: registros nuevos en `PostToolUse Bash` y `Stop` (los hace la operadora: ruta prohibida para agentes)

### Verification protocol
```bash
bats tests/hooks/test-tdd-gate.bats
bun test .opencode/plugins/__tests__/tdd-gate.test.ts
```

### Portability classification
- Hook bash compartido; port TS con corpus de paridad.

## Aprobación

Pendiente. La decisión del 2026-11-28 fija qué se adopta; aprobar esta spec es otra decisión.
