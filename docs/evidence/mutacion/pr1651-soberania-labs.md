# Auditoría de mutación — PR #1651 (excepción de destino Labs/cúpulas en el gate de soberanía)

Fecha: 2026-12-01. Objeto: `.claude/hooks/data-sovereignty-gate.sh` en `origin/main`
(5c0dccea0), con alcance en las 11 líneas que añadió 4c0291956: el bloque que, tras la
decisión del clasificador, permite con aviso un `confidential_high_confidence` cuando el
destino es protegido (`is_protected_tier_dest`) y no es N1.
Suite base: `tests/test-data-sovereignty-labs-dest.bats` (14) y
`tests/test-data-sovereignty-labs-dest-n1.bats` (3); 17 tests, verde.
Suite nueva: `tests/test-soberania-labs-mutantes.bats` (5 tests, verde).

Método: 21 mutantes dirigidos, cada uno una sustitución de texto única aplicada a una copia
del hook bajo `~/.cache/quema-tmp/mut-1651-soberania-labs/copias/<id>/` con `scripts/`,
`config/` y las suites copiadas. Cada copia corre con `HOME` y `TMPDIR` propios. El
clasificador se dobla (etiqueta y confianza fijas); `sovereignty-decide.sh` y la política
son los reales. El código de producción no se ha tocado.

## Resultado

| Mutante | Qué rompe | Suite base | Base + nueva |
|---|---|---|---|
| M01 | quitar `is_protected_tier_dest` (todo destino no N1 queda exento) | muere (4, 8) | muere |
| M02 | quitar `IS_N1_DEST != true` (la exención alcanza N1) | muere (15, 16) | muere |
| M03 | quitar `REASON == confidential_high_confidence` (cualquier BLOCK exento) | **sobrevive** | muere (18, 19) |
| M04 | quitar `ACTION == BLOCK` | sobrevive | EQUIVALENTE |
| M05 | invertir `IS_N1_DEST != true` → `== true` | muere | muere |
| M06 | negar `is_protected_tier_dest` | muere | muere |
| M07 | `&& is_protected_tier_dest` → `\|\|` (fallo abierto) | muere | muere |
| M08 | la exención sale con 2 (bloquea) | muere (1, 2, 17) | muere |
| M09 | la exención no sale y cae al `case` (bloquea) | muere (1, 2, 17) | muere |
| M10 | `REASON` por patrón `*confiden*` (absorbe `invalid_confidence`) | **sobrevive** | muere (18, 19) |
| M11 | razón de auditoría `classifier_warn` (indistinguible de un WARN normal) | **sobrevive** | muere (22) |
| M12 | sin campo `dest:"protected"` en el registro | **sobrevive** | muere (22) |
| M13 | registro de auditoría a `/dev/null` | muere (1, 2) | muere |
| M14 | decidir con `FILE_PATH` crudo en vez de `NORM_PATH` | **sobrevive** | muere (20, 21) |
| M15 | aviso a `/dev/null` en vez de stderr | muere (17) | muere |
| M16 | condición `ACTION == WARN` (la exención nunca se aplica) | muere | muere |
| M17 | `IS_N1_DEST != true` → `DEST != n1` | sobrevive | EQUIVALENTE |
| M18 | veredicto de auditoría `ALLOW` en vez de `WARN` | **sobrevive** | muere (22) |
| M19 | `REASON != hard_block_deterministic` (exime `invalid_confidence`) | **sobrevive** | muere (18, 19) |
| M20 | `ts` vacío en el registro | muere (1, 2) | muere |
| M21 | `IS_N1_DEST != false` (condición siempre falsa salvo N1) | muere | muere |

Numeración de la columna «Base + nueva»: 1-17 suite base, 18-22 suite nueva. Ningún
CRASHED; todas las copias pasan `bash -n`.

Puntuación (sin equivalentes): antes 12/19 (63 %); después 19/19 (100 %).
En bruto: antes 12/21; después 19/21 con 2 equivalentes.

Equivalentes:
- M04: `sovereignty-decide.sh` solo emite `reason=confidential_high_confidence` junto a
  `action=BLOCK` (líneas 84-85). Sin `ACTION == BLOCK` la condición es la misma mientras
  decide no cambie.
- M17: `DEST` se asigna desde `IS_N1_DEST` en la línea 214, justo antes; las dos
  expresiones son siempre iguales.

## TDD (rojo contra mutante)

Salida de `bats tests/test-soberania-labs-mutantes.bats` sobre cada copia mutada:

```
M03  not ok 1 M03/M10/M19 invalid: confianza no numérica bloquea también en cúpula SaviaLabs
     not ok 2 M03/M10/M19 invalid: confianza no numérica bloquea también en labs de un worktree
M10  not ok 1 (ídem)   not ok 2 (ídem)
M19  not ok 1 (ídem)   not ok 2 (ídem)
M14  not ok 3 M14 traversal: vaults/../ que sale a un destino no protegido se decide por la ruta normalizada
     not ok 4 M14 traversal: labs/../../ que sale a la raíz no protegida sigue bloqueando
M11  not ok 5 M11/M12/M18: la excepción deja un registro WARN propio, distinto de un permiso normal
M12  not ok 5 (ídem)
M18  not ok 5 (ídem)
```

Contra el worktree (código real) los 5 pasan, y las 22 pruebas de las tres suites también.

M03, M10 y M19 son los graves: convierten en permiso una confianza no numérica, que
`sovereignty-decide.sh` bloquea a propósito (`invalid_confidence`, fail-closed). La suite
base no los veía porque su doble del clasificador siempre devuelve 0,99.

## Defecto real: la excepción se decide por la forma de la ruta, no por dónde cae el fichero

No se arregla aquí: `.claude/hooks/data-sovereignty-gate.sh` está en las PR abiertas
#1672, #1695 y #1698.

`is_protected_tier_dest` acepta cualquier ruta con un segmento `labs/` o `vaults/`
(`*/labs/*|labs/*|*/vaults/*|vaults/*`) sobre `os.path.normpath`, que no resuelve enlaces
ni rutas relativas. La lista N1 (`IS_N1_DEST`) es una lista de prefijos y no cubre todo el
repo público (por ejemplo `.claude/skills/`, `.claude/agents/`, `.claude/commands/` ni la
raíz). Con un CONFIDENTIAL de confianza 0,99, sobre el hook real:

| Ruta | Resultado | Debería |
|---|---|---|
| `/x/savia-labs/a.md`, `/x/labsX/a.md`, `/x/vaults-public/a.md` (hermanos con prefijo) | bloquea | bloquea |
| `/x/vaults/../savia/foo.md` (`..`) | bloquea | bloquea |
| `/x/savia/Labs/a.md`, `/x/VAULTS/a.md` (mayúsculas) | bloquea | bloquea |
| `labs/a.md`, `docs/../labs/a.md` (relativa al workspace) | **permite** | bloquea |
| `/x/savia/labs/a.md` (raíz del repo público) | **permite** | bloquea |
| `/x/savia/.claude/skills/labs/SKILL.md` | **permite** | bloquea |
| `//x//savia//labs/a.md` | **permite** | bloquea |
| `<repo>/labs/a.md` con `labs -> docs` (enlace simbólico) | **permite** | bloquea |
| `<dir>/vaults/pub/foo.md` con `pub -> <repo público>` | **permite** | bloquea |
| `/x/savia/foo.md` con `tool_name` que contiene `vault` | **permite** | bloquea |

La última fila no es alcanzable hoy desde Claude Code: el hook está registrado con
`matcher: Edit|Write`, así que `tool_name` nunca contiene `vault`. Las demás sí: una
escritura `Write` a `<repo público>/labs/notas.md` o a un enlace simbólico con nombre
`labs`/`vaults` pasa con aviso un contenido que el mismo hook bloquea en
`<repo público>/notas.md`. Los hermanos con prefijo, el `..` y las mayúsculas no abren
la excepción.

Reproducción (copia aislada, `HOME` y `TMPDIR` propios; mismo `setup` que la suite base):

```bash
jq -nc --arg p /x/savia/labs/a.md --arg c "$CONTENT" \
  '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' | bash .claude/hooks/data-sovereignty-gate.sh
# exit 0
# WARNING [Savia Shield]: confidential (conf 0.99) en /x/savia/labs/a.md (destino protegido, permitido)

mkdir -p "$R/docs"; ln -s "$R/docs" "$R/labs"
# misma orden con file_path "$R/labs/a.md" → exit 0, «destino protegido, permitido»
```

Arreglo propuesto (para quien lleve las PR abiertas del hook):

1. Para la exención, resolver la ruta con `os.path.realpath` (resuelve enlaces, `..` y
   relativas contra el directorio actual) y aplicar el patrón solo a la ruta resuelta y
   absoluta, sin las variantes relativas `labs/*` y `vaults/*`.
2. Exigir además que la ruta resuelta quede fuera de `realpath "$PROJECT_DIR"` (el repo
   público): `[[ "$REAL" != "$REAL_PROJECT"/* ]]`.
3. No usar la rama de `TOOL_NAME *vault*` para esta exención (sí puede quedar para el
   relajo de nombres propios del demonio, que es anterior).

Tests que deberían acompañar el arreglo (rojos hoy, no se guardan con skip): las seis
filas «permite» de la tabla, más los casos de la suite base, que siguen verdes con el
arreglo porque Labs y cúpulas viven fuera del repo público.

Hallazgo menor, anterior a #1651 y repetido en la línea nueva: el registro de auditoría se
arma con `printf` sin escapar `FILE_PATH`, `LABEL` ni `CONF`; una ruta con comillas rompe
la línea JSONL. `block_fallback` y la rama WARN tienen el mismo patrón.
