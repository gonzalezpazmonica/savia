---
version_bump: patch
section: Fixed
---

### Fixed

- `tests/test-data-sovereignty.bats`: el test «devuelve UNAVAILABLE sin servidor» alcanzaba la ruta heredada de `ollama-classify.sh` solo porque el sandbox no instalaba el clasificador delegado; al instalarlo (el gate falla cerrado sin él) la entrada corta daba PUBLIC y el job «BATS Hook Tests» quedaba en rojo. El test retira ahora el delegado a propósito y un caso nuevo cubre la degradación a AMBIGUOUS con el delegado y sin servidor.
