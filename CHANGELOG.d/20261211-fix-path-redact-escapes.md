---
version_bump: patch
section: Fixed
---

### Fixed

- `path-redact.sh` (auditoría externa de Codex, P2): redacta también el HOME codificado (`%2Fhome%2Fuser`, `%2f`) y rutas Windows de cualquier usuario (`C:\Users\x`, `C:/Users/x`, separadores codificados), sin depender del HOME local. `--check` distingue grep 0 (encontrado), 1 (limpio) y >1 (error de lectura, sale 2): antes un error de grep se leía como «sin coincidencias».
