# RAG autónomo del servicio (SE-480)

El servidor de cúpulas mantiene su RAG sin intervención: relee el registro cuando cambia y el servicio sincroniza el índice por sí mismo. El cron de 6 h y el checkpoint semanal siguen siendo el respaldo y no cambian; cron y servicio no se pisan porque comparten el lock del indexador.

## Recarga del registro

`DomeRegistry.reloadIfChanged()` compara `mtimeMs`, `size` e `ino` del fichero de cúpulas y de su fichero `.local`. La llaman cada herramienta del MCP y cada petición de A2A, como mucho una vez por segundo (`SAVIA_VAULTS_RELOAD_MS` cambia el intervalo; `0` quita el límite y comprueba el fichero en cada llamada, no desactiva la recarga). En A2A la recarga va después del limitador de peticiones. Una petición que comprueba dentro del intervalo no relee: el cambio se recoge en la siguiente petición o ciclo.

- Cúpula eliminada: deja de servirse en la llamada siguiente. Cúpula nueva o con `rag.enabled` cambiado: aparece o cambia de estado.
- Fichero que no parsea o no valida: se conserva el último registro válido, se escribe el error en stderr y `vault_rag_status` lo devuelve en `registry.error` (también lo añade `vault_health`).
- `vault_rag_status` incluye en cada cúpula `registry: { loadedAt, mtime, error? }` (sin la ruta del registro). El texto de `error` solo lo ve quien puede leer todas las cúpulas activas; el resto recibe un aviso genérico (el texto puede nombrar cúpulas de nivel alto).

## Sincronización autónoma

```
savia-vaults serve --transport a2a --rag-autosync <minutos>
```

Desactivado por defecto: sin la opción no arranca ningún temporizador. Con ella, el servicio hace el sync incremental de las cúpulas con `rag.enabled:true` a los 30 s de arrancar, cada N minutos y cuando una recarga del registro habilita una cúpula.

- Si otro proceso tiene el lock (por ejemplo el cron), la cúpula se salta como `skipped:LOCKED`. Nunca hay dos ciclos solapados en el proceso.
- Solo hace el incremental de la generación activa, igual que `rag sync` sin `--rebuild`. La reconstrucción semanal sigue en el cron.
- Un ciclo fallido (Ollama caído, error de E/S) se registra y no tumba el servicio; la búsqueda sigue degradando a BM25.
- Estado del último ciclo (`lastRunAt`, `lastOk`, `lastError`, `consecutiveFailures`, `lastResults`): campo `autosync` de `status` en el proceso del servicio y resumen (sin textos de error) en `GET /health`. Con 3 fallos seguidos, `slo.ok:false` con la alerta `autosync-failing`.

El servicio persiste el estado de cada ciclo en `<rag-home>/autosync-state.json` (0600) y `status` de cualquier proceso (MCP, `rag status`) lo lee. Caduca: si `lastRunAt` es más viejo que 3 × el intervalo (servicio parado o desinstalado) se ignora, sin alerta ni `autosync`. El contador de fallos es global del servicio, no por cúpula: con una cúpula rota, todas las habilitadas muestran `autosync-failing`. Cada informe de cúpula solo lleva sus propios resultados y errores. Un lock huérfano (`skipped:LOCKED` en todos los ciclos) no cuenta como fallo; lo detecta el SLO de lag. `--rag-autosync` admite hasta 35791 minutos. Para vigilar el sincronizador desde fuera, `/health` del servicio.

## Servicio siempre en pie

La plantilla `deploy/savia-vaults.service` usa `Restart=always`, `RestartSec=5`, `--rag-autosync 15` y el hardening de siempre (`NoNewPrivileges`, `MemoryMax`, solo loopback). Instalación como unidad de usuario:

```
mkdir -p ~/.config/systemd/user ~/.savia/vaults
cp projects/savia-vaults/deploy/savia-vaults.service ~/.config/systemd/user/savia-vaults.service
# edita WorkingDirectory y PATH (nvm) si tu instalación no es la de la plantilla
npm --prefix projects/savia-vaults run build
systemctl --user daemon-reload
systemctl --user enable savia-vaults.service
systemctl --user restart savia-vaults.service
curl -s http://127.0.0.1:8923/health
```

Rollback: volver a la unidad anterior, reiniciar y borrar `<rag-home>/autosync-state.json` (caduca solo, pero así no queda rastro); el sync usa el almacén existente.

## Cúpula savia-docs al día con docs/

El autosync mantiene el índice al día respecto a la cúpula, pero no la cúpula respecto a su fuente. `savia-docs` es una copia de los ficheros versionados de `docs/` y de la raíz del repo, y solo se pone al día con `projects/savia-vaults/scripts/index-docs.sh`. Si nadie lo lanza, la cúpula se queda atrás aunque `vault_rag_status` esté en verde. `scripts/vaults-freshness.sh` mide ese atraso, y el arranque de Savia (session-init) y `validate-ci-local.sh --quick` avisan con una línea cuando pasa de 168 h.

La plantilla `deploy/savia-docs-sync.timer` lanza el sync una vez al día (con `Persistent=true`, si la máquina estaba apagada, al encenderla). Lee de la rama principal (`--ref main`), no del HEAD de tu copia de trabajo. `vaults-freshness.sh` mide el atraso contra esa misma rama (`--ref`, por defecto `main`) y su aviso recomienda la misma orden, así que seguir el aviso desde una rama de trabajo no lleva tu borrador a la cúpula. Si tu rama principal no se llama `main`, cambia `--ref` en la plantilla y pasa `--ref` a `vaults-freshness.sh`.

Commitea en el árbol vivo de la cúpula. **Esto está pendiente de una decisión**: el análisis de origen pedía `--branch sync/docs-<sha>` y una PR que fusiona la operadora, pero `savia-docs` no tiene remoto. Una rama de sync sin PR posible no la fusiona nadie, y así se quedó atrasada desde el 2026-11-14. Las dos salidas son dar un remoto a la cúpula (y entonces la plantilla pasa a `--branch`) o aceptar commits directos en su rama principal, que es lo que hace la plantilla mientras tanto (contenido N1 de un repo público). La instala cada persona en su máquina; el repo no activa nada:

```
mkdir -p ~/.config/systemd/user
cp projects/savia-vaults/deploy/savia-docs-sync.service projects/savia-vaults/deploy/savia-docs-sync.timer ~/.config/systemd/user/
# edita WorkingDirectory (tu copia del repo) y, si tus cúpulas no están en ~/savia/vaults, SAVIA_VAULTS_DIR
systemctl --user daemon-reload
systemctl --user start savia-docs-sync.service      # primera sincronización, ahora
systemctl --user enable --now savia-docs-sync.timer
bash scripts/vaults-freshness.sh                    # debe dar FRESH
```

`vault_search` ve el cambio al momento porque lee del disco. `vault_rag` lo ve en el siguiente ciclo del autosync, o antes con `savia-vaults rag sync --dome savia-docs`. Rollback: `systemctl --user disable --now savia-docs-sync.timer`. Los snapshots son commits normales de la cúpula y se revierten con git.
