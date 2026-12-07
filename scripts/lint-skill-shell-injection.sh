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
# Claude Code aplica sus patrones sobre el TEXTO COMPLETO del fichero, sin respetar bloques
# de código y sin ancla para ```!:
#   bloque: /```!\s*\n?([\s\S]*?)\n?```/g     inline: /(?<=^|\s)!`([^`]+)`/gm
# (medido con `claude -p`: un `!`echo ..`` dentro de ```bash se ejecutó; un ```! tras un ```
# sangrado o sin cerrar también; una orden inline puede ocupar varias líneas). El lint hace
# lo mismo: busca en todo el texto, el fence ```! sin ancla y el inline con saltos de línea.
# Seguir fences sería proteger una frontera que Claude Code no respeta. Tampoco se exime `~~~!`.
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
# INLINE: el patrón de Claude Code (admite saltos de línea en la orden) más la forma de
# comillas invertidas dobles (!``orden con `x` ``), que Claude Code NO ejecuta (su [^`]+
# exige que tras la comilla no venga otra); se marca por precaución. Se aplica con re.M.
# El \s de JavaScript incluye U+FEFF y el de Python no: se añade a mano para no quedar más estrecho que Claude Code.
INLINE = re.compile(r'(?:^|(?<=[\s﻿]))!`[^`]+`|(?:^|[\s﻿])!(`+)(?!`).+?(?<!`)\1(?!`)', re.M)
# Fence de ejecución en cualquier posición de la línea, como el patrón de Claude Code.
EXEC_FENCE = re.compile(r'(?:`{3,}|~{3,})!')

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
                    text = fh.read()
            except OSError:
                continue  # ilegible: no se puede analizar
            analizados += 1
            rel = os.path.relpath(path, root)
            # split("\n") y no splitlines(): este parte también en \x0c, \x85 y otros, y desplazaría
            # la línea del fence respecto a la del inline (que cuenta solo \n).
            lines = text.split("\n")
            marcadas = set()
            for n, line in enumerate(lines, 1):
                if EXEC_FENCE.search(line):
                    marcadas.add(n)
            for m in INLINE.finditer(text):
                # la línea es la del `!` (el patrón doble puede capturar el salto previo)
                marcadas.add(text.count("\n", 0, text.index("!", m.start())) + 1)
            for n in marcadas:
                hallazgos.append((rel, n, lines[n - 1].strip()))

for rel, n, texto in sorted(hallazgos):
    print(f"{rel}:{n}:{texto}")
print(f"HALLAZGOS: {len(hallazgos)}")
print(f"ANALIZADOS: {analizados} ficheros")
if hallazgos:
    print("ERROR: sintaxis de ejecución de shell al cargar (!`orden` o ```!). "
          "Quítala: la ejecución previa a la carga no pasa por los hooks PreToolUse.", file=sys.stderr)
sys.exit(1 if hallazgos else 0)
PY
