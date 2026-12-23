---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/notify.sh`: pedir un aviso por Slack, Nextcloud Talk, WhatsApp o correo ahora da error (no está implementado en este guion y no se envía nada), en vez de mostrar un aviso de escritorio y terminar como si hubiera ido bien. Si el aviso de escritorio falla, lo muestra en la terminal y termina con error. En macOS, el título y el mensaje ya no forman parte del programa que ejecuta `osascript`. En Linux, un título o mensaje que empieza por guion llega como texto en vez de hacer fallar el aviso.
- `scripts/savia-hub-sync.sh pull`: si tras un conflicto no se puede abortar el rebase, el mensaje dice que puede seguir a medias y dónde mirar, en vez de afirmar que se abortó. Si el rebase falla sin llegar a empezar, muestra el error de git y sale con 1, sin llamarlo conflicto.
