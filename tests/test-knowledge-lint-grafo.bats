#!/usr/bin/env bats
set -uo pipefail
# Auditoría Codex 2026-12-15 (P2): el lint daba HEALTHY sin abrir la base del grafo.
# Todo en directorio temporal; KG_DB siempre apunta ahí.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$REPO/scripts/knowledge-lint.sh"
  T="$(mktemp -d)"
  mkdir -p "$T/mem"
  export MEMORY_DIR="$T/mem"
  export HOME="$T/home"; mkdir -p "$HOME"
}
teardown() { rm -rf "$T"; }

good_db() {
  sqlite3 "$1" "PRAGMA foreign_keys=ON;
  CREATE TABLE entities(id INTEGER PRIMARY KEY, name TEXT, type TEXT);
  CREATE TABLE relations(id INTEGER PRIMARY KEY, entity_a INTEGER REFERENCES entities(id), relation TEXT, entity_b INTEGER REFERENCES entities(id));
  INSERT INTO entities VALUES(1,'a','x'),(2,'b','x'); INSERT INTO relations VALUES(1,1,'R',2);"
}

@test "KG_DB explicito y ausente: error, no HEALTHY" {
  KG_DB="$T/no-existe.db" run bash "$S"
  [ "$status" -eq 1 ]
  [[ "$output" != *"Status:         HEALTHY"* ]]
}

@test "KG_DB corrupto: error, no HEALTHY" {
  head -c 4096 /dev/urandom > "$T/kg.db"
  KG_DB="$T/kg.db" run bash "$S"
  [ "$status" -eq 1 ]
  [[ "$output" != *"Status:         HEALTHY"* ]]
}

@test "KG_DB sin tablas del grafo: error" {
  sqlite3 "$T/kg.db" "CREATE TABLE otra(x);"
  KG_DB="$T/kg.db" run bash "$S"
  [ "$status" -eq 1 ]
}

@test "KG_DB con relacion huerfana (clave foranea rota): error" {
  good_db "$T/kg.db"
  sqlite3 "$T/kg.db" "INSERT INTO relations VALUES(2,1,'R',99);"
  KG_DB="$T/kg.db" run bash "$S"
  [ "$status" -eq 1 ]
  [[ "$output" == *"foreign"* || "$output" == *"huérfan"* || "$output" == *"huerfan"* ]]
}

@test "KG_DB sano: HEALTHY" {
  good_db "$T/kg.db"
  KG_DB="$T/kg.db" run bash "$S"
  [ "$status" -eq 0 ]
  [[ "$output" == *"HEALTHY"* ]]
}

@test "sin KG_DB y sin base por defecto: dice que el grafo no se comprobo" {
  unset KG_DB
  run bash "$S"
  [ "$status" -eq 0 ]
  [[ "$output" == *"grafo no comprobado"* ]]
}
