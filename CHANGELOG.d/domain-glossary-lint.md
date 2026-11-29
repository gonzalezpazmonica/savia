---
version_bump: patch
section: Added
---

### Added

- `scripts/domain-glossary-lint.py`: lint con fallo cerrado de glosarios SKOS de SaviaDomains (bloques `yaml` y `tsv` dentro de ficheros .md, ignorando ejemplos en otras vallas): claves obligatorias y sin repetir, `broader` existente y sin ciclos, lista cerrada de predicados SSSOM, mapeos sin duplicar con `subject_id` presente en el glosario, y `certified` solo si `status.person` figura en la lista positiva `--certifier` (sin lista, ningún término certificado). El lint no detecta por sí mismo si un término lo generó una IA: confía en quién se declara en `person`. Tests en `tests/test_domain_glossary_lint.py`, ejecutados en CI por `tests/bats/test-domain-glossary-lint.bats`
