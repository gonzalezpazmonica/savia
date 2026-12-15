---
version_bump: patch
section: Fixed
---

### Fixed

- Convertidor de agentes de OpenCode: la comparación de la lista de agentes permitidos de Task solo lee la cabecera, y ya no se puede ocultar añadiendo otra lista en el cuerpo o en otra clave.
- Convertidor: comprobar una fuente con solo subcarpetas y ningún agente ya no se da por sincronizada; los enlaces simbólicos anidados en el destino cuentan como diferencia; sin `rsync` (o si falla) aborta en vez de copiar a través de enlaces.

