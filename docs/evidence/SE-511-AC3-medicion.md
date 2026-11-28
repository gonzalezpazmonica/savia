# SE-511 — AC-3: contexto fijo por turno medido por frontend (2026-11-28)

Commit medido: `16575017e` (origin/main). Spec: `docs/specs/SE-511-contexto-fijo-por-turno-a-la-mitad.spec.md` (D2, D3, AC-3).

## Órdenes

```bash
bash scripts/context-fixed-measure.sh --versioned                 # Claude Code, caracteres / 4
bash scripts/context-fixed-measure.sh --hooks                     # hooks, fixture de D2, 2 ejecuciones
bash scripts/context-fixed-measure.sh --versioned --entry opencode
python3 tests/evals/se511-d4/ac3_measure.py --reps 5 --model haiku --out results/tokcount-AC3-20261128.json
```

`ac3_measure.py` usa el método de D4d: `run.py::call` (claude -p sin herramientas, sin settings, sin MCP), mensaje «Hola.», 5 llamadas por texto, mediana de `tokens_in`. Tokens del proveedor de un texto = mediana con ese system prompt − mediana con el system prompt «.» (583). Todas las llamadas resolvieron a `claude-haiku-5-5`; la dispersión entre las 5 fue de 1 a 2 tokens. El texto de los hooks se captura en el mismo entorno que `--hooks` y el script comprueba que tiene los mismos 571 caracteres que da el medidor. Crudo: `tests/evals/se511-d4/results/tokcount-AC3-20261128.json`.

## Resultados

| Frontend | Texto | Caracteres | Caracteres / 4 | Proveedor (Haiku) | Car./token | Mayor de los dos | Objetivo D3 |
|---|---|---|---|---|---|---|---|
| Claude Code | `--versioned` (CLAUDE.md + 3 imports) | 13.339 | 3.334 | 6.002 | 2,22 | 6.002 | |
| Claude Code | `--hooks` (2 hooks de SessionStart con salida) | 571 | 142 | 268 | 2,13 | 268 | |
| **Claude Code** | **total AC-3** | 13.910 | **3.476** | **6.273** | 2,22 | **6.273** | ≤ 5.000: **no cumple** (+1.273) |
| OpenCode | lo que medía `--entry opencode` antes (`.opencode/CLAUDE.md` + cadena de CLAUDE.md) | 16.992 | 4.248 | 7.757 | 2,19 | 7.757 | sin gate |
| **OpenCode** | **`instructions` de `opencode.json` sin el perfil gitignored** | 60.775 | 15.195 | **26.294** | 2,31 | **26.294** | sin gate; 5,3 veces el objetivo |

`--entry opencode` corregido en esta rama da 15.452 por caracteres / 4: incluye además `docs/critical-facts.md` (258), que CLAUDE.md importa con `@`. No está comprobado si OpenCode resuelve esos `@imports`; el medidor los cuenta como cota superior.

Peso por pieza en OpenCode (caracteres / 4): `SKILLS.md` 6.739, `AGENTS.md` 4.087, `savia-core.md` 1.998, `CONSTITUCION.md` 1.290, `CLAUDE.md` 862, `knowledge-discovery-priority.md` 215. `AGENTS.md` y `SKILLS.md` son el 70 % y ninguna validación D4 los ha medido.

## Antes y después

| Frontend | Antes del recorte (A, D4d) | Hoy, caracteres / 4 | Hoy, proveedor | Objetivo |
|---|---|---|---|---|
| Claude Code | 12.104 proveedor (bloque A) | 3.476 | 6.273 | 5.000 |
| OpenCode | no medido | 15.195 (15.452 con imports) | 26.294 | 5.000 (D3 solo fija gate para Claude Code) |

## Qué no se ha medido

- **OpenCode en ejecución real.** OpenCode 1.19.6 rechaza el `opencode.json` del repo («V2 permissions are not supported by OpenCode V1»). Con `opencode2` 2.0.16, `run --standalone -m ollama/qwen2.5:3b-32k` da «Model unavailable» y sin `--standalone` se colgó hasta el timeout. No se usaron los modelos gratuitos de OpenCode Zen para no enviar el texto a un tercero sin decisión. La cifra de OpenCode es la de los ficheros que lista su configuración, contados con el tokenizador de Claude; los plugins `chat.message` de `.opencode/plugins` no están incluidos.
- El endpoint de conteo de tokens del proveedor (D2) no se usó: no hay `ANTHROPIC_API_KEY` en esta máquina. El recuento sale de `usage` de `claude -p`.

## Precio de los recortes candidatos (mismo método, 2026-11-28)

Mismo método (Haiku, 5 llamadas, mediana − vacío), sobre el total de AC-3 (`--versioned` + `--hooks`). Se vuelve a medir el texto actual y sale igual: 6.273. Cada variante quita secciones enteras del texto (`^## <título>` hasta el siguiente `## `); no se ha cambiado ningún fichero del repo. El guion y el crudo están fuera del repo, con el estado del trabajador.

| Variante | Qué se quita del contexto fijo | Caracteres | Proveedor | Ahorro | AC-3 |
|---|---|---|---|---|---|
| actual | — | 13.910 | 6.273 | — | no (+1.273) |
| O1 | `savia-core.md` § Seguridad autónoma | 11.516 | 5.138 | 1.135 | no (+138) |
| O2 | `savia-core.md` § Voz (sí/no) + Radical Honesty prohibiciones y obligaciones | 11.729 | 5.431 | 842 | no (+431) |
| O3 | `docs/critical-facts.md` entero + `CLAUDE.md` § Lazy Reference, § Estructura, § Savia Mobile | 11.734 | 5.234 | 1.039 | no (+234) |
| O1 + O3 | las dos | 9.336 | 4.098 | 2.175 | sí (−902) |
| O2 + O3 | las dos | 9.549 | 4.392 | 1.881 | sí (−608) |

O1 + O2 no se midió bien: las dos tocan `savia-core.md` y la combinación conservó solo O1. Ningún recorte suelto basta; hacen falta dos. Cualquier variante cambia el bloque que validó D4d, así que necesitaría otra pasada de D4 antes de S2.

## Qué falta para AC-3

En Claude Code faltan **1.273 tokens del proveedor** (el 20 % del total) con la regla de D2. No hay ningún recorte aprobado por la spec sin aplicar: D1 (bloque generado, CLAUDE.md sin la tabla «Lazy Reference») ya está en main desde #1527. Cualquier recorte adicional decide qué deja de cargarse, y eso lo decide la operadora (ver la marca de fin del trabajador `c-se511-estado`).
