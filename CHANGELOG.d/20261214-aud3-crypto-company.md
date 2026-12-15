---
version_bump: patch
section: Fixed
---

### Fixed

- Mensajería cifrada y repo de empresa: cierra los cinco P1 y los P2 baratos de la tercera auditoría externa (Codex).
  - `savia-messaging.sh`: `--priority`, `--thread` y `--reply-to` exigen valor y rechazan uno con forma de opción. Antes `--priority --encrypt` se comía `--encrypt` y el cuerpo salía en claro. Las opciones y el asunto se validan antes de tocar el cuerpo; el asunto no puede traer saltos de línea y sus comillas se sustituyen para que no inyecte campos en la cabecera.
  - Directorio y clave pública se leen del mismo commit de `origin/main`; si la clave falta en el remoto (revocada) el envío falla en vez de recuperarla de la rama local.
  - `savia-branch.sh`: las escrituras rechazan rutas absolutas, `..`, `.git` y enlaces simbólicos, y comprueban cada paso. Un pendiente sin destinatario ya no corta la entrega de los demás.
  - `privacy-check-company.sh`: un error del motor (`grep` con código 2) bloquea; ya no cuenta como «sin coincidencias». Analiza el commit exacto y las líneas de todos los commits pendientes de publicar, y `company-repo.sh sync` publica ese mismo SHA.
  - `sync` termina con error si falla el `fetch`, la entrega de pendientes o el push; antes decía «Sync complete».
  - `sync` falla cerrado: sin `privacy-check-company.sh` no se publica nada, y sin `savia-branch.sh` termina con error en vez de saltarse la entrega de pendientes.
  - `savia-crypto.sh`: el cuerpo se cifra por tubería, sin `plain.txt` en disco; `keygen --force` genera el par en un directorio privado y solo lo instala si todo salió bien.
  - `read` descifra antes de marcar como leído; un cifrado que no se abre se queda sin leer. El lector de cabeceras ancla el campo al inicio de línea.
  - Tests: `tests/test-company-messaging-audit3.bats` (21 casos, cada uno en rojo antes del arreglo y mutado después).
