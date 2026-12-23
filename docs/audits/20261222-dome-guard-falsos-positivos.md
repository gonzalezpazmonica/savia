# dome-guard: diagnóstico de falsos positivos (2026-12-22)

Guard: `.claude/hooks/dome-guard.sh` (núcleo `lib/dome_guard.py`, gemelo `savia-gates/lib/dome-guard.ts`).

## Resumen

- La causa principal no es que el guard crea que la orden toca una cúpula: es que **no puede saberlo**. Una
  variable o un `$(...)` como argumento de un programa que no conoce (o que mueve y borra) pregunta siempre.
- Se puede demostrar que no escribe solo una parte pequeña: el parche propuesto quita **196 de 4.568** avisos
  de Bash reproducidos con este motivo (4,3 %). **No resuelve las noches paradas.**
- El resto ejecuta código arbitrario (`bats`, `bash`, `git`, `python`, `systemd-run`, `systemctl`) o lee un
  fichero cuyo nombre está en una variable. Leyendo la orden no se puede demostrar que sea inocuo.

## Método

Registros locales de sesión: adjuntos del hook con decisión `ask`, unidos a la llamada por su identificador.
5.639 avisos del guard en total; 4.390 con el motivo «Usa una propuesta». Las órdenes de Bash con ese motivo o
con «no es una lectura conocida» (4.568) se volvieron a pasar por el núcleo actual, anotando la primera
construcción que dispara el aviso. Todo en local; aquí no hay órdenes literales ni rutas privadas.

Límites de la medida:

- Se reproduce contra el disco de hoy, no el del momento del aviso (12 órdenes ya pasan hoy).
- «Menciona una cúpula» es una búsqueda textual de la carpeta de cúpulas o de sus nombres. Mencionar no es
  tocar, y no mencionar no demuestra que no toque (una variable puede apuntar dentro).

## Por construcción de shell

| Construcción que dispara | Casos | Mencionan cúpula | Quita el parche |
|---|---:|---:|---:|
| Variable como argumento | 2.543 | 82 | 79 |
| Sustitución `$(...)` | 711 | 15 | 48 |
| Nombra la cúpula (sin otro disparador) | 432 | 378 | 0 |
| Comodín | 316 | 2 | 0 |
| Ancestro literal de una cúpula (`df`, `.`) | 214 | 31 | 68 |
| Ruta literal dentro de una cúpula | 191 | 119 | 0 |
| `$((..))`, `$?`, `${..}` | 67 | 2 | 1 |
| Sustitución de proceso `<(...)` | 51 | 0 | 0 |
| `cd` más un nombre de la ruta | 32 | 11 | 0 |
| `git clean` / `git stash -u` | 9 | 0 | 0 |
| Registro o concesión | 2 | 1 | 0 |
| **Total** | **4.568** | **641** | **196** |

Los comodines son sobre todo expansiones en un directorio con más de 5.000 entradas: el guard corta y
pregunta. Subir el tope no se ha hecho: es un umbral de seguridad y no demuestra nada sobre el resto de la orden.

## Qué cambia el parche

Un programa deja de contar como destructivo solo si **toda** la orden, anidadas incluidas, cumple:

1. Todos los programas están en una lista cerrada que no escribe ficheros ni ejecuta otros.
2. Todas las redirecciones son literales y se siguen comprobando.
3. Ningún `cd` ni lector de contenido (`cat`, `grep`, `tail`, `jq`…) recibe un argumento dinámico.
4. Ningún literal contiene `$(` ni comillas invertidas, ni se asignan variables como `PATH` o `GH_*`.

Programas afectados: `gh pr|run|issue` de consulta, `gh api` sin ficheros, cuerpo ni método, `[`, `basename`,
`dirname`, `df`, `readlink`, `sleep`, `seq`, `:`. No hay exenciones por nombre de guion ni por carpeta.

Riesgo que se acepta si se aplica: una consulta `gh` con variables ya no pregunta de rebote. El guard nunca
fue un control sobre GitHub.

## Huecos previos encontrados (no los introduce ni los cierra el parche)

- `sort -o "$f"` pasa hoy: `sort` figura como programa que no destruye y el destino dinámico se ignora.
- `echo x > "$f"` pasa hoy si nada más en la orden nombra la cúpula: límite léxico ya declarado.

## Qué reduciría el grueso (no está en el parche)

- Seguir el valor de variables de bucle con listas literales. Es un analizador nuevo y amplía la superficie
  de un control de seguridad.
- Que las sesiones nocturnas corran con sandbox del motor o en modo mediado (SE-434), donde la protección no
  depende de leer la orden. Es la defensa en profundidad que el propio hook declara.
