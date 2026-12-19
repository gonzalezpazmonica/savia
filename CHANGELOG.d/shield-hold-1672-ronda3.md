---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield ya no lee un fichero del workspace si entre la comprobación y la apertura alguien cambia una parte de la ruta por un enlace hacia fuera: abre sin seguir enlaces y vuelve a comprobar dónde está lo que ha abierto.
- Si el token del Shield ya existía con permisos que otros podían leer, el daemon lo deja en solo lectura para la persona (0600) y lo avisa.
- Los guardas de OpenCode y Codex rechazan, y por tanto bloquean, un patrón de fichero de más de 512 piezas: un patrón así no puede ser un nombre real y antes podía tardar segundos en evaluarse.
- Las pruebas de rendimiento del guarda de patrones ya no fallan por tener la máquina cargada: miden el mejor de cinco intentos tras calentar, con la misma cota.
