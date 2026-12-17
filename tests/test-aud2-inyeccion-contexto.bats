#!/usr/bin/env bats
# Auditoría externa de inyección de contexto (Codex, 2026-12-11): hallazgos 1, 3, 4 y 5.
# Cada test usa la entrada exacta del bypass, todo en un directorio temporal.

ROOT="$BATS_TEST_DIRNAME/.."
STAMP="$ROOT/.claude/hooks/context-origin-stamp.sh"
TAG="$ROOT/scripts/context-origin-tag.sh"
INIT="$ROOT/.claude/hooks/session-init.sh"

setup() {
  TMP="$BATS_TEST_TMPDIR"
  WS="$TMP/ws"
  mkdir -p "$WS/docs"
  export SAVIA_WORKSPACE_DIR="$WS"
  export CONTEXT_ORIGIN_MIN_LINES=5
}

# stamp_run RUTA CONTENIDO -> deja en $out el output del Read tras el hook
stamp_run() {
  jq -n --arg p "$1" --arg c "$2" \
    '{tool_name:"Read",tool_input:{file_path:$p},tool_response:{output:$c}}' \
    | bash "$STAMP" | jq -r '.tool_response.output'
}

# --- Hallazgo 4: enlace simbólico ---

@test "H4: un enlace dentro del workspace que apunta fuera no hereda el tier interno" {
  mkdir -p "$TMP/fuera"; echo x > "$TMP/fuera/secreto.md"
  ln -s "$TMP/fuera/secreto.md" "$WS/docs/critical-facts.md"
  run bash "$TAG" "$WS/docs/critical-facts.md"
  [ "$status" -eq 0 ]
  [[ "$output" == "untrusted" || "$output" == "N5-external" ]]
}

@test "H4: un enlace dentro del workspace que apunta dentro clasifica por el destino real" {
  echo x > "$WS/docs/otro.md"
  ln -s "$WS/docs/otro.md" "$WS/docs/critical-facts.md"
  run bash "$TAG" "$WS/docs/critical-facts.md"
  [ "$output" = "N4b-on-demand" ]
}

@test "H4: un directorio enlazado hacia fuera no hereda tier interno" {
  mkdir -p "$TMP/fuera"; echo x > "$TMP/fuera/f.md"
  ln -s "$TMP/fuera" "$WS/docs/rules"
  run bash "$TAG" "$WS/docs/rules/f.md"
  [[ "$output" == "untrusted" || "$output" == "N5-external" ]]
}

# --- Revisión r1: portabilidad de realpath (P1) y nivel de la memoria enlazada (P2) ---

@test "P1: con un realpath estilo BSD que rechaza -m las anclas siguen siendo N1/N2" {
  B="$TMP/bsdbin"; mkdir -p "$B"
  printf '#!/bin/sh\n[ "$1" = "-m" ] && { echo "usage: realpath [-q] [path ...]" >&2; exit 64; }\nexec /usr/bin/realpath "$@"\n' > "$B/realpath"
  chmod +x "$B/realpath"
  run env PATH="$B:$PATH" bash "$TAG" "$WS/docs/critical-facts.md"
  [ "$output" = "N1-anchor" ]
  run env PATH="$B:$PATH" bash "$TAG" "$WS/CLAUDE.md"
  [ "$output" = "N2-eager" ]
}

@test "P1: sin realpath en el PATH el enlace hacia fuera se resuelve igualmente" {
  B="$TMP/nobin"; mkdir -p "$B"; ln -s "$(command -v python3)" "$B/python3"
  mkdir -p "$TMP/fuera"; echo x > "$TMP/fuera/secreto.md"
  ln -s "$TMP/fuera/secreto.md" "$WS/docs/critical-facts.md"
  run env PATH="$B" "$(command -v bash)" "$TAG" "$WS/docs/critical-facts.md"
  [[ "$output" == "untrusted" || "$output" == "N5-external" ]]
}

@test "P2: la memoria activa enlazada a ~/.savia-memory conserva N3-active-user" {
  H="$TMP/home"; mkdir -p "$H/.savia-memory/auto" "$WS/.claude/external-memory"
  echo x > "$H/.savia-memory/auto/MEMORY.md"
  ln -s "$H/.savia-memory/auto" "$WS/.claude/external-memory/auto"
  run env HOME="$H" bash "$TAG" "$WS/.claude/external-memory/auto/MEMORY.md"
  [ "$output" = "N3-active-user" ]
}

@test "P2: un enlace de external-memory hacia fuera de ~/.savia-memory no es N3" {
  H="$TMP/home"; mkdir -p "$H" "$TMP/fuera" "$WS/.claude/external-memory"
  echo x > "$TMP/fuera/MEMORY.md"
  ln -s "$TMP/fuera" "$WS/.claude/external-memory/auto"
  run env HOME="$H" bash "$TAG" "$WS/.claude/external-memory/auto/MEMORY.md"
  [[ "$output" == "untrusted" || "$output" == "N5-external" ]]
}
