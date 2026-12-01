---
version_bump: patch
section: Changed
---

### Changed

- Planificación: SE-546 (PROPOSED) corrige la firma de notas de Vaults (`write` la calculaba y la tiraba; `verify` buscaba un campo que nadie escribe y salía con 0 tras dar FAIL) y el recibo que afirmaba escrituras que git no registró, alineándolo con el recibo firmado de Savia Files. Solo spec, sin código.
- Planificación: SE-547 (PROPOSED) liga la decisión sobre una acción del gemelo de Soul al hash de lo que la persona vio, con 409 y cero efectos si no casa, y evita que los ids de acción se repitan tras reiniciar el gemelo. Solo spec, sin código.
