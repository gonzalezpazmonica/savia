#!/usr/bin/env bats
# Excepciones de .gitignore con escapes (\ espacio, \#, \!, \*) en gitignore-whitelist-delta.py.
# Hallazgo P1 de la auditoría de Codex: la candidata conservaba la barra invertida y el detector
# devolvía 0 (permitir) aunque la ruta real pasara de ignorada a publicable.
# Los repos son temporales; ni red ni ~/.savia.

# GWD_SCRIPT permite probar una copia (parche aún sin aplicar, mutantes).
SCRIPT="${GWD_SCRIPT:-$BATS_TEST_DIRNAME/../.claude/hooks/lib/gitignore-whitelist-delta.py}"
BASE="pro""jects"

setup() {
  WD="$(mktemp -d)"
  export CLAUDE_PROJECT_DIR="$WD"
}

teardown() {
  rm -rf "$WD"
}

# uso: delta "<gitignore actual>" "<gitignore resultante>"
delta() {
  printf '%b' "$1" > "$WD/.gitignore"
  python3 - "$2" > "$WD/in.json" <<'PY'
import json, sys
print(json.dumps({"tool_input": {"file_path": ".gitignore", "content": sys.argv[1].encode().decode("unicode_escape")}}))
PY
  run python3 "$SCRIPT" < "$WD/in.json"
}

@test "escape: espacio escapado que pasa de ignorada a publicable bloquea" {
  delta "$BASE/\n!$BASE/secret\\\\ project/\n" "$BASE/*\n!$BASE/secret\\\\ project/\n"
  [ "$status" -eq 1 ]
}

@test "escape: almohadilla escapada bloquea" {
  delta "$BASE/\n!$BASE/\\\\#priv/\n" "$BASE/*\n!$BASE/\\\\#priv/\n"
  [ "$status" -eq 1 ]
}

@test "escape: asterisco escapado literal bloquea" {
  delta "$BASE/\n!$BASE/a\\\\*b/\n" "$BASE/*\n!$BASE/a\\\\*b/\n"
  [ "$status" -eq 1 ]
}

@test "escape: exclamacion escapada bloquea" {
  delta "$BASE/\n!$BASE/\\\\!x/\n" "$BASE/*\n!$BASE/\\\\!x/\n"
  [ "$status" -eq 1 ]
}

@test "regresion: sin escapes y sin cambio efectivo sigue permitiendo" {
  delta "$BASE/*\n*.log\n" "$BASE/*\n*.log\n*.tmp\n"
  [ "$status" -eq 0 ]
}

@test "regresion: excepcion sin escapes que pasa a publicable sigue bloqueando" {
  delta "$BASE/\n!$BASE/open/\n" "$BASE/*\n!$BASE/open/\n"
  [ "$status" -eq 1 ]
}

# --- Ronda 1 de revisión (P1 y P2) ---

@test "escape P1: espacio escapado al final de la excepcion bloquea" {
  delta "$BASE/\n!$BASE/foo\\\\ \n" "$BASE/*\n!$BASE/foo\\\\ \n"
  [ "$status" -eq 1 ]
}

@test "escape P2: corchete escapado dentro de una clase bloquea" {
  delta "$BASE/\n!$BASE/[\\\\]]z/\n" "$BASE/*\n!$BASE/[\\\\]]z/\n"
  [ "$status" -eq 1 ]
}

@test "salida de check-ignore: ruta con espacio se compara entera, no por trozos" {
  # A (foo bar) deja de estar ignorada; B (foo baz) y C (q bar) siguen ignoradas y aportan
  # los trozos "projects/foo" y "bar/dato.txt": partiendo por espacios, A parecería seguir ignorada.
  local ant="$BASE/*\n"
  ant+="!$BASE/foo\\\\ bar/\n$BASE/foo\\\\ bar/\n"
  ant+="!$BASE/foo\\\\ baz/\n$BASE/foo\\\\ baz/\n"
  ant+="!$BASE/q\\\\ bar/\n$BASE/q\\\\ bar/\n"
  local res="$BASE/*\n"
  res+="!$BASE/foo\\\\ bar/\n"
  res+="!$BASE/foo\\\\ baz/\n$BASE/foo\\\\ baz/\n"
  res+="!$BASE/q\\\\ bar/\n$BASE/q\\\\ bar/\n"
  delta "$ant" "$res"
  [ "$status" -eq 1 ]
}
