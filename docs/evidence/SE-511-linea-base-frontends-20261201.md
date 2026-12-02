# SE-511 — Línea base del contexto fijo por turno en los dos frontends (2026-12-01)

Solo medición: no se recorta nada. Commit medido: `5c0dccea0`, la base de la rama (origin/main avanzó después; la parte versionada se reproduce igual en la punta de la rama). Orden:

```bash
bash scripts/context-fixed-measure.sh --frontends          # tabla
bash scripts/context-fixed-measure.sh --frontends --json   # máquina
```

## Qué cuenta

| Frontend | Piezas |
|---|---|
| Claude Code | `CLAUDE.md` y sus `@imports` · todo `.claude/rules/**/*.md` (Claude Code lo carga sin `@import`; los que declaran `paths:` son condicionales y no cuentan) · `CLAUDE.local.md` y reglas locales (locales) · perfil activo y memoria externa (locales, gitignored) · `~/.claude/CLAUDE.md` si existe · las 200 primeras líneas del `MEMORY.md` de la memoria auto del proyecto (lo que el frontend carga) |
| OpenCode | ficheros de `instructions` de `opencode.json` con sus `@imports` (cota superior: OpenCode no los resuelve) · perfil y memoria externa locales · `~/.config/opencode/AGENTS.md` si existe |

Las piezas locales salen solo como etiqueta y cifras (`perfil-activo`, `memoria-externa`, `memoria-frontend`, `claude-md-usuario`, `agents-md-usuario`): ni rutas ni contenido (AC-11).

Fuera: las reglas con `paths:` en su frontmatter (condicionales; la salida indica cuántas hay; hoy 0), el prompt de sistema del propio frontend y las definiciones de herramientas (no son del repo), el texto que inyectan los hooks (`--hooks`, 142 tokens en la línea base de S1) y el contexto dinámico.

## Tokenizador

Contador local y determinista, sin red ni API. Dos métodos en cada fila:

- **tokens** = caracteres / 4, entero hacia abajo. Es el método del trinquete de S1. Infra-cuenta un 44-47 % frente al proveedor.
- **cal** = caracteres / 2,2, entero hacia arriba. Proxy calibrado con los recuentos del proveedor (Haiku vía `claude -p`, mediana menos el vacío) de `tests/evals/se511-d4/results/tokcount-AC3-20261128.json`: error de −3,0 % a +5,1 % en 5 textos del repo. **Es la cifra que debe leerse.** La banda es de ajuste, no de validación: el divisor 2,2 se eligió con esos mismos 5 textos, y tres de ellos (`cc_versioned`, `cc_total`, `oc_config`) son casi lo que ahora se mide. Un texto de validación aparte queda pendiente.

No hay tokenizador exacto de Claude disponible en local. Límite del proxy: la calibración usa texto de reglas y configuración; la memoria y el perfil son prosa en español y no están en la muestra, así que su error real puede salir de la banda.

## Cifras (checkout principal, con los ficheros locales de la operadora)

| Frontend | Versionado (cal) | Local (cal) | **TOTAL cal** | TOTAL car/4 |
|---|---|---|---|---|
| Claude Code | 7.104 | 10.473 | **17.577** | 9.667 |
| OpenCode | 28.095 | 6.640 | **34.735** | 19.104 |

Local = TOTAL − Versionado (el TOTAL redondea una sola vez sobre los caracteres totales; sumar techos por pieza daría 3 y 2 más). En un worktree (sin perfil, memoria externa, `CLAUDE.local.md` ni `.claude/rules/pm-config.local.md`, que son gitignored) bajan a 11.930 (Claude Code) y 29.391 (OpenCode): la parte versionada no cambia.

### Claude Code

| Pieza | Tipo | Caracteres | car/4 | cal |
|---|---|---|---|---|
| memoria-externa | local | 11.628 | 2.907 | 5.286 |
| memoria-frontend | local | 10.618 | 2.654 | 4.827 |
| `docs/rules/domain/savia-core.md` | versionado | 7.994 | 1.998 | 3.634 |
| `CLAUDE.md` | versionado | 3.450 | 862 | 1.569 |
| `.claude/rules/domain/feedback/feedback_root_cause_always.md` | versionado | 2.289 | 572 | 1.041 |
| `docs/critical-facts.md` | versionado | 1.034 | 258 | 470 |
| `docs/rules/domain/knowledge-discovery-priority.md` | versionado | 861 | 215 | 392 |
| claude-local (`CLAUDE.local.md`) | local | 536 | 134 | 244 |
| perfil-activo | local | 130 | 32 | 60 |
| regla-local | local | 128 | 32 | 59 |

### OpenCode

| Pieza | Tipo | Caracteres | car/4 | cal |
|---|---|---|---|---|
| `SKILLS.md` | versionado | 26.959 | 6.739 | 12.255 |
| `AGENTS.md` | versionado | 16.350 | 4.087 | 7.432 |
| memoria-externa | local | 11.628 | 2.907 | 5.286 |
| `docs/rules/domain/savia-core.md` | versionado | 7.994 | 1.998 | 3.634 |
| `.claude/CONSTITUCION.md` | versionado | 5.161 | 1.290 | 2.346 |
| `CLAUDE.md` | versionado | 3.450 | 862 | 1.569 |
| agents-md-usuario | local | 2.850 | 712 | 1.296 |
| `docs/critical-facts.md` | versionado | 1.034 | 258 | 470 |
| `docs/rules/domain/knowledge-discovery-priority.md` | versionado | 861 | 215 | 392 |
| perfil-activo | local | 130 | 32 | 60 |

## Lectura

- En Claude Code, el 58 % del fijo es memoria (externa + del frontend: 10.113 de 17.577), no reglas. La parte versionada está en 7.104.
- En OpenCode, `SKILLS.md` y `AGENTS.md` suman 19.687 (57 %); OpenCode carga 2,0 veces lo que carga Claude Code.
- La memoria externa entra en los dos frontends; la memoria auto de Claude Code solo en Claude Code.

## Garantías (tests en `tests/test-se511-frontends-measure.bats`)

- Un `@import` que no existe, alcanzable desde cualquiera de los dos frontends, sale con 1 sin TOTAL ni JSON parcial (AC-2).
- Un `CLAUDE.md` de usuario con `@imports` falla: no se resuelven y se infra-contaría.
- Dos ejecuciones en el repo real dan la misma cifra versionada.
- El proxy calibrado se comprueba contra los datos del proveedor dentro de la banda declarada.
- `--frontends` no tiene gate (`--check` sale con 2): la parte local cambia por máquina. El trinquete sigue en `--versioned` y `--hooks`.
