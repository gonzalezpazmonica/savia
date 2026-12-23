---
version_bump: patch
section: Fixed
---

El índice de propuestas muestra las specs retiradas en su propio grupo (RETIRED) y no como sin etiqueta. SE-527 deja de presentar el motor de reacciones retirado como pieza en uso y SPEC-051 ya no lo nombra: ninguna propuesta viva depende de SPEC-050. En el test de referencias, la aserción que exigía al menos una mención en SPEC-051 se sustituye por la contraria (ninguna), porque contradecía los tests de cierre de la retirada.
