---
version_bump: patch
section: Fixed
---

### Fixed

- `agent-messaging.sh status` (auditoría externa de Codex, P1): el `--id` se interpolaba dentro del código de `python3 -c`, de modo que un id con comillas ejecutaba Python arbitrario. Ahora se valida con lista blanca (`[A-Za-z0-9_-]`) y se pasa como argumento a Python.
- `agent-messaging.sh list --inbox` (P1): `../inbox/otro` leía bandejas ajenas. Ahora se rechaza (exit 2) cualquier nombre con `/`, `..` o que empiece por `.`, y se exige que la ruta resuelta (tras enlaces simbólicos) quede dentro del directorio de bandejas. La firma de remitentes (`--from`/`--role steer`) queda pendiente de decisión de diseño.
