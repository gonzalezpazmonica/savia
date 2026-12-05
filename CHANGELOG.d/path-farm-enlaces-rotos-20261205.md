---
version_bump: patch
section: Fixed
---

### Fixed

- Tests «sin timeout/python3/jq en PATH»: el PATH recortado toleraba mal los enlaces rotos de /usr/bin del runner (grub-ntldr-img) y dejaba rojo el guardián de la marca del plano de control; helper común `path_farm` con test de regresión (medido con mutación: el test muere sin `-L`) y fail-closed: un `ln` fallido ya no se traga aunque la última entrada sea una exclusión
