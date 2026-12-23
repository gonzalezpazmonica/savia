---
version_bump: patch
section: Fixed
---

Auditoría independiente de scripts/lib: `managed_artifacts.py` confina el destino al root y rechaza symlinks (install, sync, uninstall, probe y backup salen con código 3 sin tocar el fichero), y la propiedad exige una línea completa que sea exactamente la marca del artifact_id. `render-unit.sh` rechaza saltos de línea y retornos de carro en repo, usuario y home antes de renderizar la unidad systemd.
