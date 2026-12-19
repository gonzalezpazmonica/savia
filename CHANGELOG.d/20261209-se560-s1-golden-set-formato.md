---
version_bump: minor
section: Added
---

SE-560 aprobada por la operadora (2026-12-09) y S1 (formato y validador) del golden set de revisoras: lista cerrada de clases de fallo, manifiesto con pesos y mínimo de control, y `scripts/reviewer-golden-validate.py`, que comprueba campos, hashes, recuentos, split inmutable entre versiones, correcciones con razón y confidencialidad (AC-1, AC-7, AC-9, AC-11, AC-12). El conjunto inicial está vacío: AC-2 espera hallazgos P0/P1 confirmados con su PR de origen. El harness y la ponderación (S2) no están hechos.

Revisión r1: el validador rechaza que una versión posterior elimine un caso de la anterior (D2, AC-7), da error limpio con `failure_class` no textual y valida los pesos del manifiesto (enteros, `fn_p0 >= fn_p1 >= false_alarm`). AC-2 queda anotado como abierto en la spec.
