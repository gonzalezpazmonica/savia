---
version_bump: patch
section: Added
---

### Added

- `scripts/domain-glossary-lint.py`: lint con fallo cerrado de glosarios SKOS de SaviaDomains (bloques `yaml` y `tsv` dentro de ficheros .md): claves obligatorias, `broader` existente y sin ciclos, lista cerrada de predicados SSSOM y rechazo de términos generados marcados `certified`; tests en `tests/test_domain_glossary_lint.py`
