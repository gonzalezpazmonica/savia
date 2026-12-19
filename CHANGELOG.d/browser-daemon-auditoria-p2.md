---
version_bump: patch
section: Fixed
---

### Fixed

- browser-daemon (auditoría externa bc04e00, P2): `check-daemon-auth.sh` leía `last_check` pero el daemon escribe `ts`, así que un estado `running` sin timestamp válido se daba por ok. Ahora lee `ts` (y `last_check` por compatibilidad) y trata ausente o inválido como stale (exit 3). El daemon valida `mail_url`, `calendar_url` y `teams_url` antes de navegar (`scripts/nav_url_guard.py`): solo https, sin credenciales embebidas, sin localhost, loopback, link-local ni rangos privados, ni nombres que resuelvan a ellos (un nombre que no resuelve se rechaza, también al arrancar: falla cerrado; el host se normaliza y se rechazan codificaciones porcentuales). Además, una guarda de navegación (`install_route_guard`) valida cada navegación del navegador en modo estricto y bloquea si el DNS no se puede verificar. Chromium no vuelve a enrutar los saltos 3xx que sigue por su cuenta, así que el handler no entrega nunca un 3xx: obtiene cada salto sin seguir redirecciones, valida su `Location` (tope de 10 saltos) y relanza la navegación a ese destino con una página puente, de modo que cada salto entra por la guarda antes de conectar (medido con Chromium real: una cadena de dos saltos hacia una IP privada deja 0 peticiones en el servidor privado). `response_handler` solo comprueba la IP cuando Chromium tiene conexión propia y actúa después de la petición. Residuo conocido, pendiente de decisión: un DNS con rebinding entre la validación y `route.fetch` no está cerrado, y los subrecursos no se comprueban. El daemon escribe ahora `ts` en UTC con sufijo `Z`; el verificador lee un `ts` sin sufijo como hora local y trata uno en el futuro como stale, para que el umbral de 30 min no se desplace con la zona horaria.

- La guarda sigue en el propio handler las redirecciones 307/308 de POST (conserva método y cuerpo, valida cada salto, no reenvía cookies a otro origen); antes las abortaba (P2 de la revisión de Codex a la PR 1811).
