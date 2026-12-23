---
version_bump: patch
section: Fixed
---

### Fixed

- `vault-frontmatter-gate` rechaza notas N1 en `projects/{slug}/vault/` y en el resto de formas de cúpula de proyecto que el hook cubre. Antes no se deducía el slug en esas rutas y no se comprobaban ni N1 ni el proyecto de la nota (auditoría 14, P1).
