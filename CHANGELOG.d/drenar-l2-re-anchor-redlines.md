---
version_bump: patch
section: Fixed
---

### Fixed

- `re-anchor-redlines.sh` deja de meter datos en el texto del programa Python (clase L2): session_id, rutas y contadores van por argv a un programa constante (`python3 -I -` con heredoc literal), y los contadores del fichero de estado y `SAVIA_RE_ANCHOR_INTERVAL` se validan con `scripts/lib/uint.sh`; un valor no entero se reinicia a 0 en vez de ejecutarse o poner el contador al tope. Test: `tests/test-re-anchor-redlines-argv.bats`.
