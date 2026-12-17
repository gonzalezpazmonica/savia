---
version_bump: patch
section: Security
---

### Security

- stop-gates: la comprobación de estado de la respuesta final (DOD-004) ya no se da por buena con cualquier herramienta (`echo`, `true`…): exige una comprobación pertinente y exitosa en el turno.
- pr-summary-gate: sin revisión del resumen por el modelo (sin curl, sin conexión, respuesta vacía, no legible o con «ok» no booleano) o con la sección narrativa vacía, `gh pr create` se bloquea; antes se saltaba la revisión.
- pre-commit-review: una credencial en los ficheros staged bloquea el commit (también el hook de git instalado); un fallo de git ya no se confunde con «nada que revisar». Los avisos de calidad siguen siendo solo avisos.
- Los cambios en `.claude/hooks/` van en `aud14-stop-gates.patch` (la orquestadora los aplica).
