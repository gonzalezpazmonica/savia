### Fixed

- Las reglas `Write(...)` y `MultiEdit(...)` sobre `~/.savia/preferences.yaml` en `.permissions.deny` no casan con ninguna herramienta desde Claude Code v2.1.330 y daban falsa sensación de protección. El test `test-prefs-write-guard.bats` ahora exige solo las reglas `Edit(...)` (que ya cubren todas las herramientas de escritura) y falla si queda alguna regla muerta. El cambio en `.claude/settings.json` va como parche aparte porque ese fichero está fuera del alcance del trabajador.
