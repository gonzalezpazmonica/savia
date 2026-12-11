---
version_bump: patch
section: Security
---
- **Ledgers corporativos (revisión r1, P1)**: un ledger vaciado o borrado ya no verifica si su anclaje `.head` declara registros (antes `OVERALL: PASS`); un anclaje ilegible cuenta como «hay registros». Sin ledger ni anclaje sigue siendo «nada que verificar». Migración: un ledger anterior sin `.head` falla con `NO ANCHOR`; tras revisarlo a mano, se sella con una adopción nueva o creando `<ledger>.head` con `<nº de registros> <sha256 de la última línea>`. Sin `LEDGER_HMAC_KEY_FILE` el anclaje no autentica (quien reescribe el ledger puede reescribir el `.head`); firma real, pendiente de decisión de diseño.
- **Gate de monotonía (r1, P2)**: un id `CRIT-*` con `CRITERIO.md` ausente se rechaza en vez de fiarse de la dureza declarada. Un id nuevo con la fuente presente sigue pasando (no hay nada que rebajar).
- **No-write y atestación (r1, P2)**: la cabecera del escáner documenta que `remote-exec` solo cubre líneas con «registry» o «corporate»; el documento de atestación lleva `adoptions_basis: artefacto-presente` (`true` = artefacto presente, no adopción registrada).
