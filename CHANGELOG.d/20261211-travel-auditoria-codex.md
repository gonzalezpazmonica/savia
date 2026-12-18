---
version_bump: patch
section: Fixed
---

### Fixed

- Travel Mode (`scripts/savia-travel.sh`, `savia-travel-init.sh`): cierra los hallazgos P1/P2 de la auditoría de Codex sobre bc04e00 que no exigen decisión de diseño.
  - `pack`/`sync`: temporal único con `mktemp` y modo 0600 en lugar de `/tmp/savia.tar.gz`, limpieza con `trap` y aborto si `tar` falla (antes `|| true` seguía hacia OpenSSL).
  - La passphrase ya no va en argv de OpenSSL: `-pass env:` en `savia-travel.sh` y `savia-travel-init.sh`.
  - `verify` exige archivo y manifiesto y compara el hash; `unpack` lo verifica antes de descifrar y extraer. El manifiesto pasa a ser el sha256 del `.enc` (verificable sin passphrase); los manifiestos antiguos (hash del tar) dejan de valer y hay que repetir `pack`.
  - El dispatcher conecta `init` con `do_init` y define los helpers de log que `do_init` necesitaba.
  - Tests: `scripts/test-savia-travel-real.sh` (35 casos) invoca el script real con `HOME` y temporales aislados.
  - Pendiente de decisión de la operadora: cifrado autenticado (AES-CBC no autentica) y validación del ámbito de `clean`.
