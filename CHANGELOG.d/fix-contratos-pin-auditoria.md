---
version_bump: patch
section: Fixed
---

### Fixed

- `contract-pin.sh check --path` ya no acepta una copia intacta en otra ruta: solo reafirma la ruta fijada en el catálogo.
- `contract-pin.sh additive-check` rechaza claves JSON duplicadas y raíces que no sean objeto.
- `validate-layer-contract.sh` falla (exit 2) si el escaneo no encuentra ficheros o si una ruta explícita no existe, en vez de dar OK con 0 ficheros.
- El test AC-5 de `test-contract-pin.bats` crea de verdad el segundo contrato y exige que se pinee.
