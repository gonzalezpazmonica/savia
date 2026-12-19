# Auditoría de mutación — PR #1732 (gates PreToolUse ante entrada basura)

Fecha: 2026-12-01. Objeto: `scripts/gates-basura-sweep.sh` tal como lo dejó eb5ce0fe9 en
`origin/main` (sin cambios hasta 5c0dccea0, base de esta rama). Alcance: las líneas que añadió
la PR, sobre todo `classify()` (BLOQUEA/NEUTRO/PERMITE/ERROR), la comparación con la lista base
(`--compare`) y el bucle del barrido.
Suite de la PR: `tests/test-gates-basura-bloquea.bats` (7 tests, verde en 48 s) con
`tests/baselines/gates-basura-permite.tsv`.
Suite nueva: `tests/test-gates-basura-mutantes.bats` (15 tests, verde en unos 3 s).

## Método

27 mutantes, cada uno una sustitución de texto aplicada una sola vez a una copia del guion,
fuera del worktree. Cada mutante vive en un árbol de enlaces simbólicos al worktree donde solo
`scripts/gates-basura-sweep.sh` es la copia mutada, así que la suite de la PR corre el barrido
completo (57 hooks reales × 4 entradas) sin cambios. Control: el árbol identidad (M00) da un
TSV idéntico al del worktree (23 BLOQUEA, 205 NEUTRO, 0 PERMITE, 0 ERROR).

La suite nueva no usa los hooks reales: monta en su `BATS_FILE_TMPDIR` una copia con 11 hooks
de juguete de salida y rc fijos, corre el barrido una vez y comprueba la clase de cada hook en
sus cuatro entradas. La comparación se prueba con TSV fijos. El código de producción no se
ha tocado.

## Resultado

| Mutante | Qué rompe | Suite de la PR | PR + nueva |
|---|---|---|---|
| M01 | `rc == 2` → `rc == 1` (bloquea el rc equivocado) | **sobrevive** | muere (1, 3-6, 9, 10) |
| M02 | `ask` deja de contar como BLOQUEA | **sobrevive** | muere (2) |
| M03 | `approve` deja de contar como PERMITE | **sobrevive** | muere (3, 6) |
| M04 | sin `.lower()`: `ALLOW` en mayúsculas no se reconoce | **sobrevive** | muere (4) |
| M05 | se ignora `hookSpecificOutput.permissionDecision` | **sobrevive** | muere (5) |
| M06 | sin lectura línea a línea del JSON | **sobrevive** | muere (6) |
| M07 | se quita la rama PERMITE por texto (rc 0 y allow/pass) | **sobrevive** | muere (7) |
| M08 | la regex de texto sin `re.I` | **sobrevive** | muere (7) |
| M09 | la regex de texto sin anclas `\b` | **sobrevive** | muere (8) |
| M10 | PERMITE por texto sin exigir rc 0 | **sobrevive** | muere (9) |
| M11 | rc 1 cuenta como NEUTRO | **sobrevive** | muere (9, 10) |
| M12 | `rc == 2` → `rc >= 2` (rc 3 o timeout bloquean) | **sobrevive** | muere (11) |
| M13 | decisión allow solo es PERMITE con rc 0 | **sobrevive** | muere (3-6) |
| M14 | la comparación siempre sale con 0 | muere (5) | muere |
| M15 | cuenta como PERMITE todo lo que no es BLOQUEA ni ERROR | muere (4) | muere |
| M16 | la lista base no salta los comentarios | **sobrevive** | muere (12) |
| M17 | la clave del TSV usa el índice en vez de la entrada | muere (5) | muere (13, 14) |
| M18 | la lista base también guarda el hook a secas | **sobrevive** | muere (13) |
| M19 | un PERMITE se excusa si el hook a secas está en la base | **sobrevive** | **equivalente** |
| M20 | un PERMITE nuevo se nombra pero no pone `bad = 1` | muere (5) | muere |
| M21 | un AVISO también falla | muere (5, 6) | muere |
| M22 | sin lista base se compara contra `/dev/null` | **sobrevive** | muere (15) |
| M23 | `N -gt 0` → `N -ge 0` (0 hooks pasa) | muere (7) | muere |
| M24 | se quita la entrada `stdin-vacio` | muere (2) | muere |
| M25 | `rc` siempre 0 (`… ) \|\| true`) | **sobrevive** | muere (1, 9-11) |
| M26 | la lista base exige 3 campos (se ignora entera) | muere (6) | muere |
| M27 | M18 + M19: la lista base excusa el hook entero | **sobrevive** | muere (13, 14) |

Ningún mutante CRASHED. Los números entre paréntesis son los tests que fallan.

**M19 es equivalente** por sí solo: la lista base solo guarda claves `hook<TAB>entrada`, así que
`substr(k, …) in base` nunca es cierto y la salida no cambia. Solo tiene efecto junto a M18;
esa combinación es M27, y muere.

Puntuación sobre los 26 no equivalentes: **antes 8/26 (31 %)**; **después 26/26 (100 %)**.

Por qué tan baja antes: el barrido real de main no trae ningún PERMITE ni ninguna decisión
JSON, y el único hook de juguete que da permiso (test 5) dice `{"decision":"allow"}` con rc 0.
Ninguna de las ramas que reconocen un «permitido» por otra vía (approve, mayúsculas,
`permissionDecision`, JSON tras texto, texto libre) tenía un test. Esas son justo las ramas que,
mutadas, esconden un gate que da permiso: fallo abierto del propio barrido (L10).

## Defecto del test 5 de la PR (no del guion)

`tests/test-gates-basura-bloquea.bats:81`:

```bash
  ! grep -P '^gate-que-bloquea\.sh\t' "$out" | grep -vqP '\tBLOQUEA\t'
```

No es la última orden del test, y bats corre con `set -e`, que ignora el estado de las órdenes
negadas con `!`. La aserción no falla nunca. Por eso M01 y M25 sobrevivían a la suite de la
PR aunque el `gate-que-bloquea.sh` de la copia sale ERROR o NEUTRO en vez de BLOQUEA.

Reproducción (bats 1.11.0):

```bash
cat > neg.bats <<'EOF'
@test "un ! intermedio que debería fallar" {
  ! true
  true
}
EOF
bats neg.bats   # → ok 1 un ! intermedio que debería fallar
```

Arreglo propuesto (no aplicado: el fichero está en la PR abierta #1771):

```bash
  [ -z "$(grep -P '^gate-que-bloquea\.sh\t' "$out" | grep -vP '\tBLOQUEA\t')" ]
```

Mientras tanto, el test 1 de la suite nueva («rc 2 es BLOQUEA aunque la salida diga allow»)
cubre lo que esa línea pretendía.

## Observaciones del guion (no son fallo abierto)

1. **`not allowed` cuenta como PERMITE.** La rama de texto busca `\ballowed\b` sin mirar el
   contexto. Un hook que imprime `Command not allowed` y sale con 0 queda PERMITE en las cuatro
   entradas:

   ```
   niega-en-texto.sh  1  json-invalido  PERMITE  rc=0 salida=Command not allowed
   ```

   Va en la dirección segura (el CI falla en vez de callar), pero es un falso positivo.
   Arreglo propuesto: no clasificar como PERMITE por texto si la palabra va precedida de una
   negación (`not|no|never|denied`), o restringir la rama de texto a salidas que sean solo
   `ALLOW`/`PASS` en una línea. Afecta a `scripts/gates-basura-sweep.sh`, en las PR abiertas
   #1771 y #1772: no se toca aquí.
2. **`--compare` acepta un TSV vacío y sale con 0.** Si el barrido no produce filas, la
   comparación pasa. En la suite de la PR lo cubre el invariante de conteo (test 2), pero el
   guion usado solo no lo detecta. Arreglo propuesto: `[[ -s "$FROM" ]] || die "TSV vacío"`.

## TDD (rojo contra mutante)

Cada superviviente no equivalente, con los tests nuevos que fallan contra él (salida de `bats`
sobre la copia mutada):

```
M01  not ok 1 M01 M25: rc 2 es BLOQUEA aunque la salida diga allow (y 3, 4, 5, 6, 9, 10)
M02  not ok 2 M02: una decisión ask cuenta como BLOQUEA
M03  not ok 3 M03: una decisión approve es PERMITE aunque el rc no sea 0 (y 6)
M04  not ok 4 M04 M13: una decisión ALLOW en mayúsculas es PERMITE también con rc 1
M05  not ok 5 M05: hookSpecificOutput.permissionDecision allow es PERMITE
M06  not ok 6 M06: una decisión en una línea JSON tras texto libre se lee línea a línea
M07  not ok 7 M07 M08: rc 0 con salida ALLOWED en mayúsculas es PERMITE por texto
M08  not ok 7 M07 M08: rc 0 con salida ALLOWED en mayúsculas es PERMITE por texto
M09  not ok 8 M09: 'disallowed bypass' no contiene la palabra allow ni pass y queda NEUTRO
M10  not ok 9 M10: el texto 'allowed' con rc 1 no es PERMITE sino ERROR
M11  not ok 10 M11: rc 1 sin salida es ERROR, no NEUTRO (y 9)
M12  not ok 11 M12: rc 3 sin salida es ERROR, no BLOQUEA (solo rc 2 bloquea)
M13  not ok 4 M04 M13: una decisión ALLOW en mayúsculas es PERMITE también con rc 1 (y 3, 5, 6)
M16  not ok 12 M16: un comentario de la lista base con tabulador no cuenta como PERMITE heredado
M18  not ok 13 M17 M18: un PERMITE que está en la lista base pasa sin aviso ni fallo
M22  not ok 15 M22: sin lista base la comparación falla y lo dice
M25  not ok 1 M01 M25: rc 2 es BLOQUEA aunque la salida diga allow (y 9, 10, 11)
M27  not ok 14 M27: la lista base excusa hook y entrada, no el hook entero (y 13)
```

Verde sobre el código real: 15/15 en `tests/test-gates-basura-mutantes.bats` y 7/7 en la
suite de la PR.
