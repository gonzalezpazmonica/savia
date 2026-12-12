---
version_bump: patch
section: Fixed
---

### Fixed

- `contract-pin.sh check --path` ya no acepta una copia intacta en otra ruta: solo reafirma la ruta fijada en el catálogo.
- `contract-pin.sh additive-check` rechaza claves JSON duplicadas, raíces que no sean objeto, varios documentos y JSON inválido (fail-closed, también con BOM UTF-8).
- `contract-pin.sh check --path` compara rutas sin `realpath -m` (portable a macOS) y falla si no puede resolverlas.
- `validate-layer-contract.sh` falla (exit 2) si el escaneo no encuentra ficheros o si una ruta explícita no existe, en vez de dar OK con 0 ficheros.
- El test AC-5 de `test-contract-pin.bats` crea de verdad el segundo contrato y exige que se pinee.
