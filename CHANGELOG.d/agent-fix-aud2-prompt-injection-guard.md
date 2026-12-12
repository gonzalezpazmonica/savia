---
version_bump: patch
section: Security
---

### Security

- prompt-injection-guard (auditoría externa 2): un symlink dentro de una ruta de contexto (`docs/rules/`, `.opencode/rules/`) hacia `tests/` u `output/` ya no hereda la exclusión del destino: se escanea el contenido leído por la ruta pedida (Python y TS). Un fichero regular que existe pero no se puede leer ya bloquea con `unreadable-file` en lugar de omitirse. El timeout al leer stdin del hook bash (parche aparte, en `.claude/hooks/`) pasa a fail-closed. 8 tests BATS nuevos.
