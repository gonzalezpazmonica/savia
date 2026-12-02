---
version_bump: minor
section: Added
---

### Added

- Veredicto tripartito de seguridad (`disposition: confirmed|not_actionable|needs_review` con `proof_gaps`) con validador `scripts/security-disposition-validate.py`, y fusión sin pérdida de hallazgos del tribunal por clave de instancia (`scripts/court-findings-merge.py`: conserva ids, gravedad máxima, confianza mínima, nunca une ficheros distintos). Ideas adaptadas de openai/codex-security (Apache-2.0). La fusión acepta el formato real de los jueces (YAML, `category` como familia, sin `confidence`) y el orquestador del tribunal ejecuta el validador del veredicto.
- La fusión del tribunal ya no pierde el veredicto: un `confirmed` gana a un `not_actionable` sea cual sea el orden de los informes, se unen los `proof_gaps` y `merged_from` guarda la prueba de cada hallazgo. Categorías equivalentes de jueces distintos (validation/edge-case, error-handling/silent-failure, complexity/nesting/over-engineering) comparten familia. Un hallazgo con `line: null` pasa intacto con aviso, `COURT_FINDINGS_MERGE=off` con varios informes da un JSON válido y el validador devuelve 2 si no puede leer el fichero.
