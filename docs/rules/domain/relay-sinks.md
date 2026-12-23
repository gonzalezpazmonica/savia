# Salidas de menor nivel (SE-462 S2)

> **Hoy esta regla solo actúa en OpenCode.** En Claude Code `dome-guard.sh` todavía no la trae (parche
> `se462-observar.patch` sin aplicar): con `SAVIA_DOME_RELAY=bloquear` no pregunta ni deniega, y no anota nada.
> Lo que sigue describe el comportamiento con el parche aplicado.

Leer una cúpula N2 o superior no autoriza a retransmitir lo leído. El guard de cúpulas (`dome-guard.sh` y su gemelo
en savia-gates) vigila cuándo una sesión con una lectura de nivel mayor que el que admite el destino intenta sacar
algo por él. Sin lectura previa no pasa nada.

## Dos modos

Variable `SAVIA_DOME_RELAY`, en el entorno del proceso que ejecuta el guard.

| Valor | Qué hace |
|---|---|
| `observar` (por defecto, y cualquier valor que no sea `bloquear`) | No bloquea ni pregunta nada. Anota en local cuándo `bloquear` habría endurecido la decisión |
| `bloquear` | Pregunta; en ejecución autónoma (`SAVIA_AUTONOMOUS_RUN=1` o rama `agent/*`) deniega. Además protege las marcas |

Las prohibiciones del guard que no son de esta regla (N3 en nube, escritura en cúpulas, registro, concesiones) son
iguales en los dos modos. Decisión de la operadora del 2026-12-23: empieza en `observar` durante una semana.

## El registro de observación

`~/.savia/dome-relay-observado.jsonl`, permisos 600, fuera del repositorio. Una línea por caso: `fecha`, `destino`
(`subida`, `PR`, `web`, `correo` o `cupula`), `nivel` leído, `autonoma` y `sesion` (huella de 12 caracteres del
identificador, solo para contar sesiones). Nunca la orden, rutas, nombres de cúpula ni contenido. Una llamada con
varios destinos deja una sola línea. No se anota lo que el guard ya pregunta hoy, salvo en autónomo, donde
`bloquear` lo denegaría. Resumen: `python3 scripts/dome-relay-summary.py`.

Sin identificador de sesión válido no se sabe qué se leyó: se anota como `N2` porque `bloquear` preguntaría. Esos
casos `sin-id` no prueban que la sesión leyera nada.

## Salidas

| Clave | Salida | Qué cuenta | Admite hasta |
|---|---|---|---|
| `repo` | Repositorio público | `git push`, `git send-email`, `gh` salvo lecturas (`view`, `list`, `status`, `diff`, `checks`), `push-pr.sh`, `pr-plan.sh`, conectores GitHub y GitLab | N1 |
| `red` | Red general | `curl`, `wget`, `ssh`, `scp`, `rsync` remoto, `nc`, `socat`, DNS, clientes de nube, publicar paquetes e imágenes, `/dev/tcp`, `WebFetch`, `WebSearch`, programa no literal, orden que no se puede analizar | N1 |
| `mensajeria` | Mensaje o documento saliente | `mail` y similares; herramientas de correo, chat, calendario y documentos que no sean de lectura | N1 |
| `cupula` | Cúpula de nivel inferior | `Edit`, `Write`, `vault_write` o una orden de shell que escriba en ella | el de la cúpula |

## Qué pregunta en modo `bloquear`

El motivo nombra la cúpula leída, el destino y que no es reversible. Se marca la sesión entera, no el fragmento.

## Las marcas

`~/.savia/dome-read/<session_id>`. En `bloquear` el guard no deja que el motor las borre, mueva ni escriba; en
`observar` no las protege, así que borrarlas también borra lo que se observaría. Si el directorio existe y no se
puede leer, o el fichero está vacío, enlazado o corrupto, la sesión cuenta como N2. Las marcas no caducan antes que
la sesión.

## Límites

- Léxico: un programa que envía desde dentro de un guion (`python3 enviar.py`, `bash desplegar.sh`) no se ve. La
  frontera fuerte es el sandbox del modo mediado (SE-434).
- En Claude Code, `WebFetch`, `WebSearch` y las herramientas MCP llegan por un segundo registro
  (`dome-guard.sh --solo-retransmision`) que solo aplica esta regla; en OpenCode pasan todas. Un conector cuyo nombre
  no esté entre los reconocidos (correo, chat, calendario, documentos, repositorio alojado) no cuenta como salida.
- El registro de observación no está protegido frente al motor.
- No se sanea ni se redacta.
