---
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-11-28
author: Savia
phase: D
risk: L2
human_surface: false
extends: SE-466
related_specs: [SE-466, SE-518, SE-519, SE-542, SE-465]
origin: "Análisis de ExploitRadar del 2026-11-28 (propuestas P2 y P3). Decisiones de la operadora del 2026-11-28: «Priorizar con KEV y EPSS» y «Vigía diaria en Pulse». Extiende SE-466 (APPROVED el 2026-10-27). Verificado en main 16575017e. Solo spec."
timeline:
  - from: "2026-11-28"
    learned: "2026-11-28"
    value: "PROPOSED"
    source: "orquestadora; decisiones «Priorizar con KEV y EPSS» y «Vigía diaria en Pulse» de la operadora del 2026-11-28"
---
# SE-543 — Avisos de dependencias ordenados por explotación real, y una vigía diaria en Pulse

> **Qué es y qué no es.** Extiende SE-466. Ordena los avisos que ya da `scripts/osv-lockfile-audit.py` según dos datos públicos: si el fallo **se está explotando** (catálogo KEV de CISA) y **con qué probabilidad se explotará** (EPSS de FIRST). Además añade una pasada diaria que avisa en `pulse inbox` solo de lo nuevo que importa. Los dos catálogos se descargan **completos** y se cruzan en local. Nunca se pregunta por un CVE concreto y no sale nada del inventario. EPSS ordena y nunca rebaja una severidad. No crea autoridad nueva: el gate de SE-466 solo puede volverse más estricto, nunca más laxo. El temporizador lo instala la persona.

## Problema (verificado en main 16575017e, 2026-11-28)

- `osv-lockfile-audit.py` da hoy **255 avisos únicos** sobre 16 lockfiles y 1 880 paquetes: 9 críticos, 116 altos, 92 moderados, 20 bajos y 18 sin severidad. Medido en línea contra OSV el 2026-11-28, sobre el repo público. Están ordenados solo por severidad, así que nada distingue cuál atacar primero.
- Nada en Savia usa KEV ni EPSS. SE-519 lo deja fuera de alcance «sobre la misma base» (línea 84). El grep de `epss|KEV|known_exploited` en `scripts/` y `.claude/` no da nada útil, y lo he confirmado leyendo SE-466, SE-519 y el script.
- **El informe pierde lo que hace falta para cruzar.** `build_report` guarda los ids OSV del aviso (`ids`), pero no sus alias CVE (`aliases`) ni la versión corregida (`affected[].ranges[].events[].fixed`). Sin CVE no hay cruce con KEV ni con EPSS, y sin versión corregida el aviso no puede decir qué hacer.
- **Nadie mira cuando no hay commits.** Un aviso nuevo sobre una versión que no ha cambiado solo aparece en `dependency-audit.yml` (domingos, hoy sin poder fallar) o cuando alguien lanza el script a mano. Pulse ya tiene `pulse run` (inicio y fin con código) y `pulse inbox`, pero ningún trabajo de Pulse audita dependencias.

### Qué daría hoy el cruce (medido en local, 2026-11-28)

Cruce de los 255 avisos con los volcados del día, hecho en `/tmp` con los dos ficheros descargados y la salida grabada de OSV:

- 225 avisos tienen al menos un CVE entre sus alias. **30 no tienen ninguno** (RUSTSEC o GHSA sin CVE): esos no se pueden enriquecer.
- **Ninguno de los 225 está hoy en KEV.**
- El EPSS más alto es 0,026 (percentil 0,859): `vite 6.4.2`, GHSA-587h-7wmj-h5pm, alto. El crítico de pillow (GHSA-w889-685w-c8fh) tiene EPSS 0,013 (percentil 0,706).

Conclusión honesta: hoy el enriquecimiento **no cambia ningún veredicto del gate** de este repo. Solo ordena. Su valor está en lo que vigila: el día que un aviso fijado entre en KEV, o que una versión fijada reciba un aviso alto nuevo, alguien se entera sin esperar a un commit. Que un aviso moderado pueda estar en KEV no es teórico: GHSA-4r4m-qw57-chr8 (Vite, CVE-2025-31125) es **moderado** en OSV y CISA lo añadió a KEV el 2026-01-22. Con el umbral «alto» de SE-466, ese aviso pasaría el gate.

## Qué decide esta spec

### D1 — Soberanía: qué se descarga, de dónde y cada cuánto

| Volcado | URL | Forma | Tamaño medido | Frecuencia |
|---|---|---|---|---|
| KEV (CISA) | `https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json` | JSON: `title`, `catalogVersion` (`AAAA.MM.DD`), `dateReleased`, `count`, `vulnerabilities[]` con `cveID`, `dateAdded`, `dueDate`, `knownRansomwareCampaignUse` (`Known`/`Unknown`), `requiredAction`, `vendorProject`, `product`… | 1,9 MB, 1 808 entradas | CISA lo publica cuando añade entradas (varias veces por semana). Se descarga una vez al día |
| EPSS (FIRST) | `https://epss.empiricalsecurity.com/epss_scores-current.csv.gz` (redirige con 302 a `epss_scores-AAAA-MM-DD.csv.gz`) | CSV comprimido. Primera línea `#model_version:…,score_date:…`; después la cabecera `cve,epss,percentile` | 2,9 MB comprimido, 414 131 filas | Diario (el del 2026-11-28 tenía `last-modified` 13:30 UTC). Se descarga una vez al día |

Todo lo anterior está medido con `curl` el 2026-11-28. El dominio de EPSS ya no es `epss.cyentia.com`. Las URL viven en una constante del módulo, no en la configuración de la persona, para que un fichero de configuración no pueda redirigir la descarga.

Reglas:

1. **Nunca se consulta por CVE.** Ni a CISA, ni a FIRST, ni a ninguna API de EPSS por identificador. Solo hay dos peticiones GET por día, sin parámetros y siempre las mismas URL. El proveedor no puede saber qué CVE interesan.
2. **El cruce es local.** El inventario (paquete, versión, repositorio) no sale de la máquina en este paso. OSV es otra cosa: ver la regla 4.
3. **Copia en caché por instalación**, en `${XDG_CACHE_HOME:-~/.cache}/savia/vuln-feeds/`, con permisos 700. Contiene `kev.json`, `epss.csv.gz` y `meta.json`. En `meta.json` se guardan la fecha de descarga, la URL final, el tamaño, el sha256 calculado, el ETag, el `catalogVersion` y el `score_date`. Nada de esto va al repositorio.
4. **OSV sí recibe el inventario.** `/v1/querybatch` envía paquete y versión. Para el repo público no filtra nada nuevo, porque sus lockfiles ya son públicos. Para un repo privado sí filtraría. Por eso la vigía **solo audita en línea los repos que la persona marca como públicos** (D5). Un repo marcado privado sale como «no auditado: privado, sin volcado OSV local» y **no** como «sin avisos». El casado local con los volcados OSV por ecosistema queda fuera de alcance (ver abajo).
5. **Por la red de los trabajadores** (SE-542). Los dos hosts nuevos (`www.cisa.gov` y `epss.empiricalsecurity.com`) solo los usa la vigía, que corre en el temporizador de la persona y no en un trabajador `claude -p`. Si se usa en la CI, la lista de destinos de SE-542 tiene que incluirlos. Lo decide la PR de S3.

### D2 — Integridad de los volcados

Ninguna de las dos fuentes publica suma ni firma. Lo comprobé el 2026-11-28: `….json.sha256` en CISA da 404, y `….csv.gz.sha256` y `.md5` en EPSS dan 403. Ninguna página enlaza firmas. La comprobación es, por tanto, de **forma y coherencia**, no de autenticidad. Además se contrasta con lo único que existe:

| Comprobación | KEV | EPSS |
|---|---|---|
| Transporte | HTTPS con verificación de certificado (la que trae `urllib`). Sin `-k` ni contexto relajado | igual |
| Tamaño | entre 0,5 y 20 MB; se corta la lectura al pasar el máximo | comprimido entre 1 y 50 MB; descomprimido como máximo 200 MB (para que una bomba de compresión no pase) |
| Formato | JSON con las claves de cabecera. `count == len(vulnerabilities)`. Cada `cveID` casa con `^CVE-\d{4}-\d{4,}$`. Las fechas son ISO válidas | la primera línea casa con `#model_version:[^,]+,score_date:\d{4}-\d{2}-\d{2}T`. Cabecera exacta `cve,epss,percentile`. Cada fila: CVE válido y dos números en [0, 1] |
| Coherencia con la copia anterior | `catalogVersion` no retrocede. `count` no baja más de un 1 %: CISA casi nunca retira entradas, así que una caída mayor indica una copia truncada | `score_date` no retrocede. El número de filas no baja más de un 5 % |
| Suma publicada | no existe | El ETag que sirve el CDN coincide hoy con el MD5 del fichero (medido: `3345f120…`). Si el ETag es de 32 hex, se compara con el MD5 calculado y una discrepancia invalida la copia. Es una comprobación de integridad del transporte, no de autoría |
| Segunda fuente | `cisagov/kev-data` en GitHub (`raw.githubusercontent.com/cisagov/kev-data/main/known_exploited_vulnerabilities.json`) dio el 2026-11-28 el mismo sha256 que la URL de CISA. D7 decide si se contrasta | no hay espejo oficial |

Una copia que falla cualquiera de las comprobaciones **no sustituye** a la anterior: se descarta, se anota el motivo en `meta.json` (`ultimo_fallo`) y la pasada sigue con la copia vieja, como si no hubiera red. La escritura es atómica: fichero temporal en el mismo directorio y después `rename`.

### D3 — Sin red: la última copia y su antigüedad

- **Sin red, o con una descarga rechazada por D2**, se usa la última copia válida y **siempre se dice su antigüedad**: «KEV de hace 3 días», «EPSS del 25/11».
- **Una copia vieja no niega nada.** Si la copia de KEV tiene más de 48 h, un aviso que no aparece en ella no sale como «no explotado». Sale como «no consta en KEV (copia de hace N días)». Un `kev: true` sí vale aunque la copia sea vieja: las entradas casi nunca se retiran.
- **Sin ninguna copia** (primera pasada sin red), el informe dice «sin enriquecimiento: no tengo copia de KEV ni de EPSS» y ordena solo por severidad, como hoy. Nunca da «KEV: no» por defecto: eso sería fail-open.
- **EPSS con más de 7 días** deja de usarse para ordenar y se dice. Un EPSS viejo ordena peor que no ordenar.

### D4 — Qué cambia en el orden y qué no cambia nunca

Campos nuevos por aviso en el JSON: `cves`, `kev` (`true`, `false` o `null` si no se sabe), `kev_fecha_alta`, `kev_ransomware`, `epss`, `epss_percentil`, `enriquecido` (con la fecha de cada copia) y `version_corregida` por paquete.

Orden del informe:

1. primero los avisos en KEV;
2. después la severidad, de mayor a menor (sin severidad cuenta como alto, como ya hace SE-466);
3. dentro de cada severidad, el percentil EPSS de mayor a menor;
4. por último, el id.

Reglas inmutables:

- **EPSS nunca baja nada.** No cambia la etiqueta de severidad, no saca un aviso del gate y no justifica una entrada en la línea base. Un aviso alto con EPSS 0,001 sigue bloqueando. Usar EPSS para dejar pasar avisos sería bajar el umbral sin causa (feedback_root_cause_always, patrón 7).
- **KEV solo sube.** Ver D6.
- **Un aviso sin CVE** sale como «sin CVE, no enriquecible», con `kev: null`, y no cuenta como KEV negativo.

### D5 — Por instalación: cada operador tiene sus repos

La lista de repos a vigilar vive fuera del repositorio, en `~/.config/pulse/dependencias.json` (permisos 600), igual que `nocturna.env`:

```json
{"repos": [
  {"nombre": "savia", "ruta": "~/savia", "visibilidad": "publica"},
  {"nombre": "mi-app", "ruta": "~/trabajo/mi-app", "visibilidad": "privada"}
]}
```

- En el repositorio solo hay un `dependencias.example.json` con rutas ficticias. Ninguna ruta, nombre de repo ni dueño de esta máquina entra en el código, los tests o la documentación.
- `nombre` es una etiqueta para el aviso (`^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$`, sin punto: tiene que caber en el patrón de `id` de `peticiones.schema.json`, `^[A-Za-z0-9_-]{1,100}$`). `ruta` se resuelve con `expanduser` y tiene que ser un checkout git propio de la persona. `visibilidad` solo admite `publica` o `privada`. Si falta, se trata como `privada` (fail-closed: no se envía nada a OSV).
- **Sin fichero de configuración**, `pulse dependencias` sale con 1, no descarga ni consulta nada, y `pulse status` dice «vigía de dependencias sin configurar». Es el patrón de `pulse nocturna`.
- El estado de la pasada anterior se guarda en el directorio de datos de Pulse (`store.data_dir()`), en `dependencias-anterior.json`. Solo contiene, por repo, el conjunto de claves `(aviso, paquete, versión)` con su `kev` y su severidad. Nunca va al repositorio.

### D6 — Integración con el gate de SE-466

El gate de SE-466 S3/S4 se está conectando en `agent/feat-20261128-se466-gate-conectado`. Su encargo fija el contrato: `--fail-on high`, línea base versionada con id del aviso, motivo y caducidad, una excepción caducada vuelve a bloquear y fallo cerrado si falla la red o la herramienta. Cuando se escribió esta spec, esa rama no tenía commits; después recibió d114f6c (S4), cuyo contrato (`id` o alias, `motivo` con prefijo, `caduca`) es compatible con lo de abajo. **S3 no arranca hasta que esa PR esté fusionada**, y se ajusta a lo que se fusione, no a este resumen. El gate **no** depende de KEV ni de EPSS para funcionar: si el enriquecimiento falla, el gate se comporta exactamente como SE-466.

Lo que añade esta spec, solo en el sentido de endurecer:

1. **Un aviso en KEV bloquea sea cual sea su severidad**, también si es moderado o bajo. Ejemplo: el caso de Vite de arriba.
2. **Un aviso en KEV no entra en la línea base sin revisión humana de alcanzabilidad.** La entrada necesita `motivo` del tipo «no alcanzable: …» y `revisado_kev` con la fecha. El ratchet rechaza una entrada KEV que no los tenga, con test.
3. **Un aviso que ya estaba en la línea base y entra después en KEV vuelve a bloquear** hasta que alguien añade `revisado_kev`. Su excepción se escribió sin saber que se estaba explotando.
4. **En CI, sin copia de KEV** (fallo de descarga), el gate no falla por eso: aplica SE-466 tal cual y escribe en el resumen del job «sin enriquecimiento KEV». Así la caída de CISA no puede tumbar todas las PR, y tampoco abre nada que SE-466 cerrara. D8 recoge la alternativa.

### D7 — El aviso que verá la persona

La vigía deja una petición en `pulse inbox` por cada aviso **nuevo** respecto a la pasada anterior, solo si se cumple una de estas condiciones:

- **(a)** el aviso está en KEV;
- **(b)** su severidad es crítica, alta o sin severidad;
- **(c)** un aviso que ya estaba entra hoy en KEV.

«Nuevo» significa que la clave `(repo, aviso, paquete, versión)` no estaba en `dependencias-anterior.json`. Los moderados y bajos que no están en KEV no avisan. Tampoco se repite lo ya avisado. La primera pasada **no** inunda la bandeja: guarda la foto inicial y deja una sola petición con el recuento («he empezado a vigilar: 143 avisos altos o críticos ya conocidos, ninguno en KEV»).

Forma: la de las peticiones de Pulse (`peticiones.schema.json`). Cada campo tiene como máximo 300 caracteres, `fuente: AVISO_RUN` e id `dependencias-<repo>-<huella>`, donde `<huella>` son los 12 primeros hexadecimales del sha256 de `aviso\0paquete\0versión`: el id distingue la misma clave que la novedad, así que dos versiones afectadas por el mismo aviso no chocan, y mide como mucho 13 + 40 + 1 + 12 = 66 caracteres. `critica` es `true` solo si está en KEV. Caduca en 7 días. Si sigue sin resolverse, la pasada no lo repite, porque ya no es nuevo. **Las peticiones vigentes de `dependencias-` se conservan hasta su `caduca`**: cada pasada lee las vigentes, deja las suyas que no han caducado y solo añade las nuevas. No se copia la reescritura de `nocturna.py`, que sustituye en cada pasada todas las peticiones de su prefijo, porque así un aviso KEV sin resolver desaparecería de la bandeja al día siguiente. Lo que sigue vivo lo cuenta `pulse status` en una línea («vigía de dependencias: 2 avisos en KEV sin resolver»). Por cada aviso, el texto dice cinco cosas:

1. qué paquete y versión en qué repo;
2. qué pasa, en una frase sin siglas: «se está explotando ahora» en lugar de «KEV»; «probabilidad de explotación en 30 días» en lugar de «EPSS»;
3. desde cuándo se sabe;
4. qué hacer: la versión corregida, o «no hay versión corregida»;
5. la antigüedad de los datos.

Los ids GHSA o CVE van al final, para quien quiera buscarlos. Lo que viene del exterior (nombres de paquete, ids) pasa por la misma limpieza de caracteres de control que ya aplica `_mostrable` en Pulse.

**Ejemplo 1 — aviso en KEV.** Es el aviso real de Vite (GHSA-4r4m-qw57-chr8, CVE-2025-31125, moderado en OSV, en KEV desde el 2026-01-22, EPSS 0,148, percentil 0,973). El repo y la versión `6.2.3` son hipotéticos, porque hoy ningún aviso del repo está en KEV:

```
Pendiente de ti (1):
- mi-app usa vite 6.2.3 y esa versión tiene un fallo que se está explotando ahora (lo dice CISA desde el 22/01). Deja leer ficheros del equipo que sirve la web de desarrollo. Arreglo: subir a 6.2.4 o posterior. Aviso GHSA-4r4m-qw57-chr8 (CVE-2025-31125).
    Por qué ahora: Ha aparecido en la vigía de hoy. Aunque su gravedad es media, que se esté explotando lo pone primero; probabilidad de explotación en 30 días: 15 %, más que el 97 % de los fallos conocidos.
    Si no contestas: Sigue fijada esa versión y el gate de dependencias bloqueará la próxima PR de mi-app.
    Si aplazas: No te lo repito mañana; «pulse status» lo seguirá contando hasta que se resuelva. Datos de KEV y EPSS de hoy.
    Vale hasta: 05/12 08:40
```

**Ejemplo 2 — aviso alto nuevo, fuera de KEV.** Es real del repo público a 2026-11-28: GHSA-w889-685w-c8fh, crítico, pillow 12.2.0 en Sonora y 12.3.0 en los workers de Vaults, EPSS 0,013, percentil 0,706, corregido en 13.0.0 según OSV. La copia de KEV es de hace 3 días, para enseñar el modo sin red:

```
Pendiente de ti (1):
- savia usa pillow 12.2.0 (Sonora) y 12.3.0 (workers de Vaults), con un fallo nuevo de gravedad crítica. No consta que se esté explotando. Arreglo: subir a 13.0.0 o posterior. Aviso GHSA-w889-685w-c8fh (CVE-2026-112900).
    Por qué ahora: Ha aparecido en la vigía de hoy. Probabilidad de explotación en 30 días: 1,3 %, más que el 71 % de los fallos conocidos. Ojo: la lista de fallos explotados es de hace 3 días (hoy no he podido descargarla).
    Si no contestas: El gate de dependencias bloqueará la próxima PR que toque Sonora o los workers de Vaults, salvo que se suba de versión o se aparte con motivo.
    Si aplazas: No te lo repito mañana; «pulse status» lo seguirá contando hasta que se resuelva.
    Vale hasta: 05/12 08:40
```

La versión corregida sale de OSV (`affected[].ranges[].events[].fixed`, S1). Si OSV no da ninguna, el texto dice «no hay versión corregida todavía» en lugar de inventarla.

### D8 — Decisiones pendientes de la operadora

- **D8.1** ¿Contrastar KEV con el espejo de GitHub (D2)? Propuesta: sí, como aviso y no como bloqueo. Si difieren, se usa la copia de CISA y se anota la discrepancia. Coste: una descarga más al día, a GitHub, que ya está en la lista de SE-542.
- **D8.2** ¿Bloquear en CI cuando no hay copia de KEV (D6.4)? Propuesta: no bloquear. KEV endurece, y su ausencia deja el gate exactamente como en SE-466. La alternativa (bloquear) haría que una caída de CISA tumbara todas las PR.
- **D8.3** ¿Hora del temporizador? Propuesta: 08:40, después de `pulse-nocturna` (08:20). El EPSS de ese día se publica hacia las 13:30 UTC, así que se usa el del día anterior. Es aceptable porque la regla de D3 deja un margen de 7 días.

## Temporizador de ejemplo (lo instala la persona)

Nada en esta spec instala ni activa el temporizador. S2 entrega los ficheros de ejemplo en `projects/pulse/systemd/` y un apartado en su `README.md`, como `pulse-nocturna`:

```ini
# pulse-dependencias.service.example — EJEMPLO, no instalado.
# Copiar a ~/.config/systemd/user/pulse-dependencias.service y ajustar la ruta del checkout.
[Unit]
Description=Pulse: vigía diaria de dependencias (KEV y EPSS en local)

[Service]
Type=oneshot
# Sin ~/.config/pulse/dependencias.json, la pasada sale con 1 y no consulta nada.
# El id lleva fecha y hora: una segunda pasada el mismo día no choca con la primera.
ExecStart=/bin/sh -c 'exec "$HOME/savia/projects/pulse/bin/pulse" run --job-id "vigia-dependencias-$(date -u +%%Y%%m%%dT%%H%%M)" --nivel N4 -- "$HOME/savia/projects/pulse/bin/pulse" dependencias'
ExecStartPost=%h/savia/projects/pulse/bin/pulse deliver
TimeoutStartSec=600
```

```ini
# pulse-dependencias.timer.example — EJEMPLO, no instalado.
[Unit]
Description=Pulse: vigía diaria de dependencias

[Timer]
OnCalendar=*-*-* 08:40:00
Persistent=true
RandomizedDelaySec=300
Unit=pulse-dependencias.service

[Install]
WantedBy=timers.target
```

Lo que hace la persona:

```
cp projects/pulse/systemd/dependencias.example.json ~/.config/pulse/dependencias.json   # y editar sus repos
chmod 600 ~/.config/pulse/dependencias.json
cp projects/pulse/systemd/pulse-dependencias.service.example ~/.config/systemd/user/pulse-dependencias.service
cp projects/pulse/systemd/pulse-dependencias.timer.example ~/.config/systemd/user/pulse-dependencias.timer
systemctl --user daemon-reload
systemctl --user start pulse-dependencias.service && projects/pulse/bin/pulse inbox
systemctl --user enable --now pulse-dependencias.timer
```

`pulse run` registra el inicio y el fin con su código. Si termina bien, su aviso «terminó bien» se agrupa en «Avisos, no piden nada», como cualquier trabajo. Lo que pide atención son las peticiones de D7, que deja `pulse dependencias`. Así la bandeja no recibe un pendiente diario cuando no hay nada nuevo.

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Medida, sin código de producto. (1) Con las URL de D1, repetir la descarga tres días seguidos y anotar tamaño, `catalogVersion`/`score_date`, ETag y si el ETag sigue coincidiendo con el MD5. (2) Comprobar el consumo de memoria de leer el EPSS completo en un dict (414 131 filas) y fijar el límite de D2. (3) Grabar los fixtures recortados (KEV de 20 entradas, EPSS de 50 filas, más los casos corruptos de D2) que usarán los tests offline. Sale una tabla en la PR | 1 |
| S1 | `scripts/lib/vuln_feeds.py` (solo stdlib): descarga, verificación de D2, caché de D1.3, modo sin red de D3 y `--feeds-offline <dir>` para tests. `osv-lockfile-audit.py` conserva `cves` y `version_corregida` y gana `--enrich` (lee la caché y no descarga) con los campos y el orden de D4. Tests offline sobre los fixtures de S0 | 2 |
| S2 | `pulse dependencias` en `projects/pulse/pulse/dependencias.py`, con el patrón de `nocturna.py` salvo en las peticiones, que conserva las vigentes de `dependencias-` hasta su `caduca` (D7): configuración de D5, comparación con la pasada anterior, peticiones de D7 y línea en `pulse status`. Ficheros de ejemplo de systemd y `dependencias.example.json`. Tests multioperador: dos configuraciones de prueba con repos distintos, sin rutas reales | 2 |
| S3 | Gate (D6): KEV bloquea sea cual sea la severidad, el ratchet exige `revisado_kev` y una entrada antigua de la línea base que entra en KEV vuelve a bloquear. Arranca tras fusionarse la PR de `agent/feat-20261128-se466-gate-conectado`. Si toca `.github/workflows/`, sale tier 4 y lo revisa la operadora | 3–4 |

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | S0 entrega la tabla de tres días con tamaño, versión, ETag frente a MD5 y el pico de memoria de cargar EPSS | S0 |
| AC-2 | **Soberanía:** con un servidor HTTP falso en `localhost` que registra cada petición, una pasada completa de `vuln_feeds` hace exactamente 2 GET sin query string ni cuerpo, y ninguno contiene un CVE, un nombre de paquete o una ruta. Test automático | S1 |
| AC-3 | **Negativo (integridad):** cada fixture corrupto se rechaza y deja intacta la copia anterior (sha256 igual antes y después): JSON truncado, `count` distinto del número de entradas, `catalogVersion` que retrocede, caída de entradas mayor del 1 %, EPSS sin la línea `#model_version`, una fila con `epss` 1,5, ETag de 32 hex que no casa con el MD5, y un gzip que descomprime por encima del límite | S1 |
| AC-4 | **Sin red:** con la descarga fallida y una copia de hace 3 días, el informe marca `enriquecido` con esa fecha. Un aviso ausente de la copia sale `kev: null` con el texto «no consta (copia de hace 3 días)», nunca `false`. Sin ninguna copia, todos los avisos salen `kev: null` y el informe dice «sin enriquecimiento» | S1 |
| AC-5 | **Negativo (EPSS no baja):** un fixture con un aviso alto y EPSS 0,0001 conserva `severity: high` y sigue en `high_or_above`. El mismo informe con y sin `--enrich` da el mismo `summary.high_or_above` | S1 |
| AC-6 | Orden de D4 sobre un fixture con cinco avisos (KEV moderado, crítico, alto con EPSS 0,9, alto con EPSS 0,1 y sin CVE): sale en ese orden exacto | S1 |
| AC-7 | El GHSA de Vite del ejemplo 1, grabado como fixture OSV, sale con `cves: ["CVE-2025-31125"]` y `version_corregida` 6.2.4 para la rama 6.2 | S1 |
| AC-8 | **Novedad:** dos pasadas seguidas con los mismos datos dejan peticiones solo en la primera. Un aviso alto nuevo en la segunda deja exactamente una. Un aviso moderado nuevo fuera de KEV no deja ninguna. Un aviso que ya estaba y entra en KEV deja una con `critica: true` | S2 |
| AC-9 | Primera pasada sin `dependencias-anterior.json` con 143 avisos altos: deja **una** petición de recuento, no 143 | S2 |
| AC-10 | **Por instalación:** con dos configuraciones de prueba, cada pasada solo lee sus propios repos. `grep` del diff de S2 no encuentra ninguna ruta de `/home/`, ningún nombre de repo privado ni dueño real (lo comprueba `confidentiality-scan.sh`). Sin fichero de configuración, la orden sale 1 y el servidor falso de AC-2 no recibe ninguna petición | S2 |
| AC-11 | **Negativo (privado):** un repo con `visibilidad: privada`, o sin ese campo, no genera ninguna petición a OSV (servidor falso) y sale como «no auditado: privado» | S2 |
| AC-12 | Las peticiones validan contra `peticiones.schema.json` (300 caracteres por campo). Un nombre de paquete con caracteres de control llega limpio a `pulse inbox`. Los dos ejemplos de D7 se reproducen como test dorado | S2 |
| AC-13 | Ningún fichero de S2 instala ni activa unidades: `grep` de `systemctl.*enable` fuera del README de ejemplo da 0 | S2 |
| AC-14 | **Negativo (gate):** un aviso moderado en KEV fuera de la línea base hace salir el gate con código ≠ 0. Sin `--enrich`, el mismo fixture sale con el veredicto de SE-466. Una entrada de línea base KEV sin `revisado_kev` la rechaza el ratchet. Una entrada antigua cuyo aviso entra en KEV vuelve a bloquear | S3 |
| AC-15 | Con la descarga de KEV fallida en CI, el gate da el mismo veredicto que SE-466 sin enriquecimiento, y el resumen del job dice «sin enriquecimiento KEV» | S3 |
| AC-16 | **No perder lo vigente:** día 1 deja una petición KEV; en la tercera pasada sin cambios, con la petición del día 1 aún vigente (antes de su `caduca`), `pulse inbox` la sigue mostrando, no se ha añadido otra igual y `pulse status` la cuenta. Pasada su `caduca`, desaparece y no se repite. Dos versiones afectadas por el mismo aviso dejan dos peticiones con ids distintos | S2 |

## Fuera de alcance

- **Casar OSV en local con sus volcados por ecosistema** (`all.zip`), para auditar repos privados sin enviar el inventario. Es la opción (b) del análisis. Necesita su propia medida de tamaño y su propia spec. Hasta entonces, los privados no se auditan en línea (D1.4).
- **SSVC** y cualquier otra puntuación de decisión: SE-519 sigue siendo su sitio.
- **Usar EPSS para rebajar, apartar o caducar avisos.** Queda prohibido, no aplazado (D4).
- **Análisis de alcanzabilidad automático**: sigue siendo a mano, como en SE-466.
- **macOS (launchd)**: igual que `pulse-nocturna`, queda para la slice de Pulse que lo cubra (SE-518 S7).

## Riesgos

- **Sin firma, una copia alterada en origen pasaría D2.** Mitigación: D2 detecta truncados y retrocesos. D8.1 añade una segunda fuente para KEV. Y como KEV y EPSS solo endurecen u ordenan, una copia falsa puede como mucho meter ruido o bloquear de más. Nunca puede abrir el gate.
- **Ruido en la bandeja.** Mitigación: solo lo nuevo, solo KEV, alto o crítico, y la primera pasada resumida (AC-8 y AC-9).
- **El dominio de EPSS ya cambió una vez.** Si vuelve a cambiar, la descarga falla, se aplica D3 y a los 7 días se avisa de que el EPSS no se renueva. No se sigue ninguna redirección a otro dominio que no esté en la constante. Solo se acepta el 302 dentro del mismo host.
- **Memoria:** 414 131 filas en un dict ocupan decenas de MB. Si S0 mide demasiado, se filtra al leer y solo se guardan los CVE del inventario. El filtrado es local, así que no cambia la soberanía.

## Esfuerzo

S0 S, S1 S, S2 S, S3 S. Total M.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| `scripts/lib/vuln_feeds.py`, `osv-lockfile-audit.py` y sus tests | independientes del frontend | los mismos |
| `pulse dependencias` y las unidades de ejemplo | independientes del frontend | los mismos |
| Gate en CI (S3) | independiente del frontend | el mismo |

### Verification protocol

- [ ] Los scripts y sus tests corren sin frontend y sin red (fixtures y servidor falso en `localhost`).
- [ ] No hay hooks, comandos ni agentes nuevos.

### Portability classification

- [x] **PURE_BASH**: Python stdlib y systemd de usuario, sin binding de frontend.

## Aprobación

PROPOSED. La aprueba la operadora en la PR de esta spec. D8.1, D8.2 y D8.3 se deciden en esa revisión.

