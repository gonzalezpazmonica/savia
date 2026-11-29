# Mutación: lo que cambió #1701 en jwt-mint y el drenaje L5 de esta rama

> Fecha: 2026-11-29 · Rama: `agent/fix-20261129-jwt-mint-json-mutacion` · Base: `origin/main` (c1ee55877)
> Alcance A: las líneas que cambió #1701 en `scripts/jwt-mint.sh` (`git show 98e7a217c -- scripts/jwt-mint.sh`).
> Alcance B: las líneas de esta rama (`scripts/jwt-mint.sh` y `scripts/enterprise/jwt-mint.sh`).
> Suite nueva: `tests/test-jwt-mint-json-claims.bats` (33 tests; 38 tras la revisión r1). Pieza de autoridad: es la mitad
> Claude del TDD cruzado; falta la mitad Codex.

## Método

Cada mutante es un reemplazo literal único en una copia de la rama fuera del repo. El arnés
(`docs/evidence/mutacion/pr1701-jwt-mint-arnes.py`, con la lista literal de reemplazos) cambia la
línea, pasa las suites existentes, pasa la suite nueva y restaura la línea. Muere si falla al menos
un test. Para repetirlo desde la raíz del repo:

```bash
d="$(mktemp -d)"; git archive HEAD scripts tests docs | tar -x -C "$d"
python3 docs/evidence/mutacion/pr1701-jwt-mint-arnes.py "$d"          # todos
python3 docs/evidence/mutacion/pr1701-jwt-mint-arnes.py "$d" B6 A21   # solo esos
```

Suites existentes: `tests/test-jwt-mint-injection.bats` (la de #1701), `tests/test-spec-se-036-jwt-mint.bats`
y `tests/structure/test-jwt-mint-primitive.bats`.

## Línea base (código real de la rama, todo en verde)

| Suite | Tests |
|---|---|
| tests/test-jwt-mint-injection.bats | 7 |
| tests/test-spec-se-036-jwt-mint.bats | 25 |
| tests/structure/test-jwt-mint-primitive.bats | 36 |
| **tests/test-jwt-mint-json-claims.bats (nueva)** | 33 |

Contra `origin/main` la suite nueva da 9 de 33 en rojo: los seis de claims de enterprise con `"` o `\`
en agente, sesión, tenant o scope (1–5, 8), enterprise sin parar si jq falla (32) y `list --json` con la
tabla vacía o con sqlite fallando a medias (12, 33). En la rama, 33/33. Los otros 24 pasan en main
porque cubren lo que ya arregló #1701 o son los que matan mutantes.

## Mutantes

`J` = `scripts/jwt-mint.sh`, `E` = `scripts/enterprise/jwt-mint.sh`.

| Id | F | Mutación | Suites existentes | Con la suite nueva | Test que lo mata |
|---|---|---|---|---|---|
| A1 | J | `_json_err` vuelve a `printf '{…"%s"}'` | **sobrevive** | muere | estado de la clave con comillas da un error JSON válido |
| A2 | J | `_sql_q` sin duplicar `'` | muere | muere | (existente) + scope con comilla simple intacto en la auditoría |
| A3 | J | regex de prefijo sin `^` | **sobrevive** | muere | key_prefix con SQL que empieza o acaba en 8 hex no firma con otra clave |
| A4 | J | regex de prefijo sin `$` | **sobrevive** | muere | ídem |
| A5 | J | prefijo `{1,8}` | **sobrevive** | muere | prefijo corto o en mayúsculas falla por formato, no por no encontrado |
| A6 | J | prefijo admite `A-F` | **sobrevive** | muere | ídem |
| A7 | J | regex de scope sin `^` | **sobrevive** | muere | `--scope` con comillas o barra se rechaza sin token ni auditoría |
| A8 | J | regex de scope sin `$` | **sobrevive** | muere | ídem |
| A9 | J | scope admite `"` | muere | muere | (existente) |
| A10 | J | scope hasta 129 | **sobrevive** | muere | caracteres permitidos de `--scope` pasan intactos (límite 128) |
| A11 | J | scope admite `\|` y espacio | muere | muere | (existente) |
| A12 | J | ttl admite `0` inicial | muere | muere | (existente) |
| A13 | J | ttl sin tope de 7 cifras | **sobrevive** | muere | `--ttl` acotado a 1..9999999 sin cero inicial |
| A14 | J | regex de ttl sin `$` | **sobrevive** | muere | ídem |
| A15 | J | regex de ttl sin `^` | muere | muere | (existente) |
| A16 | J | `create` sin validar scope | **sobrevive** | muere | errores con comillas salen como JSON válido |
| A17 | J | `create` mete `name` sin `_sql_q` | muere | sobrevive | (existente: `--name` con comilla simple se guarda literal) |
| A18 | J | `create` sin `\|\| _json_err` tras el INSERT | **sobrevive** | muere | si la base no admite el INSERT, falla sin entregar la clave |
| A19 | J | `create --json` vuelve a `printf` | muere | muere | (existente) |
| A20 | J | `revoke` sin validar prefijo | **sobrevive** | muere | key_prefix con SQL no revoca otras claves |
| A21 | J | `revoke --json` vuelve a `printf` | sobrevive | sobrevive | **equivalente** (abajo) |
| A22 | J | `mint` sin validar prefijo | muere | muere | (existente) + key_prefix con SQL que empieza o acaba en 8 hex |
| A23 | J | `mint` sin validar ttl | muere | muere | (existente) |
| A24 | J | `mint` sin validar `--scope` | **sobrevive** | muere | `--scope` con comillas o barra se rechaza |
| A25 | J | `mint` valida solo si `--scope` vacío | muere | muere | (existente) |
| A26 | J | payload vuelve a `printf` | **sobrevive** | muere | scope guardado con comillas se firma intacto, sin claims añadidos |
| A27 | J | sin `\|\| _json_err` si jq falla | **sobrevive** | muere | si jq no puede montar el payload, no firma ni audita |
| A28 | J | auditoría sin `_sql_q` | **sobrevive** | muere | scope con comilla simple llega intacto a la auditoría |
| A29 | J | `mint --json` vuelve a `printf` | **sobrevive** | muere | scope guardado con comillas se firma intacto |
| A30 | J | `_sql_q` escapa con `\'` | muere | muere | (existente) |
| B1 | J | `list --json` vuelve a `printf` | **sobrevive** | muere | `list --json` con la tabla vacía emite `data []` |
| B2 | J | sin `${rows:-[]}` | **sobrevive** | muere | ídem |
| B3 | J | sin `\|\| rows=""` | **sobrevive** | muere | sqlite que falla a medias no deja JSON roto |
| B4 | E | `agent_id` sin `"` (como en main) | **sobrevive** | muere | `--agent-id` con comillas y barra vuelve intacto |
| B5 | E | `session_id` sin `"` | **sobrevive** | muere | `--session-id` con comillas y barra vuelve intacto |
| B6 | E | scope sin repartir por saltos | **sobrevive** | muere | el scope firmado es el mismo reparto que se comprueba en SQL |
| B7 | E | scope sin recortar espacios | **sobrevive** | muere | ídem |
| B8 | E | recorte solo por la izquierda | **sobrevive** | muere | ídem |
| B9 | E | scope sin quitar vacíos | **sobrevive** | muere | ídem |
| B10 | E | `iat` como cadena | **sobrevive** | muere | `SAVIA_AGENT_ID` con barra final no rompe el JSON (compara el payload) |
| B11 | E | orden de claves cambiado | **sobrevive** | muere | token de referencia con valores normales no cambia |
| B12 | E | sin `exit 9` si jq falla | **sobrevive** | muere | si jq no puede montar el payload, no firma ni registra |
| B13 | E | `tenant_id` sin `"` | **sobrevive** | muere | tenant_id devuelto por la base con comillas vuelve intacto |
| B14 | E | `exp` desplazado | **sobrevive** | muere | ídem al B10 |
| B15 | E | scope repartido por `;` | **sobrevive** | muere | `--scope` con barra final no convierte el array en claims propios |
| U1 | E | rechazo no UTF-8 sin `exit` | **sobrevive** | muere | `--agent-id`, `--session-id` o `--scope` con bytes no UTF-8 se rechazan |
| U2 | E | `_utf8_ok` siempre cierto | **sobrevive** | muere | ídem + `SAVIA_AGENT_ID` no UTF-8 se rechaza |
| U3 | E | sin comprobar `--scope` | **sobrevive** | muere | ídem |
| U4 | E | sin comprobar `--session-id` | **sobrevive** | muere | ídem |
| U5 | E | rechazo con `exit 0` | **sobrevive** | muere | ídem |
| U6 | E | sin la `x` que guarda el salto final | **sobrevive** | muere | `--agent-id` con salto de línea final no se toma por no UTF-8 |
| J1 | E | sin comprobar que hay `jq` | **sobrevive** | muere | sin jq sale con 5 y lo dice |
| J2 | E | sin jq sale con 0 | **sobrevive** | muere | ídem |

**Puntuación: antes 11/45 (24 %), después 44/45; 44/44 no equivalentes (100 %).**
A17 lo mata solo la suite existente de #1701; cuenta como muerto. Con los ocho mutantes de la
revisión r1 (U1–U6, J1–J2): 52/53, 52/52 no equivalentes. Tabla entera reejecutada con el arnés
sobre una copia de la rama tras la r1: mismos resultados que arriba fila a fila.

### Equivalente justificado

- **A21** — `revoke --json` con `printf '{…"%s"…}'` en vez de `jq`. Antes de llegar ahí, `_valid_prefix`
  exige `^[0-9a-f]{8}$` (A20 y A3–A6 prueban que esa validación está y es exacta), así que el único
  dato es de 8 hex: sin comillas, barras ni controles. `printf` y `jq -nc` emiten los mismos bytes,
  salto de línea final incluido. No hay entrada que los distinga. Se mantiene `jq` por la regla L5.

## Bytes no UTF-8 en enterprise (revisión r1)

`jq --arg` cambia los bytes UTF-8 inválidos por U+FFFD (`jq -nc --arg a $'x\xffy'` da
`"x\357\277\275y"`). Un `--agent-id`, `--session-id` o `--scope` así quedaba en el token distinto
de lo que se manda a la base. En main el JSON ya era inválido en ese caso: no era regresión, pero sí
divergencia entre token y auditoría. Ahora `scripts/enterprise/jwt-mint.sh` rechaza esa entrada con
salida 2 antes de verificar la clave, y comprueba `jq` en el pre-flight (salida 5) para que su
ausencia no se lea como dato no UTF-8. `tenant_id` lo devuelve Postgres, que ya valida la codificación.

## Firma y formato para valores normales

Dos tests (9 y 22) comparan un token de referencia con reloj (`date +%s` = 1700000000) y clave fijos:
cabecera, payload exacto y SHA-256 del token, uno por cada script. Pasan sobre main y sobre la rama:
para valores normales el token es idéntico byte a byte.

## Lint L4/L5

Con `scripts/lint-dato-en-filtro.sh` de `origin/agent/test-20261129-lint-dato-en-filtro` y lista vacía:
main da 3 entradas L5-printf (`enterprise/jwt-mint.sh:173` payload, `jwt-mint.sh:58` `_json_ok`,
`jwt-mint.sh:162` `list`); la rama, 0. Con la lista base sin editar, sus 8 entradas de jwt-mint
(7 de `jwt-mint.sh` y 1 de `enterprise/jwt-mint.sh`) salen como «ya no casa»: sobran y hay que
retirarlas cuando la lista base llegue a main.

## Fuera de alcance

- `--scope` en `mint` sustituye al guardado sin comprobar que sea un subconjunto. Qué es un alcance
  (y qué es reducirlo) lo decide la operadora; aquí no se toca.
- `cmd_init` sigue con un `printf` de JSON literal sin datos: no es L5.
