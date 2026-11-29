---
version_bump: patch
section: Fixed
---

### Fixed

- Los hooks ya no ejecutan el `.venv/bin/activate` del workspace: un `exit 0` escrito ahí por un agente apagaba prompt-injection-guard, validate-bash-global y el resto de guards que cargan `scripts/savia-env.sh` (P0-1)
- El `.env` del workspace solo puede fijar una lista cerrada de claves de configuración; ya no puede bajar el perfil de hooks a `minimal`, desactivar guards ni tocar `PATH`, `BASH_ENV`, `LD_PRELOAD` o `PYTHONPATH`
- validate-bash-global pasa al tier de seguridad: los bloqueos de fusión, `sudo` y borrado de la raíz siguen activos también con el perfil `minimal`, que se conserva para los gates de calidad
