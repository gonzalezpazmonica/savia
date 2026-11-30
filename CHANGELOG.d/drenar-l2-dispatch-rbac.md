---
version_bump: patch
section: Fixed
---

### Fixed

- subagent-dispatch-gate.sh: el id de modelo, el frontend y la ruta del registro ya no se escriben dentro del programa Python; un id como `x' or True or '` daba por permitido cualquier modelo. Van por argv a un programa constante, y la consulta a `opencode models` compara literal (`grep -xF`), así que `.*` tampoco pasa. Registro ilegible o con forma inesperada, id vacío o con salto de línea: deniega
- rbac-check.sh: persona, comando, tenant y ruta llegan por argv a un heredoc entre comillas (antes, una comilla doble ejecutaba código). La decisión es siempre JSON válido y coincide con el código de salida; sin PyYAML o con un rbac.yaml de forma inesperada deniega (antes, mencionar el comando en el fichero bastaba para permitir). Se retira la función `emit`, que no se usaba
