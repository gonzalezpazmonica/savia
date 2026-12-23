---
version_bump: patch
section: Fixed
---

### Fixed

- `contract-pin.sh check --path` ya no acepta una copia intacta en otra ruta: solo reafirma la ruta fijada en el catálogo.
- `contract-pin.sh additive-check` rechaza (fail-closed) claves JSON duplicadas, raíces que no sean objeto, varios documentos, JSON inválido y cadenas o claves con surrogados UTF-16 sueltos (U+D800–U+DFFF, que jq normaliza a U+FFFD); también con BOM UTF-8. No rechaza otras divergencias posibles entre Python y jq que no se hayan medido.
- `contract-pin.sh check --path` compara rutas sin `realpath -m` (portable a macOS) y falla si no puede resolverlas.
- `validate-layer-contract.sh` falla (exit 2) si el escaneo no encuentra ficheros o si una ruta explícita no existe, en vez de dar OK con 0 ficheros.
- El test AC-5 de `test-contract-pin.bats` crea de verdad el segundo contrato y exige que se pinee.
