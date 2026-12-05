#!/usr/bin/env bash
# lint-skill-shell-injection.sh — ninguna skill ni comando ejecuta shell al cargarse.
#
# Claude Code ejecuta comandos de shell cuando carga una skill o un comando, ANTES de
# enviar el contenido al modelo y sin pasar por los hooks PreToolUse. Documentación oficial
# (https://code.claude.com/docs/en/slash-commands, «Inject dynamic context»):
#   «The !`<command>` syntax runs shell commands before the skill content is sent to Claude.»
#   «The inline form is only recognized when ! appears at the start of a line or immediately
#    after whitespace. If ! follows another character, as in KEY=!`cmd`, the placeholder is
#    left as literal text and the command does not run.»
#   «For multi-line commands, use a fenced code block opened with ```! instead of the inline form.»
#
# Detecta las dos formas en .claude/skills/** (SKILL.md y ficheros auxiliares) y
# .claude/commands/**:
#   inline   (inicio de línea o tras espacio)  !`orden`
#   bloque   línea que abre un fence con ```!
# Ambas formas se buscan en TODAS las líneas, sin rastrear bloques de código: Claude Code
# las reconoce línea a línea, sin tener en cuenta el anidamiento (medido con `claude -p`:
# un `!`echo ..`` dentro de ```bash se ejecutó; un ```! tras un ``` sangrado 4 espacios o
# tras un fence sin cerrar también). Seguir fences sería proteger una frontera que Claude
# Code no respeta. Tampoco se exime `~~~!`.
# No marca un `!` suelto en prosa (p. ej. `[ ! -f x ]`) ni `KEY=!`cmd``.
#
# Uso: lint-skill-shell-injection.sh [--root DIR]
# Salida: `fichero:línea:texto` por hallazgo, `HALLAZGOS: N` y `ANALIZADOS: N ficheros`.
# Exit 0 sin hallazgos, 1 con hallazgos, 2 uso erróneo.
set -uo pipefail

ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 || { echo "ERROR: --root pide un valor" >&2; exit 2; } ;;
    *) echo "uso: lint-skill-shell-injection.sh [--root DIR]" >&2; exit 2 ;;
  esac
done
[[ -z "$ROOT" ]] && ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -d "$ROOT" ]] || { echo "ERROR: --root no es un directorio: $ROOT" >&2; exit 2; }

exec python3 -I - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
# El delimitador puede ser de 1 o más comillas invertidas (!``orden con `x` ``).
INLINE = re.compile(r'(?:^|\s)!(`+)(?!`).+?(?<!`)\1(?!`)')
EXEC_FENCE = re.compile(r'^\s*(?:`{3,}|~{3,})!')

hallazgos, analizados = [], 0
for base in (".claude/skills", ".claude/commands"):
    top = os.path.join(root, base)
    for dirpath, _, files in os.walk(top):
        for name in sorted(files):
            path = os.path.join(dirpath, name)
            try:
                # Claude Code ejecuta la sintaxis aunque el fichero no sea UTF-8 (medido:
                # un byte latin-1 no lo impide): se lee con reemplazo, nunca se salta.
                with open(path, encoding="utf-8", errors="replace") as fh:
                    lines = fh.read().splitlines()
            except OSError:
                continue  # ilegible: no se puede analizar
            analizados += 1
            rel = os.path.relpath(path, root)
            for n, line in enumerate(lines, 1):
                if EXEC_FENCE.match(line) or INLINE.search(line):
                    hallazgos.append((rel, n, line.strip()))

for rel, n, texto in sorted(hallazgos):
    print(f"{rel}:{n}:{texto}")
print(f"HALLAZGOS: {len(hallazgos)}")
print(f"ANALIZADOS: {analizados} ficheros")
if hallazgos:
    print("ERROR: sintaxis de ejecución de shell al cargar (!`orden` o ```!). "
          "Quítala: la ejecución previa a la carga no pasa por los hooks PreToolUse.", file=sys.stderr)
sys.exit(1 if hallazgos else 0)
PY
