---
version_bump: patch
section: Security
---

### Security

- Revisión de G2: el test de la revisora fuera del workspace pasaba el gh falso sin `G2_GH`, así que caía al `gh` real y llamaba a GitHub; ahora lo recibe y la suite vuelve a verde. La guía de migración documenta que `G2_PYTHON`, `G2_GH` y `G2_GIT` vienen del entorno (coherencia, no contención) y que el nonce prueba ejecución, no es un secreto.
