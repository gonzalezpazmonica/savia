---
version_bump: patch
section: Fixed
---

### Fixed

- `render_unit`: en `*Paths=` systemd no interpreta escapes C, así que `\x20` dejaba la ruta mal en silencio. Ahora el elemento de la lista con espacios va entre comillas dobles y una comilla doble en la ruta se rechaza.
