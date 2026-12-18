---
version_bump: minor
section: Changed
---

### Changed

- **Incompatible** — `slm-data-prep.sh collect` y `slm-dataset-prep.sh` excluyen los ficheros y registros sin etiqueta de confidencialidad. Solo `--allow-unlabelled` (`SLM_ALLOW_UNLABELLED=1` en `collect`) los readmite, y nunca por encima de N2 ni con niveles desconocidos. Antes lo no etiquetado pasaba.
- **Incompatible** — `corporate-body-validate.sh` autentica la firma de la tarjeta: HMAC-SHA256 del JSON canónico (sin `signature`) con la clave de `CORPORATE_TRUST_KEY_FILE` (por defecto `~/.savia/corporate-trust.key`). Sin clave legible, error `NO_TRUST_KEY` (fail-closed) y `corporate-adopt.sh` rechaza la tarjeta. El procedimiento de aprovisionamiento y firma está en `docs/corporate-model.md`.
- `vault-ops.sh`: `tree_has_no_links` ya no descarta stderr ni el código de salida de `find`; un fallo del recorrido cuenta como árbol no verificable (fail-closed).
