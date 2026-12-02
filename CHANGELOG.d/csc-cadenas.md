---
version_bump: minor
section: Added
---

### Added

- `scripts/csc-cadenas.py`: coste por contrato satisfecho (CSC) de las cadenas calculado a partir de las trazas (solo lectura, `--trazas`/`--cadenas`, JSON o texto, `--desde` para la censura izquierda) y sus tests en `tests/test-csc-cadenas.bats` (ECDE A1)

### Fixed

- `scripts/csc-cadenas.py`: el coste acumulado por `session_id` ya no se suma varias veces; todo `api_error` cuenta como rechazado y su coste previo se informa aparte; marcas de traza inválidas pasan a huérfanas; `--desde` cuenta las cadenas sin INICIO legible y compara en zona común; aviso de N3 también sin `modelUsage`; rechazados de la cohorte separados del global (revisión r0 de ECDE A1)
