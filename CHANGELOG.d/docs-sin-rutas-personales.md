---
version_bump: patch
section: Fixed
---

### Fixed

- Ficheros versionados sin rutas absolutas con el usuario de la operadora (`/home/<usuario>/…`): docs, specs, unidades systemd (marcador `/home/savia`, sustituido por los instaladores), tests y baselines de hooks usan `~`, `$HOME`, `<repo>` o rutas relativas.
- `scripts/confidentiality-scan.sh`: Check 9 falla si una línea añadida contiene `/home/<usuario-real>/`; el usuario sale de `SAVIA_HOME_USER` o `id -un`, nunca del repo.
- Instaladores de unidades systemd: `render_unit_to` renderiza a un temporal y mueve solo si sale bien, sin dejar la unidad vacía si falla.
