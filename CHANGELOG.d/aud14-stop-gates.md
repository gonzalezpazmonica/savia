---
version_bump: patch
section: Security
---

### Security

- stop-gates: la comprobación de estado de la respuesta final (DOD-004) ya no se da por buena con cualquier herramienta (`echo`, `true`…): exige una comprobación pertinente y exitosa en el turno.
- pr-summary-gate: sin revisión del resumen por el modelo (sin curl, sin conexión, respuesta vacía, no legible o con «ok» no booleano) o con la sección narrativa vacía, `gh pr create` se bloquea; antes se saltaba la revisión.
- pre-commit-review: una credencial en los ficheros staged bloquea el commit (también el hook de git instalado); un fallo de git ya no se confunde con «nada que revisar». Los avisos de calidad siguen siendo solo avisos.
- pr-summary-gate (revisión r1): el bloqueo por fallo de la revisión solo rige con revisor configurado (`ANTHROPIC_BASE_URL`); sin él avisa de que falta configurarlo en vez de llamar a la API pública con una clave de relleno. Un error de la API (401, modelo) se dice como tal, no como «no parseable». Si el criterio sin revisor debe ser también cerrado, lo decide la operadora.
- pre-commit-review (r1): no cuentan como credencial los ficheros de test/fixture ni los valores con forma de nombre de variable de entorno. El cierre del aviso de calidad es parcial: solo la credencial bloquea; TODO, debug y `any` siguen siendo aviso.
- DOD-004 (r1): `echo x | grep x` ya no cuenta como comprobación; `bash -c "git status"` sí.
- La regla `pr-natural-language-summary.md` describe el comportamiento real del gate.
- Los cambios en `.claude/hooks/` van en `aud14-stop-gates.patch` y `aud14-stop-gates-r1.patch` (la orquestadora los aplica).
