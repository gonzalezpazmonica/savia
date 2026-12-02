---
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-02
author: Savia
phase: A
risk: L4
human_surface: true
related_specs: [SE-343, SE-362, SE-501, SE-544]
origin: "Bloqueo de tres trabajos (Y-VI-1, AY-3/C-0009, parte «yema revocar» de D2): el único camino para aprobar un contrato de Yema exige TTY o ticket de diálogo, y la operadora trabaja desde el móvil (CRIT-036). Código de Yema leído en el repo de Yema (main 0ab314c, cabeza remota verificada el 2026-12-02). Solo spec."
timeline:
  - from: "2026-12-02"
    learned: "2026-12-02"
    value: "PROPOSED"
    source: "orquestadora; encargo de la quema del 2026-12-02"
---
# SE-548 — Aprobar contratos de Yema fusionando una PR

> **Qué es y qué no es.** Una vía más para que la persona apruebe un contrato de Yema: fusionar, en la app de GitHub, una PR que añade o enmienda ese contrato. Yema comprueba la fusión sin terminal. No sustituye a `yema aprobar` con TTY ni con ticket de diálogo; no concede autoridad a ningún agente; no baja ningún umbral. **Es núcleo de autoridad de Yema**: exige TDD cruzado y una PR que fusiona la operadora (SE-362 tier 4; ver «Riesgo y revisión»).

## Problema (verificado en el código de Yema, 2026-12-02)

1. **Aprobar solo se puede con una persona delante de un terminal o de un diálogo.** `nucleo/yema.py:_aprobar` llama a `_persona_presente` (línea 304): o `sys.stdin.isatty()`, o un ticket `aprobaciones/<id>-<huella8>.json` que la puerta escribe al preguntar (`puerta.py` ~1094) y que caduca a los 300 s (`VENTANA_TICKET_S`). Para `activar` y los estados `aprobado`/`activo` hay además un corte duro sin TTY (`yema.py:181`, `HUMANAS`).
2. **Desde el móvil no hay ni lo uno ni lo otro.** La operadora no abre terminal ni teclea huellas (regla CRIT-036), y el diálogo de permisos del arnés no le llega cuando la sesión corre sin ella delante. Su canal real es una pregunta con opciones o el botón de fusionar de la app de GitHub.
3. **El ticket prueba que se preguntó, no quién contestó** (`docs/seguridad.md`, línea 25). La fusión de una PR sí deja un hecho verificable de terceros: GitHub registra quién la fusionó.
4. **Solo un contrato activo.** `contratos/ACTIVO` es un puntero a un único id. `_aprobar` rechaza aprobar `X` si `puerta.activo()` devuelve otro contrato vigente (`yema.py:330-332`: «ya hay un contrato vigente (…): suspéndelo o revócalo antes»). Enmendar el mismo id sí se admite (el id coincide). Consecuencia: **C-0010 está activo, así que aprobar C-0009 exige antes suspender o revocar C-0010; y enmendar C-0010 después de activar C-0009 queda bloqueado por la misma regla.** Los dos trabajos se estorban.
5. **Dato incómodo, para no confundir el bloqueo.** `suspender` y `revocar` están en `GOBIERNO_LIBRE` (`puerta.py:81`) y la CLI no les exige TTY (`HUMANAS = {aprobado, activo}`): hoy un agente puede dejar a Yema sin contrato, que es la dirección segura. Lo que no puede hacer nadie sin TTY es **volver a activar** lo que sigue. Esa asimetría es el bloqueo real de «yema revocar» en D2: revocar es posible, restaurar un contrato vigente no.
6. **Dónde viven hoy los contratos.** En el estado privado `~/.yema/contratos/` (C-0001…C-0010 más `borradores/`), fuera del repo. Una PR solo puede portar contratos que estén versionados en el repo de Yema; hoy ninguno lo está.

## Principio

La fusión de la PR es el acto humano de aprobación; todo lo demás es verificación mecánica que falla cerrado. Un agente puede preparar la PR, proponer la huella y pedir a Yema que aplique la aprobación, pero no puede fusionarla ni fabricar su recibo.

## Qué decide esta spec

### D1 — Contratos candidatos versionados en el repo

Los contratos que se aprueban por PR viven en `gobierno/contratos/<id>.json` del repo de Yema (público). Consecuencia: **solo pueden entrar por esta vía contratos sin datos N2+ ni rutas privadas**; los demás siguen exigiendo TTY o ticket. Yema valida el contrato antes de cualquier otra cosa (paso 0 de D3).

**Rutas del equipo (C-0009, C-0010).** Los dos contratos que motivan la spec llevan hoy rutas absolutas privadas, así que tal cual **no pueden** ir por esta vía. Opción recomendada, con sus consecuencias en el código de Yema:

- El contrato versionado lleva marcadores (`{{ESTADO}}`, `{{REPO}}`) en `ambito.raiz` y `ambito.lectura`. Esa es la **forma vista**: lo que lee y fusiona la persona. Su huella es `huella_vista` y es la que se imprime en el cuerpo de la PR y se pasa en `--huella`.
- `contrato.errores()` exige rutas absolutas (`yema/nucleo/contrato.py:80-90`), así que **no se ejecuta sobre la forma vista** sino sobre la **forma resuelta**: Yema sustituye los marcadores contra el estado privado y valida el resultado. La forma vista solo pasa la comprobación de rutas privadas literales del paso 0.
- `contrato.vigente()` compara `aprobacion.huella` con `huella(c)` en cada decisión (`contrato.py:162-163`). Por eso el contrato materializado guarda la **huella resuelta** en `aprobacion.huella`, y el recibo firmado guarda **las dos** (`huella_vista` y `huella`): la vista ata lo que vio la persona a la fusión (N3); la resuelta es la que `vigente()` verifica. La huella resuelta queda fijada en la aprobación: lo que se materializa es la copia ya resuelta y `vigente()` compara contra esa copia, así que no se vuelve a resolver nada después. Un cambio posterior del estado privado no invalida el contrato; si la persona quiere que rija con otras rutas, aprueba una enmienda (mismo id, versión mayor).
- Sin marcadores, `huella_vista == huella` y el recibo guarda la misma dos veces.

Hasta que la persona decida (OQ-3, bloqueante), S4, AC-8 y AC-10 no pueden darse por cumplidos con esos dos contratos. Un contrato con rutas privadas literales se rechaza en el paso 0 por la comprobación de prefijos (N20); `errores()` por sí solo no lo detecta.

### D2 — Configuración en la política

`gobierno/politica.json` gana un bloque opcional `aprobacion_por_pr` (ausente = vía apagada, comportamiento actual intacto):

```
"aprobacion_por_pr": {
  "repo": "<propietario>/yema",
  "rama": "main",
  "cuenta_aprobadora": "<login de GitHub de la operadora>",
  "cuenta_agentes": "<login de la identidad de los agentes>",
  "carpeta": "gobierno/contratos",
  "prefijos_privados": ["{{HOME}}", "{{ESTADO}}"],
  "ventana_horas": 72
}
```

`prefijos_privados` admite **solo marcadores** (`{{HOME}}`, `{{ESTADO}}`), que Yema resuelve al ejecutar contra el directorio personal de quien lanza la orden y la raíz del estado privado; la política pública nunca lleva una ruta literal, y un valor que no sea marcador se rechaza al arrancar la orden. `cuenta_aprobadora` debe pertenecer literalmente a `aprobadoras` (mismo login, sin mapear nombres); `cuenta_agentes` es obligatoria y distinta de `cuenta_aprobadora`. Cambiar este bloque cambia `huella_politica` y por tanto invalida las aprobaciones firmadas anteriores (comportamiento ya existente con `firma_aprobacion`). **Encender la vía por primera vez es ese cambio**: el contrato activo (C-0010) deja de ser vigente, así que habilitar incluye **reaprobar** el contrato activo (TTY o ticket, una vez, o una enmienda por PR del mismo id). Al habilitar, la operadora fija `merge_sha_base`: el commit de `origin/<rama>` desde el que cuentan las fusiones pendientes (D3.10); se guarda en el estado privado `aprobaciones-pr/BASE` junto con la política, nunca en el repo.

### D3 — Orden `yema aprobar-pr <id> --pr <n> --huella <64 hex>`

Sin TTY y sin ticket: la orden **no** concede nada por sí misma; **verifica** y aplica. La puede lanzar un agente, porque su resultado depende solo de hechos que el agente no controla. `--huella` es la huella completa del contrato que la persona vio en el cuerpo de la PR (D5); sin ella la orden falla. Verificaciones, todas obligatorias, en este orden; la primera que falla aborta y no escribe nada. **Paso previo**: traer `origin/<rama>` (fetch); si falla, no se aprueba. Todas las lecturas de ficheros salen de esa copia ya traída:

0. **Contrato válido y sin rutas privadas**: sobre el fichero de `origin/<rama>`: (a) resolver los marcadores y exigir `contrato.errores()` vacío sobre la forma **resuelta**; (b) comprobar sobre la forma **vista** que ninguna ruta literal cae bajo los prefijos privados de `aprobacion_por_pr.prefijos_privados` (por defecto el directorio personal de quien ejecuta y el estado privado de Yema); un marcador no cuenta como ruta literal. Si falla, rechazo antes de consultar GitHub.
1. **Vía encendida**: existe `aprobacion_por_pr`, `cuenta_aprobadora ∈ aprobadoras` y `cuenta_agentes` presente y distinta de `cuenta_aprobadora`.
2. **PR fusionada de verdad**: la API de GitHub devuelve `merged == true`, `base.ref == rama`, `base.repo == repo` y `merge_commit_sha` no vacío.
3. **El commit está en main**: con la copia traída en el paso previo, `merge_commit_sha` es ancestro de `origin/<rama>` (no basta la API: se comprueba en el grafo local).
4. **Quién fusionó**: `merged_by.login == cuenta_aprobadora`. Cualquier otra cuenta, incluida una app o un bot, falla.
5. **Nadie se autoaprueba**: el autor de la PR (`user.login`) debe ser `cuenta_agentes` y `merged_by.login` debe ser `cuenta_aprobadora`. Si `cuenta_agentes` falta o coincide con `cuenta_aprobadora`, la verificación falla cerrado. Esto solo prueba una persona si la credencial de la aprobadora no está al alcance de los agentes: es una precondición de habilitación (AC-11), no algo que Yema pueda comprobar desde dentro.
6. **La PR solo toca contratos**: los ficheros de la PR están todos bajo `carpeta`, y el contrato `<id>` es **el único** fichero de contrato de la PR (una PR, un solo contrato). Una PR que además toque política, núcleo, pruebas o `.github/` no sirve como aprobación de contrato.
7. **La huella coincide**: `--huella == huella_vista(contrato en merge_commit_sha) == huella_vista(gobierno/contratos/<id>.json en origin/<rama>)` (huella de la forma vista, D1), y ambas son la huella completa de 64 caracteres, no los 8 del atajo de terminal. Además, el fichero en el commit de fusión es idéntico al de `origin/<rama>` hoy (un cambio posterior a la fusión invalida el recibo hasta nueva PR).
8. **Frescura**: la fusión es de hace menos de `ventana_horas`.
9. **Recibo no reutilizado** (D4).
10. **Un solo contrato activo y sin aprobación anterior pendiente** (D6): (a) lo de D6 sobre `puerta.activo()` y `sustituye`; (b) ninguna fusión previa que toque `carpeta` sigue pendiente. Mecanismo: Yema recorre la primera línea de `origin/<rama>` desde `merge_sha_base` hasta `merge_commit_sha`. Una fusión que toca `carpeta` **deja de contar como pendiente** si (i) fue aplicada (recibo de aplicación), (ii) fue descartada (recibo de descarte, D4) o (iii) tiene más de `ventana_horas` (ya no se puede aplicar, N13). Si queda otra pendiente en medio, rechaza con «hay una aprobación anterior sin aplicar» (N18) y no toca `ACTIVO`. Sin recibos previos (primera aplicación) solo cuentan las fusiones posteriores a `merge_sha_base` (N22).

Si algo no se puede comprobar (sin red, API con error, rate limit, JSON inesperado, `git fetch` fallido, ficheros truncados) el resultado es el mismo que si fallara: **no se aprueba**, mensaje con la causa y código de salida distinto de 0. No hay reintento silencioso ni modo degradado.

### D4 — Recibo que liga contrato, SHA y PR

Al verificar con éxito, Yema escribe en el estado privado `aprobaciones-pr/<id>-<sha>.json` (modo 0600, creación exclusiva) y anota un recibo encadenado en `evidencia/<id>.jsonl`:

```
{ "contrato": "<id>", "version": N, "huella_vista": "<64 hex>", "huella": "<64 hex resuelta>", "pr": 123,
  "merge_sha": "<40 hex>", "rama": "main", "merged_by": "<login>",
  "fusionada": "<ISO>", "verificada": "<ISO>", "via": "pr" }
```

- **Recibo de descarte.** Si `aprobar-pr` rechaza por una **causa permanente** (`sustituye` ya no es el activo, la PR no cumple D3.6, huella que no casa, autor o fusionadora incorrectos, fusión caducada, contrato inválido), escribe en `aprobaciones-pr/<id>-<sha>.descartada.json` un recibo terminal firmado con la misma clave HMAC; esa fusión deja de bloquear a las posteriores y su PR no se puede aplicar después (hace falta PR nueva). Una **causa transitoria** (sin red, API con error, rate limit, fetch fallido) no escribe recibo de descarte: la fusión sigue pendiente y se reintenta a mano.
- La clave de unicidad es `(pr, merge_sha)` **y** `(id, version)`; como una PR lleva un solo contrato, no hay ambigüedad. Reutilizar un recibo para otra huella, otro id, otra versión o después de una revocación falla. `revocado` es terminal (`contrato.py` `TERMINALES`): un contrato revocado no revive; lo que se aprueba después es un contrato nuevo (id nuevo).
- **Materialización.** Al aplicar, Yema resuelve los marcadores y copia el fichero a `~/.yema/contratos/<id>.json` en estado `en_revision` (`_aprobar` solo admite `borrador`, `cuestionado`, `candidato` y `en_revision`: `yema/nucleo/yema.py:334-336`; desde `aprobado` rechaza), escribe la aprobación `via: "pr"` con la huella resuelta y aplica `aprobado → aprovisionado → activo`. Si ya existe un `<id>` activo (enmienda del mismo id), la versión anterior se archiva en `contratos/historial/<id>-v<N>.json` antes de sobrescribir; la evidencia `evidencia/<id>.jsonl` solo se añade, nunca se reescribe. Si ya existe un `<id>` en `suspendido`, no se reactiva: la vuelta es un contrato nuevo (D6, D7).
- El recibo entra en `autoridad.aprobacion` del contrato con `via: "pr"`, `pr`, `merge_sha` y `por: cuenta_aprobadora`, y se firma con la misma clave HMAC que hoy usa `firma.py`. La firma cubre ahora también `via`, `pr` y `merge_sha` (ampliar `_mensaje` en `nucleo/firma.py`; las aprobaciones antiguas, sin esos campos, siguen verificando).
- `puerta.activo()` sigue comprobando firma, política y huella en cada decisión: `contrato.vigente()` compara contra la huella resuelta y no se añade ninguna rama que se lo salte.

### D5 — Lo que ve y hace la persona

Escena confirmada con la operadora antes de implementar (puerta de comprensión): *Savia le avisa por pregunta con opciones: «PR #N propone el contrato C-XXXX. Resumen en cinco líneas. ¿Fusionar?». Ella abre la PR en la app de GitHub, lee el resumen que ya lleva el cuerpo y pulsa fusionar. No teclea ninguna huella.* Después la orquestadora lanza `yema aprobar-pr` y le informa en una frase: «C-XXXX activo, recibo de la PR #N». Si falla, el mensaje dice qué comprobación cayó y qué hace falta, sin siglas internas.

El cuerpo de la PR lo genera un guion y lleva: id, versión, huella completa, diferencia respecto al contrato activo, efectos que concede y caducidad.

### D6 — Un solo contrato activo: cómo se resuelve sin bloqueos

La regla se mantiene (un puntero `ACTIVO`, una vigencia). Lo que cambia es que sustituir pasa a ser **una operación atómica declarada en el propio contrato**, no una secuencia de órdenes humanas:

- Un contrato puede llevar `sustituye: "<id>"` (campo material, entra en la huella; por tanto lo ve y lo aprueba la persona al fusionar).
- Al aplicar `aprobar-pr` para un contrato con `sustituye`, y solo entonces, Yema ejecuta en una transacción: verificaciones D3 → suspender el contrato `sustituye` (estado `suspendido`, motivo «sustituido por <id> vía PR #n») → activar el nuevo → mover `ACTIVO`. Si cualquier paso falla, no se toca nada y `ACTIVO` queda como estaba. «Activo» es lo que devuelve `puerta.activo()` (el contrato vigente: puntero `ACTIVO`, firma, política y huella en regla), no el puntero a secas. Si `puerta.activo()` devuelve un contrato y no es el de `sustituye`, falla. Si no devuelve ninguno (p. ej. tras habilitar la vía, cuando C-0010 deja de ser vigente), `sustituye` se admite solo si apunta al id del puntero `ACTIVO`: suspender un contrato ya no vigente es fail-safe.
- Sin `sustituye`, un contrato distinto del activo se rechaza como hoy.
- **El orden entre PR lo da el grafo de main, no una cola oculta**: Yema aplica las aprobaciones por orden de `merge_sha` en la primera línea de `origin/<rama>`. Un contrato cuyo `sustituye` ya no es el activo cuando le toca (porque otro lo sustituyó antes) falla con esa causa, queda descartado (D4) y necesita PR nueva; esa PR nueva no se bloquea por la descartada.

Aplicado a lo que hoy se bloquea mutuamente:

| Caso | Resolución |
|---|---|
| Enmienda de C-0010 (mismo id) | PR que modifica `gobierno/contratos/C-0010.json` con `version` mayor. Sin `sustituye`: el id coincide con el activo y ya se admite. |
| Activar C-0009 | PR con `C-0009.json` y `"sustituye": "C-0010"`. Al fusionar, C-0010 pasa a `suspendido` y C-0009 a activo, en un solo paso. |
| Enmendar C-0010 con C-0009 activo | Ya no es una enmienda: C-0010 está suspendido y `suspendido` no es un origen válido de aprobación. Se aprueba un **contrato nuevo** (id nuevo, p. ej. C-0011, con las cláusulas de C-0010 enmendadas) con `"sustituye": "C-0009"`. |
| Activar C-0009 justo después de habilitar la vía | El cambio de política dejó a C-0010 no vigente. Con `"sustituye": "C-0010"` se admite porque `puerta.activo()` no devuelve ninguno y C-0010 es el puntero `ACTIVO`; si ya se reaprobó C-0010 (D2), vuelve a ser el activo y rige la regla normal. |
| Que ambos rijan a la vez | **No se admite.** Si la operadora los quiere simultáneos, la salida es fusionar las cláusulas de C-0009 en la enmienda de C-0010 y retirar C-0009 como contrato aparte (decisión de la persona, OQ-2). |

La dirección «sustituir» nunca amplía la autoridad total: el nuevo contrato pasa por los mismos `errores()` y por la misma huella que cualquier otro, y la suspensión del anterior es fail-safe.

### D7 — `yema revocar` y la parte de D2 que esperaba

`suspender` y `revocar` siguen sin TTY (es la dirección segura). `revocado` es terminal y desde `suspendido` no se aprueba (D4, D6): no existe «reactivar». Lo que se desbloquea es el camino de vuelta a tener un contrato vigente: una PR de un **contrato nuevo** (id nuevo, con `sustituye` si hay otro activo) o una **enmienda** del contrato activo (mismo id, versión mayor), fusionada por la persona. D2 revoca o suspende sin TTY y, para volver a tener contrato, abre esa PR.

## Casos negativos (los mecánicos con test; fallan cerrado)

| # | Caso | Resultado esperado |
|---|---|---|
| N1 | PR fusionada por otra cuenta (agente, bot, otro usuario) | rechazo: «fusionó <x>, no la aprobadora» |
| N2 | PR fusionada por la cuenta correcta pero el autor no es `cuenta_agentes`; `cuenta_agentes` falta o coincide con la aprobadora | rechazo hasta que exista identidad de agente distinta (OQ-1). Parte no mecánica: que la fusionadora sea una credencial compartida con los agentes no se puede probar desde Yema; se cubre en AC-11 (lista de habilitación, sin test automático) |
| N3 | Huella del fichero fusionado distinta de `--huella` (la que vio la persona) | rechazo, sin escribir recibo |
| N4 | Fichero cambiado en main después de la fusión | rechazo: «el contrato cambió tras la fusión» |
| N5 | PR cerrada sin fusionar, borrador o aún abierta | rechazo |
| N6 | PR fusionada en una rama que no es main | rechazo: «rama base distinta» |
| N7 | `merge_commit_sha` que no es ancestro de `origin/main` (rama fuerza-empujada, reescrita o API desactualizada) | rechazo |
| N8 | Recibo reutilizado: misma PR para otro id, otra versión, o repetida tras `revocar` | rechazo: «recibo ya consumido» |
| N9 | Contrato activo distinto sin `sustituye` | rechazo como hoy; con `sustituye` apuntando a otro id que no es el activo, también |
| N10 | PR que toca ficheros fuera de `gobierno/contratos/` | rechazo |
| N11 | Contrato inválido (`errores()` no vacío) | rechazo antes de verificar GitHub |
| N12 | Sin red, API 4xx/5xx, rate limit, token ausente o caducado, JSON truncado | rechazo, sin reintentos silenciosos |
| N13 | Fusión de hace más de `ventana_horas` | rechazo |
| N14 | Vía apagada (sin `aprobacion_por_pr`) | rechazo; comportamiento anterior intacto |
| N15 | `cuenta_aprobadora` no es una de `aprobadoras` | rechazo al arrancar la orden |
| N16 | Un agente edita `aprobaciones-pr/` o `gobierno/politica.json` para fabricar un recibo | la firma HMAC no casa; la puerta ya veta esas rutas al agente (`firma.CARPETA`; ampliar a `aprobaciones-pr/`) |
| N17 | Intento de que `aprobar-pr` falle a medias dejando `ACTIVO` apuntando a un id no vigente | transacción: o todo o nada; test con fallo inyectado tras suspender |
| N18 | `aprobar-pr` llamado en un orden distinto del de `merge_sha` (la segunda PR primero) | rechazo con causa «hay una aprobación anterior sin aplicar», sin tocar `ACTIVO` |
| N19 | Contrato con marcadores: forma parametrizada válida (pasa 0b) y forma resuelta válida (pasa 0a) | queda vigente: `contrato.vigente()` acepta la huella resuelta guardada; un cambio posterior del estado privado no lo invalida (la copia ya está resuelta) |
| N20 | Contrato con una ruta privada literal (bajo el directorio personal o el estado privado) aunque `errores()` pase | rechazo en el paso 0, antes de consultar GitHub |
| N21 | Fusión no aplicable (p. ej. `sustituye` obsoleto) seguida de una PR nueva correcta | la primera queda descartada (recibo terminal) y la PR nueva se aplica; la vía no se cuelga |
| N22 | En la primera aplicación, sin recibos previos, con fusiones anteriores a `merge_sha_base` que tocaron `carpeta` | solo cuentan las posteriores a `merge_sha_base`; la aplicación procede |

## Riesgo residual y lo que esta spec no resuelve

- **GitHub es el árbitro.** La verificación se apoya en que la cuenta de la operadora no está comprometida y en el estado que devuelve la API. Si GitHub miente o la cuenta cae, esta vía cae con ella. No es peor que el botón de fusionar que ya gobierna `main` de Yema.
- **Si agente y operadora comparten cuenta, la fusión no prueba una persona** (OQ-1). Si los agentes pueden usar la credencial de la persona aprobadora, la fusión no es prueba suficiente. La spec no lo disimula: N2 mantiene la vía **cerrada** hasta que exista una identidad de agente distinta (cuenta de máquina o app con permiso solo de abrir PR, sin fusionar) y la ruleset de `main` impida que esa identidad fusione. Habilitarlo es una acción de la operadora (crear la identidad, retocar la ruleset), no del agente.
- **Un agente nunca fusiona esa PR.** Se refuerza en tres sitios: la identidad de agente no tiene permiso de fusión (OQ-1); `aprobar-pr` rechaza `merged_by != cuenta_aprobadora`; la regla de Savia sobre merges (grant expreso, SE-343) no cambia.
- **El contrato aprobado por PR es público.** Por eso D1 limita la vía a contratos sin datos N2+.

## Alternativas consideradas

1. **Dejar el ticket de diálogo y mejorar el diálogo.** Descartada: no llega al móvil de forma fiable y prueba que se preguntó, no quién contestó.
2. **Aceptar una pregunta con opciones como aprobación.** Descartada como único canal: el entorno de la orquestadora recibe esa respuesta como texto; no es una prueba que Yema pueda verificar por su cuenta. Se mantiene como aviso previo (D5), no como autoridad.
3. **Firmar el merge con una clave de la operadora.** Descartada: pediría custodia de claves en el móvil; la firma de GitHub (`web-flow`) no identifica a quién pulsó el botón, solo que fue GitHub.
4. **Comprobar `Co-Authored-By` o el autor del commit de fusión.** Descartada: el commit de fusión lo crea GitHub y el autor no es quien pulsa; los trailers los escribe quien prepara la PR.
5. **Solo enmiendas sin `sustituye`.** Descartada: C-0009 no cabe como enmienda de C-0010 sin fusionarlos, y eso es una decisión de la persona (OQ-2).

## Riesgo y revisión

- **Riesgo L4, núcleo de autoridad de Yema.** Toca el único punto donde Yema decide que una persona aprobó. Un fallo aquí convierte la autoridad en una casilla que un agente puede marcar.
- **TDD cruzado obligatorio.** Dos juegos de tests independientes, escritos antes del código y sin verse entre ellos: uno de Claude y otro de Codex (otro proveedor). El código pasa **ambos** sumados. Los 22 casos de arriba se reparten así: los pares los escribe Claude, los impares Codex; cada juego añade al menos tres casos propios. Sin el juego de Codex la implementación no se da por completa.
- **PR que fusiona ella.** La implementación va por rama `agent/*` y PR en borrador en el repo de Yema; la fusiona la operadora, y esta spec en Savia también. Ningún agente la aprueba ni la fusiona. Esta spec, por tocar su autoridad, no se aprueba por la vía que define; la primera activación por PR se hace tras fusionar la propia implementación, no antes.
- **Puerta de comprensión.** Toca a una persona (D5). Antes de implementar, la escena de D5 se confirma con ella y se prueba con la PR real de C-0009 en el móvil.

## Slices

| Slice | Contenido | Dependencia |
|---|---|---|
| S0 | Decidir OQ-1 y OQ-2 con la operadora (pregunta con opciones). | — |
| S1 | Tests rojos de Claude (N pares) y de Codex (N impares) sobre un GitHub simulado (`gh` y `git fetch` inyectables). | S0 |
| S2 | `nucleo/aprobacion_pr.py`: verificación D3 y recibo D4; ampliar `_mensaje` de `firma.py`; veto de `aprobaciones-pr/` a los agentes; resolución de marcadores, huella vista/resuelta y comprobación de `prefijos_privados` (paso 0). | S1 |
| S3 | `yema aprobar-pr` y `sustituye` transaccional (D6), con el caso N17. | S2 |
| S4 | Guion que genera el cuerpo de la PR (D5) y mueve C-0009/C-0010 a `gobierno/contratos/` solo si OQ-3 se ha resuelto (rutas parametrizadas). | S3, OQ-3 |
| S5 | Prueba real: PR de un contrato sin rutas privadas (C-0009 si OQ-3 lo permite) fusionada desde la app en el móvil. | S4 |

## Criterios de aceptación

- **AC-1.** `yema aprobar-pr C-XXXX --pr N` activa el contrato sin TTY ni ticket cuando se cumplen las once comprobaciones de D3 (0-10), y solo entonces.
- **AC-2.** Cada caso N1–N22 tiene un test que falla antes de la implementación y pasa después; se muestran las dos salidas.
- **AC-3.** Existen dos juegos de tests independientes (Claude y Codex) y el código pasa ambos.
- **AC-4.** Ninguna comprobación de D3 se puede omitir por configuración, variable de entorno ni argumento. Sin red, el resultado es rechazo.
- **AC-5.** Con `aprobacion_por_pr` ausente, los tests actuales de aprobación por TTY y por ticket pasan sin cambios.
- **AC-6.** `puerta.activo()` rechaza un contrato cuya aprobación `via: "pr"` tenga la firma alterada, el `merge_sha` cambiado o la política modificada.
- **AC-7.** `sustituye` es atómico: un fallo inyectado en cualquier paso deja `ACTIVO` y los estados como estaban (N17).
- **AC-8.** Condicionado a OQ-3. La enmienda de C-0010 y la activación de C-0009 se aplican por orden de fusión, sin orden con TTY. No se promete independencia del orden: si una PR se preparó con un `sustituye` que ya no es el activo, falla cerrada con causa clara y hace falta una PR nueva; nunca se cuelga (N9, N18).
- **AC-9.** Los agentes no pueden escribir en `aprobaciones-pr/` (test de la puerta).
- **AC-10.** Condicionado a OQ-3 (si no, se prueba con un contrato sin rutas privadas). La operadora aprueba C-0009 pulsando fusionar en la app de GitHub en el móvil, sin teclear nada, y recibe el aviso de D5.
- **AC-11.** Es una lista de comprobación de habilitación que verifica la operadora (no tiene test automático; Yema no puede verlo desde dentro): (1) la credencial de GitHub de la persona aprobadora no es accesible desde el entorno de los agentes; (2) la ruleset de `main` del repo de Yema no deja fusionar a `cuenta_agentes`. Mientras la operadora no lo dé por verificado, `aprobacion_por_pr` permanece ausente y la vía apagada.

## Preguntas abiertas (decide la persona)

- **OQ-1. Identidad de agente distinta.** Sin una cuenta o app de GitHub propia de los agentes que no pueda fusionar, la vía no puede arrancar con seguridad (N2). Propuesta recomendada: cuenta de máquina con permiso de abrir PR y empujar a `agent/*`, sin permiso de fusionar, y la ruleset de `main` de Yema sin bypass. La crea la operadora desde la web.
- **OQ-2. C-0009 y C-0010.** ¿Rigen en sucesión (una sustituye a la otra) o se funden en un solo contrato? Recomendada: fundir las cláusulas de C-0009 en la enmienda de C-0010 si el alcance es el mismo; si no, sucesión con `sustituye`.
- **OQ-3 (bloqueante). Contratos privados y rutas de C-0009/C-0010.** Los que lleven datos N2+ no pueden ir en una PR pública. ¿Se deja TTY/ticket para ellos o se abre un repo privado con la misma vía? Además, C-0009 y C-0010 llevan hoy rutas privadas: ¿se parametrizan (recomendada, ver D1) o se quedan en TTY/ticket? Hasta decidirlo no se cumplen S4, AC-8 ni AC-10 con ellos. Para el resto: dejar TTY/ticket; no abrir un repo nuevo todavía.
