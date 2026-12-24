# Pulse — el latido de la planta de trabajo

> SE-518. Proyecto público junto a Soul. Estado y configuración del operador: **siempre fuera del repo**.

## Qué es

Núcleo determinista, sin modelo en el camino crítico, que publica lo que pasa en la planta de trabajo (trabajos, propuestas, latido) mediante ficheros locales que lee Soul. Python estándar ≥ 3.9, sin dependencias (D2).

## Bloqueos del guard de efectos (SE-508)

`pulse latido` y `pulse deliver` publican como `PENDIENTE_MANANA` lo que el guard de MCP y web rechazó sin nadie delante en las últimas 24 h (`pulse/efectos.py`). Lee `output/mcp-effect-guard/decisions.jsonl` de la copia principal y sus worktrees; `PULSE_EFECTOS_REGISTRO` (rutas separadas por `:`) las sustituye. Solo lectura del registro. Este aviso no lanza notificación del sistema (no despierta a nadie): queda en `inbox` y `status`. Qué bloqueos iban en cada aviso se anota en `efectos.json` (solo lo escribe y lee Pulse) para no repetir lo que Soul acusó; ilegible, se repite. Una fecha a más de 5 minutos en el futuro es una línea ilegible. Pruebas: `tests/test_efectos.py`.

## Estado: slice S1

Hecho: contratos con esquema y validador (`schemas/`, `pulse/schema.py`), lanzador que emite inicio, latido y fin con código y clase (`pulse run`), `pulse status`, `pulse inbox` y canal de respaldo (`pulse deliver`).
No hecho (slices posteriores): planificador, política de integración (S2), señales tipadas (S3), freno y volante (S4), el resto de S5 (abajo), servicio de usuario y configuración (S7).

## S5: en parte (no está hecho)

Hecho: `pulse status` enseña, en dos líneas, las ejecuciones terminadas (bien, con fallo, interrumpidas), los relanzamientos y la duración (la del medio y la suma) de todo el registro (`pulse/metricas.py`; en `--json`, clave `metricas`). Una ejecución es un lanzamiento (`job_id`, `intento`); la empezada y sin terminar no cuenta. Sin el evento necesario: «sin datos», nunca 0. Con una sola línea ilegible, o el fichero entero, no se calcula nada y se dice (AC-26, parte de ejecuciones). De las métricas solo salen cifras. En `status`, la fase de un latido se oculta desde la primera ruta absoluta posible hasta el final («/» que no sigue a un nombre, «/» pegada a una opción, o `home`, `Users`, `root` tras un nombre), y los enlaces de las peticiones pendientes se cambian por «(enlace en pulse inbox)». Una prueba estática comprueba que el núcleo no importa ninguna biblioteca de red (AC-27). Pruebas: `tests/test_metricas.py`.

Falta:
- Propuestas fusionadas por día y tiempo de creación a fusión: `pr_created` y `pr_merged` tienen orden (`pulse pr-event`), pero en este repo nadie la llama.
- Horas por modelo y por propuesta, y coste real: `job_started` admite `modelo` y `propuesta`; sin desglose todavía.
- Sin evento emisor, «sin datos»: `review_hold`, `review_advisory`, `pr_closed_unmerged`, `quota_error`, `review_opened_by_operator`; con ellos, rondas, HOLD por familia, consultivos abiertos, arreglos, espera por revisión y peticiones sin abrir (AC-22 a AC-25, AC-28 a AC-31).
- Avisos e interrupciones por día.
- AC-27: `job_id` y `fase` son texto que elige quien lanza; un nombre de persona u organización escrito ahí no se detecta (hace falta la lista privada de términos, S7). El `job_id` sale también en el texto de las peticiones pendientes, y el aviso de bloqueos del guard lleva los nombres de los sitios web bloqueados.
- AC-27: una ruta pegada a un nombre fuera de las carpetas de cuentas (`x_/srv/…`) no se distingue de una relativa y sale entera. El fichero del registro no se filtra al escribir.
- Una sola línea ilegible apaga las métricas hasta que alguien la aparte a mano de `eventos.jsonl` (guardando copia): el registro es de solo añadir y no hay orden para hacerlo.

## Contratos (raíz de datos del usuario: `$PULSE_DATA_DIR` o `<datos de usuario>/savia/pulse`)

| Fichero | Escribe | Lee |
|---|---|---|
| `eventos.jsonl` | Pulse | Soul, `pulse status` |
| `peticiones.json` | Pulse | Soul |
| `latido.json` | Pulse | Soul, `pulse status` |
| `presencia.json` | Soul | Pulse |
| `acuses.jsonl` | Soul | Pulse |

Reglas: un único escritor por fichero; los ficheros que Pulse lee deben ser del usuario y no escribibles por grupo ni por otros (si no, `FALLIDA`); ausente = `SIN_CONECTAR`; nunca «vacío»; dato sin nivel = N4. Los esquemas de `schemas/` son la fuente de verdad también para Soul.

## Uso

```
bin/pulse run --job-id ID [--ttl S] -- orden args...   # lanza y registra inicio y fin
bin/pulse job-start|job-beat|job-finish ...            # para lanzadores externos
bin/pulse latido --pasada N [--ttl S]                  # lo llama el bucle en cada pasada
bin/pulse deliver                                      # una pasada del canal de respaldo
bin/pulse status | inbox
bin/pulse catalogo [--repo RAIZ]                       # SE-532 S3: deriva del catálogo de agentes
bin/pulse nocturna                                     # SE-518 A1 S1n: revisión diaria de la comprobación nocturna
```

`pulse catalogo` compara lo que generaría `scripts/agents-opencode-convert.sh` desde `.claude/agents/` con lo presente en `.opencode/agents/` (los agentes de `.opencode` sin par son de SE-253 y no cuentan). Si difieren emite `catalogo_deriva` (solo nombres de agentes, huellas y motivo; nunca contenido); al coincidir de nuevo emite `catalogo_resuelto`. Un evento por cambio: el mismo conjunto de agentes no repite. `pulse status` lo dice en una línea llana: «Agentes desajustados con el repositorio: …» si hay deriva, «Catálogo de agentes: sin deriva» o «sin datos», según el último evento. Fail-closed: conversor roto, catálogo vacío o ledger ilegible fallan sin escribir. Nadie lo invoca todavía de forma periódica: es una orden que el bucle puede llamar.

`pulse nocturna` (SE-518 A1, S1n) mira una vez al día, solo en lectura (`gh run list`, única orden permitida), la última ejecución terminada del flujo configurado en `PULSE_NOCTURNA_REPO` y `PULSE_NOCTURNA_FLUJO` (fuera del repo), solo en la rama `PULSE_NOCTURNA_RAMA` (por defecto `main`; `--branch` y además filtro por `headBranch`, sin el campo la respuesta es ilegible). Verde y de menos de 26 h: una línea en `pulse status` y nada más. Fallo, cancelada, sin ejecución en 26 h o consulta imposible (sin `gh`, sin sesión, tiempo agotado, respuesta ilegible): una petición en «Esperan algo de ti» con el contador de noches seguidas, renovada cada día; un fallo de consulta no reinicia ni suma la racha, y una segunda pasada el mismo día (UTC) no suma noche. Al volver a verde se cierra la petición y se anota la longitud (`nocturna_racha_cerrada`). Eventos nuevos `nocturna_comprobada` y `nocturna_racha_cerrada`: solo contadores y conjuntos cerrados, sin URL, repo ni salida de la consulta. Sin configuración sale con 1 y no consulta; con rojo o sin poder mirar sale con 0 (lo observado queda en el ledger). La primera pasada sobre un flujo que ya llevaba días en rojo cuenta «anoche»: la racha empieza a contar desde que Pulse mira. Unidad y temporizador de ejemplo (sin instalar) y pasos de activación: `systemd/README.md`.

Salidas: 0 bien, 1 rechazado por el estado, 2 entrada inválida (también un dato fuera de contrato, como un rango o una fecha imposible). Excepción: `pulse run` devuelve el código de la orden; si Pulse la rechaza antes de lanzarla, no hay `job_started` en el ledger. Si lanzó la orden pero no pudo anotar el fin (por ejemplo, `peticiones.json` ilegible o lleno), el trabajo consta en marcha y el aviso da la orden exacta: `pulse job-finish --job-id ID --rc N`. `pulse status` separa «Avisos» (fines correctos, no piden nada) de «Esperan algo de ti», dice el modo (siempre observar hasta S7) y da las edades en «2 h 5 min»; `pulse inbox` resume en una línea los fines correctos (2 o más) y deja completas las peticiones que piden algo. `pulse deliver` con otra pasada en curso sale con 0 sin avisar; con el ledger o `peticiones.json` ilegibles no avisa y sale con 1 (ausente = lista vacía; `pulse status` dice «Estado degradado» si no puede leer los pendientes).

Señales en `pulse run`: SIGTERM, SIGINT y SIGHUP se reenvían a la orden, salvo Ctrl-C desde la terminal en primer plano, que ya llega a la orden directamente (no se duplica). Solo 143 y 137 (SIGTERM, SIGKILL) son clase `entorno`; 130 (SIGINT) y 129 (SIGHUP) quedan `desconocida`, como dice la spec.

Sin herramienta de notificación del sistema (`notify-send` u `osascript`), el aviso de respaldo queda anotado con `canal_so=no_disponible`, no se reintenta y el único canal es `pulse inbox`; `deliver` lo dice. `inbox` muestra el texto de las peticiones sin caracteres de control.

Cerrojos: `.lock` (escritor) solo dura lo que se tarda en leer y escribir; `deliver` notifica fuera de él y usa `.deliver.lock` para que dos pasadas no avisen dos veces. El fin de un trabajo y su petición van juntos: si `peticiones.json` es ilegible no se anota el fin, y un reintento regenera la petición que falte.

Lectura del registro de eventos: cada proceso lo comprueba entero con un predicado compilado desde el esquema (`schema.compile_schema`); lo que el predicado rechaza lo decide `validate`. Solo se omite lo ya validado por ese mismo proceso, mientras los bytes anteriores sigan idénticos. No hay marca en disco: sin revalidar no se podría saber si miente. Al añadir una palabra clave al validador, añádela también al compilador (`test_lectura.py` compara ambos).

## Pruebas

`python3 -I projects/pulse/tests/test_pulse.py` (también desde `tests/bats/se518-s1-pulse.bats`); `test_catalogo.py`, `test_status.py`, `test_nocturna.py` (S1n), `test_metricas.py` (S5) y `test_lectura.py` en la misma carpeta.
