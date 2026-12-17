### Fixed
- `block-sensitive-tracking.sh`: normaliza la ruta (`../`, absoluta), compara formas lógica, física y cada salto de enlace simbólico contra el registro N3/N4, y falla cerrado (exit 2) con JSON ilegible o sin `jq`. Un alias del proyecto que cruza `.claude/external-memory/auto` y resuelve fuera ya se bloquea. Tests cruzados de Codex en `tests/test-sensitive-tracking-codex.bats`.
