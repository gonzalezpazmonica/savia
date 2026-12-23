---
version_bump: minor
section: Added
---

SE-560 AC-2: primera versión con casos del golden set de revisoras (versión 2 del conjunto). Cinco hallazgos P1, uno por clase de la lista cerrada, confirmados con prueba y con su PR de origen (#1288, #1432, #1566, #1783, #1786), y tres casos negativos `PASS`. La entrada de cada caso es el fragmento que la revisora tenía delante, tomado del historial. El test del conjunto real deja de saltarse y exige cubrir todas las clases y al menos un tercio de negativos. Ninguna clase llega todavía al mínimo de control. El harness (S2) no está hecho.
