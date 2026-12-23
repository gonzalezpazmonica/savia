---
version_bump: patch
section: Fixed
---

### Fixed

- Pulse (SE-518): las órdenes dejan de interpretar el esquema línea a línea. El registro de eventos se comprueba con un predicado compilado a partir del mismo esquema (`validate` sigue decidiendo y explicando todo rechazo), `status` lo lee una sola vez y un proceso no vuelve a validar los bytes que ya validó. Con un registro sintético de 30 000 líneas, `job-beat` gasta unas 5 veces menos CPU y `status` unas 10 veces menos. No hay marca en disco ni dependencias nuevas.
