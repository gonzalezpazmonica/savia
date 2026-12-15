---
version_bump: patch
section: Fixed
---

### Fixed

- browser-daemon (auditoría externa bc04e00, P2): `check-daemon-auth.sh` leía `last_check` pero el daemon escribe `ts`, así que un estado `running` sin timestamp válido se daba por ok. Ahora lee `ts` (y `last_check` por compatibilidad) y trata ausente o inválido como stale (exit 3). El daemon valida `mail_url`, `calendar_url` y `teams_url` antes de navegar (`scripts/nav_url_guard.py`): solo https, sin credenciales embebidas, sin localhost, loopback, link-local ni rangos privados, ni nombres que resuelvan a ellos (al arrancar, un nombre que no resuelve en ese momento se acepta). Además, una guarda de navegación (`install_route_guard`) valida cada navegación del navegador en modo estricto: obtiene la respuesta sin seguir redirecciones, valida el destino de `Location` antes de que el navegador conecte y bloquea si el DNS no se puede verificar. Residuo conocido: un DNS con rebinding entre la validación y la petición no está cerrado todavía. El daemon escribe ahora `ts` en UTC con sufijo `Z`; el verificador lee un `ts` sin sufijo como hora local y trata uno en el futuro como stale, para que el umbral de 30 min no se desplace con la zona horaria.
