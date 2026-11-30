# Restos de los barridos de seguridad del 27-11: inventario y estado

Rama `agent/fix-20261128-barridos-restos`, derivada de `agent/fix-20261128-barridos-pendientes`.
Contrastado con `origin/main` en `262ea1cac` (2026-11-28). Fuentes: los cuatro informes de esta
carpeta del 27-11 (aritmética, interpolación, Python, TS) y la marca de barridos-junta.

Leyenda: **arreglado** (test en rojo en un commit propio y arreglo en verde en el siguiente) ·
**ya en main** (lo arregló otra rama; se cita la prueba) · **refutado** (con la prueba) ·
**parche** (ruta protegida; parche y test en `~/.savia/intensivo/parches/`) · **pendiente** (con motivo).

## Por orden de severidad

| # | Hallazgo | Ruta | Estado | Prueba |
|---|---|---|---|---|
| 1 | Cadena de revisiones: veredicto falseable con `printf` (HOLD→APPROVE) | `scripts/merge-sprint.sh:108` | ya en main | S-MS1: `parse_verdict` con lista blanca ASCII y línea con `json.dumps`; `tests/test-merge-sprint-review-register-injection.bats` |
| 2 | JWT: `key_prefix` con SQL firma un token con la clave activa de otra persona; `--scope` con comillas firma `scope:admin`; `--ttl` aritmético ejecuta órdenes; `name` rompe el INSERT | `scripts/jwt-mint.sh` | arreglado | `5b4cc0749` (rojo, 6/7) → `a91c0c61b` (7/7 + 25 de la suite SE-036) |
| 3 | PAT en argv (`ps`, `/proc/*/cmdline`) | `scripts/credential-proxy.sh:94` | arreglado | `aa9db4262` (rojo) → `49baa6f2c` |
| 4 | Filtro jq interpolado saca el PAT (`$ENV.AZURE_DEVOPS_EXT_PAT`) | `scripts/azdevops-queries.sh:241` | arreglado | `ca76b77d0` (rojo, 3/3) → `6d2e8c412` (43/43) |
| 5 | Python con `'$v'`: la confianza del clasificador ejecuta código; `.action` falseable; confianza no numérica deja pasar | `scripts/sovereignty-decide.sh:34-37,61,65` | arreglado | `b50fa5fb6` (rojo, 5/7) → `96e1de152` (7/7; 113 de las suites del escudo) |
| 6 | `sed "\|$ref|d"` con enlaces de MEMORY.md: `a|e orden;#` ejecuta y `.*` vacía el índice | `scripts/knowledge-lint.sh:51` | arreglado | `f296841b8` (rojo, 2/3) → `053ebaeb8` (22/22) |
| 7 | `sed` con `fetched:`: `0|;e orden;#` ejecuta; `awk -v` altera claims con `\` | `scripts/sdd-research-lane.sh:76` | arreglado | `2f9ae92b8` (rojo, 2/3) → `467c067d2` (3/3 + 42/42) |
| 8 | Salida cargada con `source` sin entrecomillar: `SAVIA_MODEL='x;orden'` ejecuta | `scripts/model-capability-resolver.sh` | arreglado | `d600f925a` (rojo, 2/3) → `061d9ec81` (25/25 + 3 unittest) |
| 8b | `sed` con el modelo en la l.57 | `scripts/model-capability-resolver.sh:57` | refutado | solo se alcanza si `grep -Fqx "  ${MODEL_ID}:"` casa con una línea del YAML; un id hostil no es una línea del YAML |
| 9 | `ttl_hours`/`max_merges` de la política y `expires_epoch`/`max_merges` de `grant.json` en `$(( ))`/`(( ))` | `scripts/merge-sprint.sh:340,678,717-718` | parche | `c-barridos-restos-merge-sprint.patch` con `tests/test-merge-sprint-numeric-grant.bats`: 4 de 5 en rojo sin parche (`HOME[$(touch …)]` ejecuta), 5/5 con él |
| 9b | `pr_tier` en `(( t <= tier ))` | `scripts/merge-sprint.sh:1201` | refutado | `run` exige que `scripts/risk-tier.py` coincida con `classifier_blob` del manifiesto (l.1145), así que la salida es código propio fijado |
| 10 | G3 falla abierto y Python con `'$v'` | `scripts/pre-tribunal-gates.sh:131-136` | ya en main | valores por argv y salida 0/3/4 fail-closed |
| 11 | `--run-id ../x` y listas en JSON con printf | `scripts/agent-surface-guard.sh:64,94` | ya en main | `_check_run_id` y `json.dumps` |
| 12 | `credential.helper` con ruta absoluta | `scripts/savia-bridge.py:3632` | ya en main | lista cerrada `_SAFE_CREDENTIALS` |
| 13 | Log de auditoría del escudo falseable (`file` al final del JSON) | `.claude/hooks/data-sovereignty-gate.sh:143,236,248` | pendiente | ruta `.claude/hooks/` (va por parche); sin tiempo en esta ronda |
| 14 | Log de mind-virus falseable | `.claude/hooks/mind-virus-write-gate.sh:83` | pendiente | ídem |
| 15 | JSON de SessionStart con nombre de rama | `.claude/hooks/session-init.sh:468` | pendiente | ídem |
| 16 | JSON con printf en la decisión del hook de agente | `scripts/agent-hook-runner.sh:166,170` | pendiente | no está cableado por defecto (informe del 27-11) |
| 17 | `gate_id` pisa `outcome` y `.seq` aritmético | `scripts/audit-receipts.sh:38,68` | pendiente | sin tiempo |
| 18 | jq con claves de plantilla interpoladas | `scripts/audit-mcp-templates.sh:58,63,69`, `scripts/code-twin-lint.sh:110` | pendiente | sin tiempo; impacto: lint engañado |
| 19 | sed con campos de PBI y de orquestación | `scripts/backlog-pbi-crud.sh`, `scripts/orchestration-protocol.sh:178,210` | pendiente | sin tiempo |
| 20 | Logs de baja importancia, sed con texto de la persona o rutas, JSON con escape parcial, CLI aritmética por lotes | ver tablas del informe de interpolación y aritmética | pendiente | gravedad baja; lote propio |
| 21 | `--scope` de `jwt-mint mint` sube el alcance aunque el comentario dice «downscoping only» | `scripts/jwt-mint.sh` | pendiente (nuevo) | no hay semántica de alcances escrita para decidir qué es un subconjunto; necesita decisión |

## Límites

- `shellcheck` no está instalado: no se ha pasado.
- /tmp (tmpfs con cuota) se llenó dos veces durante la ronda por trabajos de otros workers; los tests se
  ejecutaron con `TMPDIR` en disco.
