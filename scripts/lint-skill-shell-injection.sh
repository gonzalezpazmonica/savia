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
# No marca un `!` suelto en prosa, `KEY=!`cmd``, ni nada dentro de un bloque de código
# normal (``` o ~~~ sin `!`), que es donde viven los ejemplos.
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
INLINE = re.compile(r'(?:^|\s)!`[^`\n]+`')
FENCE = re.compile(r'^\s*(`{3,}|~{3,})(.*)$')

hallazgos, analizados = [], 0
for base in (".claude/skills", ".claude/commands"):
    top = os.path.join(root, base)
    for dirpath, _, files in os.walk(top):
        for name in sorted(files):
            path = os.path.join(dirpath, name)
            try:
                with open(path, encoding="utf-8") as fh:
                    lines = fh.read().splitlines()
            except (UnicodeDecodeError, OSError):
                continue  # binario o ilegible: no es texto que Claude Code interpole
            analizados += 1
            rel = os.path.relpath(path, root)
            fence = None  # (carácter, longitud) del fence normal abierto
            for n, line in enumerate(lines, 1):
                m = FENCE.match(line)
                if fence is None:
                    if m:
                        marca, resto = m.group(1), m.group(2)
                        if marca[0] == "`" and resto.startswith("!"):
                            hallazgos.append((rel, n, line.strip()))
                        fence = (marca[0], len(marca))  # también el ```! se cierra con su fence
                        continue
                    if INLINE.search(line):
                        hallazgos.append((rel, n, line.strip()))
                elif m and m.group(1)[0] == fence[0] and len(m.group(1)) >= fence[1] and not m.group(2).strip():
                    fence = None

for rel, n, texto in sorted(hallazgos):
    print(f"{rel}:{n}:{texto}")
print(f"HALLAZGOS: {len(hallazgos)}")
print(f"ANALIZADOS: {analizados} ficheros")
if hallazgos:
    print("ERROR: sintaxis de ejecución de shell al cargar (!`orden` o ```!). "
          "Quítala: la ejecución previa a la carga no pasa por los hooks PreToolUse.", file=sys.stderr)
sys.exit(1 if hallazgos else 0)
PY
