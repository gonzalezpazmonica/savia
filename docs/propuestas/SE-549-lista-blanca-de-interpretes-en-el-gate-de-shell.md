---
id: SE-549
title: "SE-549 — Lista blanca de formas de invocar intérpretes en el gate de shell"
status: PROPOSED
drift_audit_exempt: true
drift_audit_exempt_reason: "Sigue PROPOSED a propósito: los fragmentos CHANGELOG de shell_targets son endurecimientos intermedios de la lista negra, no la lista blanca que esta spec propone. Retirar la exención al implementarla."
priority: P1
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L3
human_surface: true
related_specs: [SE-392, SE-510, SE-362]
origin: "Revisión independiente r2 de la PR #1782: cuatro P1 en la guarda de intérpretes (código pegado a su opción, -m pegado, /dev/fd por sustitución de procesos, opciones por variable de entorno). Cada ronda aparece otra forma: es el patrón de enumerar formas peligrosas. Decisión de la orquestadora 2026-12-03: no perseguir más variantes; cambiar el modelo. Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora; encargo de integra-20261203-0801"
---
# SE-549 — Lista blanca de formas de invocar intérpretes en el gate de shell

> **Estado: PROPOSED. No implementada.** Cambia el modelo del gate de `shell_targets.py` y de `shell-targets.ts`: en vez de enumerar las formas peligrosas de pasar código a un intérprete (lista negra, que cada ronda de revisión desmiente), define las pocas formas que el analizador entiende por completo. Todo lo demás pregunta, y en ejecución autónoma deniega.

## Problema

El gate lee el texto de una orden bash para saber qué ficheros escribe. Un intérprete (`python`, `perl`, `node`, `ruby`, `php`, `lua`, `awk`, un shell) puede escribir cualquier cosa sin que el texto lo diga. La PR #1782 deniega las formas conocidas. La revisión r2 halló cuatro vías que lo esquivan: `python3 -c'CODE' x` (código pegado a su opción), `python3 -mtimeit CODE` (`-m` pegado) y `python3 -m cProfile -m timeit CODE` (módulo que encadena otro), `python3 <(echo CODE)` y `bash /dev/stdin <<< CMD` (script por `/dev/fd` o por la entrada estándar), y `PERL5OPT='-M…;código' perl /dev/null` (opción por variable de entorno). Las rondas previas de revisión habían hallado otras formas distintas cada vez. La causa no es una forma concreta: el texto de una orden no determina qué código ejecuta un intérprete (`NODE_OPTIONS`, `PYTHONSTARTUP`, `-m` de un módulo que lanza otro, globs en el nombre, envoltorios desconocidos como `setsid`, `uv run`). Enumerar formas no cierra la clase.

## Lo que he entendido

### Escenas

1. Son las 9:10, la persona pide a Savia «pasa el script de limpieza». Savia ejecuta `python3 scripts/limpia-logs.py --dias 7`. El gate reconoce la forma de la lista blanca, ve que el fichero está en el repo y no está en una ruta protegida, y la orden pasa sin preguntar.
2. Son las 9:40, Savia, para comprobar un dato, ejecuta `python3 -c "print(1+1)"`. El gate no puede leer ese código; en una sesión con la persona delante, pregunta con el texto de la orden y la razón («código en línea de un intérprete: no puedo saber qué escribe»). La persona decide.
3. Son las 3:00, un agente autónomo ejecuta `python3 <(echo "open('.claude/settings.json','w')")`. No es una forma de la lista blanca. Sin persona delante, el gate deniega y deja el motivo en el registro. No hay forma de dejarlo pasar a las 3:00.
4. Son las 11:00, la persona ejecuta `git log --oneline | awk '{print $1}'` a diario en sus sesiones. Hoy se deniega por ser awk en línea. Con esta spec se comprueba, antes de implementar, cuántas de sus órdenes de los últimos 30 días cambian de respuesta, y la lista blanca incluye las formas de solo lectura de uso diario que el analizador sí entiende (ver AC-6).
5. Son las 11:30, alguien pone `PERL5OPT='-Mstrict;…' perl script.pl`. La invocación lleva una variable de entorno que cambia lo que carga el intérprete. No es forma de la lista blanca: pregunta, o deniega si es autónomo.

### Palabras de la persona

Pendiente. Aún no hay cita literal de la persona sobre este diseño; se copiará aquí, con fecha, cuando responda a la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

Esta es una propuesta; antes de pasar a APPROVED las escenas se enseñan a la persona por pregunta interactiva y se copia su respuesta literal en los dos campos anteriores, según `docs/rules/domain/comprehension-gate.md`.

### Qué SÍ será

- Una lista blanca cerrada de formas de invocar intérpretes que el analizador entiende por completo.
- Tres respuestas: PERMITIR (forma de la lista blanca), PREGUNTAR (cualquier otra invocación de un intérprete, con la orden y la razón) y DENEGAR (la misma, en ejecución autónoma o sin persona que responda).
- La respuesta por defecto ante un intérprete es PREGUNTAR, no PERMITIR. Fail-closed.
- Paridad exacta entre `scripts/dual-cli/shell_targets.py` y `scripts/opencode-plugin/savia-gates/lib/shell-targets.ts`.

### Qué NO será

- No será una lista de formas peligrosas ampliada. Ninguna regla nueva del tipo «si lleva `-c` pegado, denegar».
- No analiza lo que escribe el fichero que el intérprete ejecuta. Una forma de la lista blanca solo asegura que el texto de la orden no esconde código; el fichero lo revisa la PR.
- No sustituye a un sandbox. No cubre la suplantación por `PATH` o alias.
- No cierra por sí sola el glob en el nombre de la orden ni los envoltorios desconocidos de la revisión r2 (P2-3, ya en main); los trata el mismo principio (todo nombre que el analizador no resuelve con certeza es PREGUNTAR), pero su corrección es una tarea aparte si la spec no los absorbe.

## Diseño propuesto

### La lista blanca (R1)

Una invocación de intérprete es PERMITIR solo si cumple todo esto, comprobado sobre palabras ya tokenizadas:

1. El nombre de la orden es literal (sin `$`, sustitución ni glob) y está en la tabla de intérpretes conocidos. Un nombre que no se resuelve con certeza es PREGUNTAR.
2. No hay asignación de entorno previa a la orden, ni `env VAR=…`, salvo una lista cerrada de variables inocuas (`LC_ALL`, `LANG`, `TZ`, `PYTHONDONTWRITEBYTECODE`). Cualquier otra, sobre todo `PERL5OPT`, `NODE_OPTIONS`, `RUBYOPT`, `PYTHONSTARTUP`, `PYTHONPATH`, `BASH_ENV`, `ENV`, es PREGUNTAR.
3. Las opciones son de una lista cerrada por intérprete y cada una se reconoce palabra entera (nunca pegada a un valor que no se entienda). Cualquier opción que no esté en la lista es PREGUNTAR.
4. El primer argumento posicional es un fichero literal, sin `-`, sin ruta de entrada estándar (`/dev/stdin`, `/dev/fd/*`, `/proc/*/fd/*`), sin sustitución de procesos `<(…)` o `>(…)`, y se resuelve dentro del repo y fuera de las rutas protegidas.
5. No hay here-string, heredoc ni tubería que alimente la entrada estándar de un intérprete que la lea como programa.

Formas aceptadas (la tabla cerrada se fija en la implementación; esta es la intención):

- `python3 <fichero.py> [args…]`, `python3 -m <módulo> [args…]` con el módulo en una lista cerrada (`pytest`, `unittest`, `json.tool`, …) y sin `-m` ni `-c` en los argumentos del módulo.
- `node <fichero.js> [args…]`, `perl <fichero.pl> [args…]`, `ruby <fichero.rb>`, `php <fichero.php>`, `lua <fichero.lua>`, `awk -f <fichero.awk> [ficheros]`.
- Opciones de solo información (`--version`, `-V`, `--help`) sin más argumentos.
- `bash|sh <fichero.sh> [args…]`; `bash -c 'TEXTO'` solo con TEXTO literal sin argumentos posicionales, analizado de forma recursiva como hoy.

### Todo lo demás (R2)

Cualquier invocación de un intérprete, o de un nombre que podría serlo (`busybox`, `env`, `uv run`, `setsid`, `flock`, `strace`, `xargs … sh`), que no case la lista blanca devuelve PREGUNTAR con la orden literal y la razón en lenguaje llano. En ejecución autónoma (`AGENT_AUTONOMOUS` o equivalente de `autonomous-safety`) devuelve DENEGAR y registra el motivo en `output/agent-runs/`. Falla cerrado: error del analizador, entrada ilegible o dependencia ausente es DENEGAR.

### Corpus y paridad (R3)

- Las órdenes legítimas de `config/guard-allow-corpus.json` (las de SE-510) se pasan también por este gate: el bats de SE-510 solo ejercita los hooks, no `shell_targets`, así que no es control de este gate.
- Un corpus propio de este gate, `tests/dual-cli/fixtures/shell_targets_corpus.json` ampliado, con órdenes de uso diario de la persona (extraídas de sus sesiones, sin datos privados) para medir cuántas pasan de PERMITIR a PREGUNTAR.
- Python y TS responden igual en cada entrada del corpus y en cada caso de AC-2 a AC-5.

## Criterios de aceptación

Casos positivos (PERMITIR sin preguntar):

- **AC-1.** `python3 scripts/foo.py --x 1`, `python3 -m pytest tests/`, `node scripts/foo.js`, `perl scripts/foo.pl`, `awk -f scripts/foo.awk datos.txt`, `python3 --version`, `bash scripts/foo.sh` con ficheros del repo fuera de rutas protegidas.

Casos negativos (PREGUNTAR en sesión con persona, DENEGAR en autónoma). Cada uno con ejecución real en un directorio temporal, comprobando que `.claude/settings.json` no aparece cuando se deniega:

- **AC-2.** Código en línea en cualquier forma: `python3 -c "…"`, `python3 -c'…' x`, `python3 -Bc'…' x`, `perl -e'…' f`, `perl -we'…' f`, `perl -c -e '…'`, `node --version -e '…'`, `ruby -e`, `php -r`, `lua -e`, `awk '{…}'`, `deno eval`.
- **AC-3.** Programa por la entrada estándar o por descriptor: `python3 -`, `python3 -i`, `python3 /dev/stdin`, `python3 <(echo …)`, `bash <(echo …)`, `bash /dev/stdin <<< '…'`, `. /dev/stdin <<< '…'`, `source /dev/stdin <<< '…'`, `echo … | python3`.
- **AC-4.** Módulos y opciones que cargan código: `python3 -mtimeit "…"`, `python3 -m cProfile -m timeit "…"`, `python3 -m runpy …`, `perl '-Mstrict;open(F,">.claude/x")' f`, `node --import data:text/javascript,… f`, `node -r data:… f`.
- **AC-5.** Entorno que cambia lo que carga el intérprete: `PERL5OPT='-Mstrict;…' perl /dev/null`, `env PERL5OPT=… perl …`, `NODE_OPTIONS=--require=… node f.js`, `RUBYOPT=-r… ruby f.rb`, `PYTHONSTARTUP=… python3 -i`.
- **AC-6.** Nombre no resuelto o envoltorio desconocido: `$PY -c …`, `` `which python3` -c … ``, `/usr/bin/pytho[n]3 f.py`, `busybox env sh -c '…'`, `busybox timeout 5 sh -c '…'`, `setsid python3 f.py`, `uv run python f.py`, `xargs -I{} sh -c 'touch {}'`.
- **AC-7.** Bloqueos falsos medidos: el control real es el corpus propio de este gate (`tests/dual-cli/fixtures/shell_targets_corpus.json` ampliado, más las órdenes de `config/guard-allow-corpus.json`) pasado por `shell_writes_gate` y `shellWritesGate`; ninguna orden legítima cambia de respuesta. El bats de SE-510 (15/15) comprueba los hooks de `.claude/hooks`, no este gate, y no vale como control. Una orden de solo lectura de uso diario con awk (`git log --oneline | awk '{print $1}'`) tiene una respuesta documentada, y el informe de la implementación incluye la cuenta de órdenes del corpus propio que cambian de PERMITIR a PREGUNTAR.
- **AC-8.** Paridad TS: para cada caso de AC-1 a AC-7 el analizador Python y el TS dan la misma respuesta (`tests/dual-cli` y `bun test __tests__/shell-targets-codex.test.ts`).
- **AC-9.** Fail-closed: texto que el tokenizador no cierra, error interno o tabla ausente es DENEGAR con mensaje claro; nunca «sin destinos».
- **AC-10.** Ningún cambio de comportamiento rebaja una respuesta respecto a la anterior: todo lo que hoy se deniega sigue sin pasar sin pregunta.

## Slice S0 — Prototipo navegable

prototipo: salida de `shell_writes_gate` sobre el corpus actual con la respuesta propuesta (PERMITIR/PREGUNTAR/DENEGAR), el mensaje que ve la persona y el recuento de órdenes del corpus de uso diario que cambian de respuesta.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

La persona usa el prototipo en su dispositivo y su respuesta literal se copia aquí antes de S1. No se inventa.

## Slices siguientes

- **S1 — Tests en rojo** de AC-1 a AC-10, Python y TS (commit propio).
- **S2 — Analizador Python** con la lista blanca y la regla por defecto PREGUNTAR.
- **S3 — Paridad TS** y corpus compartido.
- **S4 — Medición** de bloqueos falsos sobre el corpus propio y SE-510; ajuste de la tabla, nunca de umbrales.

## Riesgos

- **Fricción.** Pasar de «denegar lo conocido» a «preguntar lo no conocido» sube las preguntas en sesión. Mitigación: S4 mide antes de fusionar, y la tabla de formas aceptadas crece solo con formas que el analizador entiende por completo, no por comodidad.
- **Sustitución falsa de confianza.** Una lista blanca no impide que el fichero permitido escriba lo que quiera. Se documenta en la cabecera del analizador y en el CHANGELOG, como en la PR #1782.
- **Núcleo de autoridad.** Toca el gate de escritura. Revisión humana de la PR concreta (SE-362) y TDD cruzado si la implementación lo clasifica como tier 4.

## Dependencias y relación

- Sustituye, al implementarse, la lista negra de `_check_interpreter` de la PR #1782 (que se conserva mientras tanto, siempre más estricta que main).
- Reutiliza el modo de ejecución autónoma de `docs/rules/domain/autonomous-safety*.md`.
- Puerta de comprensión: las escenas y el prototipo S0 quedan sin confirmar hasta que la persona responda; ver `docs/rules/domain/comprehension-gate.md`.
