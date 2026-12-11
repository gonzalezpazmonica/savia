---
version_bump: patch
section: Fixed
---

### Fixed

- browser-daemon (auditoría externa bc04e00, P2): `check-daemon-auth.sh` leía `last_check` pero el daemon escribe `ts`, así que un estado `running` sin timestamp válido se daba por ok. Ahora lee `ts` (y `last_check` por compatibilidad) y trata ausente o inválido como stale (exit 3). El daemon valida `mail_url`, `calendar_url` y `teams_url` antes de navegar (`scripts/nav_url_guard.py`): solo https, sin credenciales embebidas, sin localhost, loopback, link-local ni rangos privados, ni nombres que resuelvan a ellos.
