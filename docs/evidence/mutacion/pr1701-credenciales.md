# Mutación sobre main: credenciales y decisión de soberanía de #1701

> Fecha: 2026-11-29 · Rama: `agent/test-20261129-mut-1701-credenciales` · Base: `origin/main` (c1ee55877)
> Alcance: solo las líneas que cambió la PR #1701 (`git show 98e7a217c`) en `scripts/credential-proxy.sh`
> y `scripts/sovereignty-decide.sh`. `jwt-mint.sh` lo audita otro trabajo.
> Suite nueva: `tests/test-pr1701-credenciales-mutantes.bats` (17 tests). Ni los guiones ni las suites de #1701 se tocan.
> Pieza de autoridad (credenciales y soberanía): TDD cruzado. Este informe es la mitad Claude; **falta la mitad Codex**.

## Método

Probé cada mutante en una copia de main fuera del repo, con un arnés que hace un reemplazo literal único,
pasa las suites de #1701 (`test-credential-proxy-argv.bats` y `test-sovereignty-decide-injection.bats`),
luego la suite nueva, y deja la línea como estaba. Un mutante cuenta como muerto si falla al menos un test.

## Tests de #1701 contra el padre (98e7a217c^), L15

| Suite | Contra el padre | Contra main |
|---|---|---|
| test-credential-proxy-argv.bats | 0/5 pasan | 5/5 |
| test-sovereignty-decide-injection.bats | 2/7 pasan (los dos positivos) | 7/7 |

Los dos que pasan contra el padre son los controles positivos («0.95 sigue siendo BLOCK» y «0.75 es WARN»).
Que pasen con el código viejo es lo esperado: protegen contra la regresión, no contra la vulnerabilidad.

Hay **dos tests que no discriminan aunque fallen contra el padre** (L15): en bats, un `! grep …` que no está
en la última línea del test no hace fallar el test, porque `set -e` no actúa sobre órdenes negadas.

- `test-credential-proxy-argv.bats`, test 3 («git-clone: el PAT no va en el argv de git ni en la URL»):
  `! grep -qF "$PAT" git.argv` no comprueba nada. Contra el padre falla solo por la última línea
  (el helper no entrega el PAT). El mutante C9 (PAT de vuelta en la URL de `clone`) sobrevive.
- `test-credential-proxy-argv.bats`, test 4 («ni el PAT ni su base64 van en el argv de curl»): solo cuenta la
  última línea, que busca el base64 del PAT **sin** `:` delante, una cadena que el código nunca genera.
  El mutante C10 (cabecera de vuelta en el argv de curl) sobrevive a este test: lo mata el test 5 por otra vía.

La suite nueva cubre esas dos comprobaciones con `run grep -c … ; [ "$output" = 0 ]` (tests 3 y 4).

## Mutantes

| Id | Fichero | Mutación | Suites de #1701 | Con la suite nueva | Test que lo mata o motivo |
|---|---|---|---|---|---|
| C1 | credential-proxy.sh | push: PAT interpolado de nuevo en el helper (argv) | muere | muere | (existente 1) |
| C2 | credential-proxy.sh | push: sin `export CP_GIT_PAT` | muere | muere | (existente 2) |
| C3 | credential-proxy.sh | push: sin `-c credential.helper=` que vacía la lista | **sobrevive** | muere | 1: el PAT no llega al helper `store` de la persona |
| C4 | credential-proxy.sh | helper sin `test "$1" = get \|\| return 0` | sobrevive | sobrevive | **equivalente**: git ignora la salida del helper en `store` y `erase` (gitcredentials), así que responder también ahí no cambia nada observable ni filtra el PAT |
| C5 | credential-proxy.sh | helper devuelve contraseña vacía | muere | muere | (existentes 2 y 3) |
| C6 | credential-proxy.sh | clone: sin `export CP_GIT_PAT` | muere | muere | (existente 3, última línea) |
| C7 | credential-proxy.sh | clone: sin vaciar la lista de helpers | **sobrevive** | muere | 2: el PAT no llega al helper `store` de la persona |
| C8 | credential-proxy.sh | clone: sin `--` antes de la URL | **sobrevive** | muere | 5: git real, `--upload-pack=touch …` como URL no ejecuta |
| C9 | credential-proxy.sh | clone: PAT de vuelta en la URL | **sobrevive** (L15) | muere | 3: el PAT no aparece en el argv de git |
| C10 | credential-proxy.sh | curl: cabecera `Authorization` de vuelta en argv | muere (solo test 5) | muere | 4: ni PAT ni `base64(':PAT')` en el argv de curl |
| C11 | credential-proxy.sh | curl: base64 sin `:` delante | muere | muere | (existente 5) + 7 |
| C12 | credential-proxy.sh | curl: sin `tr -d '\n'` (base64 partido con PAT largo) | **sobrevive** | muere | 7: curl real y servidor local con un PAT de 84 caracteres (formato nuevo de Azure DevOps) |
| C13 | credential-proxy.sh | curl: cabecera sin comillas en el config | **sobrevive** | muere | 7: curl real corta el valor en el primer espacio |
| C14 | credential-proxy.sh | curl: sin `--` antes del endpoint | **sobrevive** | muere | 6: endpoint `-o…` queda tras `--` |
| C15 | credential-proxy.sh | curl: sin `--config -` | muere | muere | (existente 5) + 7 |
| S1 | sovereignty-decide.sh | `--dest` sin validación | muere | muere | (existente 7) |
| S2 | sovereignty-decide.sh | `--dest` inválido con rc 0 en vez de 2 | muere | muere | (existente 7) |
| S3 | sovereignty-decide.sh | ruta de la política interpolada en Python | **sobrevive** | muere | 8: `CLAUDE_PROJECT_DIR` con comillas no ejecuta y la política se lee |
| S4 | sovereignty-decide.sh | `$DEST` interpolado en el filtro jq | sobrevive | sobrevive | **equivalente** mientras viva la validación de S1: `DEST` solo puede ser `n1` o `n4`, y `.destinations.n1` es igual que `.destinations["n1"]`. El mutante que quita la validación (S1) muere |
| S5 | sovereignty-decide.sh | `num_ge` sin comprobar finitud | **sobrevive** | muere | 10: confianza `nan` da BLOCK `invalid_confidence` (el mutante da ALLOW) |
| S6 | sovereignty-decide.sh | `num_ge`: no numérico devuelve 1 | muere | muere | (existentes 2 y 4) + 12, 13 |
| S7 | sovereignty-decide.sh | `num_ge`: rc desconocido devuelve 1 | muere | muere | (existentes) + 11: python3 roto falla cerrado |
| S8 | sovereignty-decide.sh | `num_ge`: frontera `rc < 1` | muere | muere | (existente 6) + 9 |
| S9 | sovereignty-decide.sh | `num_ge` devuelve 0 | muere | muere | (existente 6) + 9, 10, 12, 13 |
| S10 | sovereignty-decide.sh | sin rama `rc == 2` tras el umbral de bloqueo | **sobrevive** | muere | 12: `confidential_block_below` no numérico con `warn_above` válido |
| S11 | sovereignty-decide.sh | sin rama `rc == 2` tras el umbral de aviso | **sobrevive** | muere | 13: `warn_above` no numérico no acaba en ALLOW |
| S12 | sovereignty-decide.sh | condición de bloqueo invertida | muere | muere | (existentes 5 y 6) |
| S13 | sovereignty-decide.sh | condición de aviso invertida | muere | muere | (existente 6) + 9 |
| S14 | sovereignty-decide.sh | `rc == 2` del bloqueo da ALLOW | muere | muere | (existentes 2 y 4) |
| S15 | sovereignty-decide.sh | `rc == 2` del aviso da ALLOW | **sobrevive** | muere | 13 |
| S16 | sovereignty-decide.sh | `grep -q` (regex) en vez de `-qF` | **sobrevive** | muere | 14: la regla `a.b` no casa con `axb` |
| S17 | sovereignty-decide.sh | `grep -qF` sin `--` | **sobrevive** | muere | 15: la regla `-x` bloquea en vez de romper grep (fallo abierto) |
| S18 | sovereignty-decide.sh | salida: `confidence` como cadena | **sobrevive** | muere | 16: `confidence` es número (`jq -r` imprimía igual 0.95) |
| S19 | sovereignty-decide.sh | salida: `hard_block` como cadena | **sobrevive** | muere | 16: `hard_block` es booleano |
| S20 | sovereignty-decide.sh | fallo de jq en la salida con rc 0 | **sobrevive** | muere | 17: jq roto en `-nc` da BLOCK y rc 1 |
| S21 | sovereignty-decide.sh | sin fallback cuando jq falla | **sobrevive** | muere | 17 |
| S22 | sovereignty-decide.sh | salida con `printf` (código del padre) | muere | muere | (existentes 2, 3 y 4) + 17 |
| S23 | sovereignty-decide.sh | `num_ge` con `>` en vez de `>=` | **sobrevive** | muere | 9: confianza 0.90 bloquea y 0.70 avisa en n1 |

**Puntuación sobre los 36 no equivalentes: suites de #1701, 17/36 (47 %); con la suite nueva, 36/36 (100 %).**
Hay dos equivalentes (C4 y S4), con el motivo en la tabla.

## Defectos

Ningún mutante reveló un defecto en el código de #1701: todos los supervivientes eran huecos de los tests.
No cambio código, así que no hay fragmento de CHANGELOG.

Observación fuera de alcance (línea de contexto, no la cambió #1701): `cmd_git_push` pasa
`push "$remote" "$branch"` sin `--`, de modo que un `remote` como `--receive-pack=…` se toma como opción.
No es una escalada: quien llama al proxy es el mismo usuario y puede leer el fichero del PAT, y lo mismo
ocurre con los hooks de `.git/hooks`, que heredan `CP_GIT_PAT`. La frontera del proxy es el contexto
del agente, no el sistema operativo. Queda anotado para una ronda propia.

## Reproducir

```
bats tests/test-pr1701-credenciales-mutantes.bats     # 17/17 en main
```

El arnés (`harness.py`, 38 mutantes con reemplazo literal) y su registro quedaron en la caché local
del trabajo; la tabla anterior es su salida.
