#!/usr/bin/env bats
# SE-224 (rescate de #1792) — el effort router no se registra en los runtimes
# que no son Claude Code: tabla de enrutado de OpenCode y savia.json (Copilot).
# El hook nunca tuvo efecto (stderr no llega al modelo; el payload no trae la salida previa).
# El script y su registro en .claude/settings.json salen por parche aparte (núcleo).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "la tabla de enrutado PreToolUse no tiene fila del effort router" {
  run grep -F 'output-effort-router' "$REPO_ROOT/hooks/routing-pretooluse.tsv"
  [ "$status" -ne 0 ]
}

@test "el contador filas= de la tabla cuadra con las filas reales" {
  n=$(grep -vE '^(#|$)' "$REPO_ROOT/hooks/routing-pretooluse.tsv" | wc -l)
  run grep -Fx "# filas=$n" "$REPO_ROOT/hooks/routing-pretooluse.tsv"
  [ "$status" -eq 0 ]
}

@test "savia.json es JSON valido y no registra el effort router" {
  run python3 -c "import json; json.load(open('$REPO_ROOT/.github/hooks/savia.json'))"
  [ "$status" -eq 0 ]
  run grep -F 'output-effort-router' "$REPO_ROOT/.github/hooks/savia.json"
  [ "$status" -ne 0 ]
}
