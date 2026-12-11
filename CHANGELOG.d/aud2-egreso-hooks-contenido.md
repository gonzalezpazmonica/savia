---
version_bump: patch
section: Fixed
---

### Fixed

- Los guardas de credenciales ya no se saltan ensamblando el token (comillas, `printf`) ni codificándolo en Base64; el hook de escritura inspecciona ahora el contenido de Write y Edit, y falla cerrado si falta `jq` o la entrada es ilegible. Auditoría externa de egreso, hallazgos 3, 4 y 5 (llegan como parche a `.claude/hooks/`).
