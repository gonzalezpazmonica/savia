---
version_bump: patch
section: Fixed
---

### Fixed

- Gate de envío SE-255 (auditoría externa, revisión r1): `pre-receive` rechaza borrados y actualizaciones no fast-forward; `post-receive` ya no reenvía con `--force`, corta el reenvío si falla el fetch o el rebase, y su script sale distinto de 0 si el gate bloquea. Límite real: git ignora el código de salida de `post-receive`, así que el cliente de `git push` sigue viendo éxito y la ref bloqueada queda en el gate sin llegar al upstream; rechazar el envío exigiría mover pr-plan a `pre-receive` (decisión de diseño, ver RN-04b en la propuesta SE-255).
- `gate-init.sh` inutiliza el `pushurl` de `origin-upstream` para que `git push origin-upstream` no se salte el gate; `gate-teardown.sh` lo retira y verifica que `savia.gate.*` desaparece aunque tenga valores duplicados.
- `gate-pre-receive.sh` se versiona ejecutable (100755), como sus hermanos.
