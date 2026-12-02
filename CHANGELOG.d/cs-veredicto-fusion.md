---
version_bump: minor
section: Added
---

### Added

- Veredicto tripartito de seguridad (`disposition: confirmed|not_actionable|needs_review` con `proof_gaps`) con validador `scripts/security-disposition-validate.py`, y fusión sin pérdida de hallazgos del tribunal por clave de instancia (`scripts/court-findings-merge.py`: conserva ids, gravedad máxima, confianza mínima, nunca une ficheros distintos). Ideas adaptadas de openai/codex-security (Apache-2.0). La fusión acepta el formato real de los jueces (YAML, `category` como familia, sin `confidence`) y el orquestador del tribunal ejecuta el validador del veredicto.
