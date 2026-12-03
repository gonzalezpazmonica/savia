---
version_bump: patch
section: Fixed
---

### Fixed

- Restos de los barridos de seguridad del 27-11:
  - `credential-proxy.sh` ya no pone el PAT en la línea de órdenes (antes iba en `sed`, en la URL de `git clone`, en `git -c credential.helper` y en `curl -H`, visible con `ps` para cualquier usuario). Git lo recibe de un helper que lo lee del entorno y curl de una configuración por stdin. De paso: el helper de `git-push` nunca se llamaba y la cabecera Basic de Azure DevOps codificaba mal `:PAT`.
  - `sovereignty-decide.sh` ya no mete la confianza ni la ruta de la política dentro de código Python (una comilla ejecutaba código), arma la salida con `jq` (una etiqueta con comillas ya no puede pisar `action`) y bloquea si la confianza no es un número, en vez de dejar pasar.
  - `knowledge-lint.sh --fix` borra las entradas huérfanas de `MEMORY.md` comparando el enlace como texto. Antes lo metía en una orden de `sed`: un enlace como `a|e orden;#` ejecutaba la orden y `.*` vaciaba el índice.
  - `sdd-research-lane.sh` actualiza la línea de frescura sin `sed`: una fecha `--fetched` como `0|;e orden;#` ejecutaba la orden. Los claims con barras invertidas ya no se alteran al guardarse.
  - `model-capability-resolver.sh` entrecomilla cada valor de su salida. Se carga con `source`, y un nombre de modelo como `x;orden` (de `SAVIA_MODEL` o `--model`) ejecutaba la orden.
  - `azdevops-queries.sh update` pasa campo y valor a `jq` como datos. Antes iban dentro del filtro: un valor como `",x:$ENV.AZURE_DEVOPS_EXT_PAT,y:"` sacaba el PAT por la salida, y un valor con espacios rompía la respuesta después de haber escrito en Azure DevOps.
  - `jwt-mint.sh` valida `key_prefix` (8 hexadecimales), `--ttl` (entero positivo) y `--scope` (sin comillas ni separadores), escapa el nombre en SQL y monta el JWT y las respuestas con `jq`. Antes un `key_prefix` con SQL firmaba un token con la clave activa de otra persona, un `--scope` con comillas firmaba `scope: admin` y un `--ttl` hostil ejecutaba órdenes.
