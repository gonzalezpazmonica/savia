---
version_bump: patch
section: Fixed
---

### Fixed

- judge-routing-verify.sh ya no da PASS con una fila de routing colgante escrita en otra forma YAML válida (valor de `agent` en la línea siguiente, flujo `{…, agent: x}`, clave `"agent"` entre comillas o valor vacío): esas filas se rechazan como `UNPARSED ROW` (fail-closed). Auditoría de mutación de la PR #1622 con 17 tests nuevos en tests/bats/test-se527-verificadores-mutantes.bats
