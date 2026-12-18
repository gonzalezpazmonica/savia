---
version_bump: patch
section: Fixed
---

### Fixed

- `slm-data-prep.sh` (auditoría 2 del pipeline SLM, ronda 1 de revisión): una marca explícita N3/N4/N4b ya no se salta si el fichero empieza con BOM UTF-8 o con líneas en blanco. Lo no etiquetado ya no se recoge (ver `20261212-changed-aud2-cierre-hold.md`).
- `slm-export-gguf.sh`: `--base` se escapa en `export-manifest.json`; antes una comilla o una barra invertida dejaban el manifiesto como JSON inválido.
- Tests de `slm-deploy.sh`: cubren también el fallo de los pasos 2 (Modelfile) y 3 (registro).
