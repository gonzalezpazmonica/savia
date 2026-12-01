---
version_bump: patch
section: Security
---

### Security

- SE-466: las dependencias npm fijadas quedan sin avisos altos ni críticos de OSV. savia-sonora sube js-yaml, undici, shell-quote (1.11.0, por GHSA-pqg4-j6r4-53mv), vite, source-map-js, brace-expansion, browserslist, react-router(-dom), zod y postcss dentro de su versión mayor. `scripts/` fuerza con `overrides` image-size 2.0.3 y uuid 11.1.1, que ni pptxgenjs ni exceljs suben; `tests/test-scripts-npm-deps-floor.bats` fija los mínimos y comprueba que los informes xlsx y pptx se siguen generando.
