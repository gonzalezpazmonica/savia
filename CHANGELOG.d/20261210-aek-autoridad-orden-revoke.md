---
version_bump: patch
section: Fixed
---

### Fixed

- SE-498: `savia-control.py revoke` ya no sale con código 0 si algún ejecutor no acusa recibo: informa «revocación registrada, sin acuse» (`REVOKE_SIN_ACUSE`) y sale con 3. La revocación y su revisión monótona se conservan.
- SE-496: `recheck` comprueba la revocación, consume el uso y escribe el audit bajo un cerrojo de ordenación (`~/.savia/authority/order.lock`), con el instante de la decisión tomado dentro del cerrojo, plazo de 30 s (si se agota, sale con 2 sin decidir) y sin conceder si el sistema no tiene `fcntl`. Hoy ningún escritor de `REVOKED` toma ese cerrojo: la ordenación frente a una revocación es nula hasta que lo haga, y el cerrojo solo serializa `recheck` contra `recheck`. Además ordena la decisión, no el efecto en otro proceso. F2 no se activa.
- SE-498: `revoke` también sale con 3 (`REMOTE_UNACKED` + `REVOKE_SIN_ACUSE`) si el registro contiene un ejecutor remoto (origin/main): no recibe la orden desde aquí y no puede acusarla.
- SE-498: el código de salida 3 de `revoke` (`REVOKE_SIN_ACUSE`) consta ya en el docstring y en la tabla de la spec. `pause` y `quarantine` con ejecutores sin acuse siguen saliendo 0 (pendiente, fuera de este cambio).
