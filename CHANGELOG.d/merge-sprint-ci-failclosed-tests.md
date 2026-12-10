### Fixed
- merge-sprint: el CI de main y de los checks obligatorios cuenta como verde solo con success, skipped o neutral (skipping en los checks del PR); cancelled, stale, action_required y estados desconocidos fallan cerrados. Tests de regresión para `main_ci` y `required_ok`, y el bats AC-D3 deja de colar la salida del hook de revocación en `gh pr checks`.
