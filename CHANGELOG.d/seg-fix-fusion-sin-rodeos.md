---
version_bump: patch
section: Fixed
---

### Fixed

- Ya no se puede fusionar ni aprobar una PR esquivando el guion de fusiones: el guard de órdenes reconoce la fusión y la autoaprobación aunque vengan disfrazadas (llamada directa a la API de GitHub, GraphQL, `command`, `env`, rutas absolutas, comillas, `bash -c`, `eval`, subshells, la orden o el subcomando de gh guardados en una variable escrita en la misma orden o sacados de otra orden, `xargs` y GNU `parallel` que completan la orden con lo que leen, `busybox`). Si el analizador no puede decidir, bloquea. Lo que la orden no deja ver (una variable que viene de un fichero, de un argumento o del entorno) no lo juzga. La fusión legítima sigue yendo por `scripts/merge-sprint.sh`.
- Es una defensa de más, no la barrera principal: la que manda es la protección de rama de GitHub. El guard no ve lo que el texto de la orden no deja ver: un guion escrito antes en un fichero y ejecutado después, un alias de gh que ya existía o un `git push` directo a la rama base.
- El guard de memoria verificada encuentra la memoria de esta instalación (antes buscaba una ruta fija de otra máquina y no hacía nada), y el de origen marca como no fiable lo que llega de `gh pr view`, de búsquedas web y de herramientas MCP.
- `xargs -I{} gh pr checks {}` y parecidas vuelven a pasar: el marcador de `xargs -I` solo bloquea cuando cae en el subcomando de gh o en el verbo de `gh pr`.
- Antes del verbo de `gh` y de `gh pr` solo valen las opciones que el guard conoce (`-R`/`--repo`, `-h`, `--help`, `--version`). Una opción desconocida, con el nombre en una variable (`gh pr -$f o/r merge`) o con el marcador de `xargs -I` (`xargs -I{} gh pr -{} o/r merge`) se bloquea, porque puede llevar valor y esconder el verbo. Si el nombre de la orden también viene de una expansión (`$(echo gh) pr -$f o/r merge`, `"$G" pr -$f …`), solo se bloquea la opción con el nombre en una expansión; las opciones literales (`"$EDITOR" -x fichero`) siguen pasando. Detrás del verbo no cambia nada.
- Los tests del analizador de fusiones y de los gates de memoria y estándares pasan a `tests/bats/` con reglas de selección: la CI los ejecuta cuando una PR toca esas piezas (antes no los ejecutaba nunca).
- La compuerta de estándares juzga la confidencialidad con el escáner de la rama base, igual que la CI: una PR que rebaja el escáner ya no se aprueba a sí misma.
