---
version_bump: patch
section: Added
---

SE-557 (APPROVED por la operadora el 2026-12-09), slice P1: `scripts/csc-cadenas.py` pasa a dar recibo de coste con procedencia.

- Cada cifra lleva procedencia (`estimado`, `contrastado`, `desconocido`); hoy solo se emiten `estimado` y `desconocido`, `contrastado` queda reservado hasta que haya un contador con el que cotejar.
- Un coste no medido (error de API por cuota, traza sin resultado, total 0 sin uso de modelo) es nulo, nunca 0. Las sumas por cadena, por semana y de cohorte se rotulan «mínimo conocido (k sin medir)» si falta algún elemento.
- Una corrección (`corrige` = `session_id` del original) sustituye al original en la suma sin modificarlo.
- Aviso de gasto por trabajo, solo en modo aviso: `--umbral-trabajo USD` o `SAVIA_COSTE_AVISO_USD`; avisa por encima del umbral y no corta nada.
- El experimento prerregistrado de modelos (P2) vive en Labs y no entra en este cambio.
