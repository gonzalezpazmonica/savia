---
version_bump: patch
section: Fixed
---

### Fixed

- learning-lifecycle (SE-497 S0-5): la comprobación de «ya firmada» mira solo la cabecera de la lección. Una lección activa que citaba en su cuerpo `human_trailer: <firma nueva>` no se podía volver a firmar: salía «SIN CAMBIO», conservaba la firma vieja y el registro no recibía fila (defecto D1 de la auditoría de mutación de #1667).
