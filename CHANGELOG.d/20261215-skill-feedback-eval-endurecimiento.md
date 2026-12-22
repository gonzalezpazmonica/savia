---
version_bump: patch
section: Fixed
---

### Fixed

- La evaluación de calidad de skills y el registro de feedback ya no se dejan manipular ni pierden datos en silencio (auditoría externa de Codex).
  - `skill-quality-eval.sh`: solo acepta identificadores de skill simples; un `../` o una ruta absoluta ya no leen un `SKILL.md` externo ni escriben caché e informe fuera de `output/skill-quality`.
  - `skill-quality-eval-all.sh`: el nombre de una skill ya no se ejecuta como código Python al generar el JSON por lotes; los nombres inválidos se saltan y cuentan como error. Un lote sin ninguna skill falla en vez de terminar con éxito.
  - `skill-feedback-rank.sh`: leía el log vacío y daba siempre 0 invocaciones; ahora lee el fichero y falla si no se puede interpretar.
  - `skill-feedback-log.sh`: serializa con `jq`, de modo que comillas y saltos de línea en el feedback no corrompen el JSONL; rechaza duración y contexto no numéricos.
  - Tests: `tests/test-skill-feedback-eval-hardening.bats` (11 casos; 8 en rojo antes del arreglo, 3 son guardas de regresión).
