---
version_bump: patch
section: Security
---

### Security

- L1 (aritmética de bash con entrada externa): `scripts/lib/uint.sh` es la única validación de enteros (`require_uint NAME VALUE [MAX] [RC]`, decimal sin ceros a la izquierda, máximo 6 cifras y tope). `court-review.sh` y `coherence-court.sh` la cargan desde su propio directorio, fallan cerrado si falta y conservan sus mensajes y códigos de salida (2 y 1). `tests/test-uint-lib.bats` impide volver a definir la función fuera de la biblioteca; el ejecutor L4 enlaza `lib/` junto a las copias mutadas para que los mutantes fallen por su mutación y no por no cargar la biblioteca.
