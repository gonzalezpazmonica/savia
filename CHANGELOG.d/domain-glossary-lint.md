---
version_bump: patch
section: Added
spec: SE-545
---

### Added

- `scripts/domain-glossary-lint.py`: lint con fallo cerrado de glosarios SKOS de SaviaDomains (bloques `yaml` y `tsv` dentro de ficheros .md, ignorando ejemplos en otras vallas): claves obligatorias y sin repetir, `broader` existente y sin ciclos, lista cerrada de predicados SSSOM, mapeos sin duplicar y con un solo predicado por par `subject_id`–`object_id` (SKOS S46: `exactMatch` es disjunto de `broadMatch`), `subject_id` presente en el glosario, `broader` validado sin límite de profundidad, y `certified` solo si `status.person` figura en la lista positiva `--certifier` (sin lista, ningún término certificado). El lint no detecta por sí mismo si un término lo generó una IA: confía en quién se declara en `person`. Tests en `tests/test_domain_glossary_lint.py`, ejecutados en CI por `tests/bats/test-domain-glossary-lint.bats`
