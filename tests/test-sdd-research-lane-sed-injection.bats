#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-interpolacion.md (scripts/sdd-research-lane.sh:76).
# El valor «fetched:» más antiguo del research.md entraba en un script de sed
# (s|…|…$oldest|). Un --fetched «0|;e orden;#» cerraba el s y ejecutaba la orden.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/sdd-research-lane.sh"
  TMPD=$(mktemp -d)
  export SDD_RESEARCH_SPECS_DIR="$TMPD/specs"
  bash "$SCRIPT" select ch --grant documentation >/dev/null
}
teardown() { rm -rf "$TMPD"; }

@test "inyección: --fetched con |;e orden no ejecuta nada" {
  run bash "$SCRIPT" log ch --claim "c1" --fetched "0|;e touch $TMPD/PWN;#" --level N1
  [ ! -e "$TMPD/PWN" ]
}

@test "inyección: la línea de frescura guarda el valor literal, con barras y &" {
  run bash "$SCRIPT" log ch --claim "c1" --fetched '0a|b&c\1' --level N1
  [ "$status" -eq 0 ]
  grep -qF -- '- Última consulta: ' "$SDD_RESEARCH_SPECS_DIR/ch/research.md"
  grep -F -- '- Última consulta: ' "$SDD_RESEARCH_SPECS_DIR/ch/research.md" | grep -qF -- 'fuente(s) más antiguas: 0a|b&c\1'
}

@test "positivo: fecha normal queda como fuente más antigua" {
  run bash "$SCRIPT" log ch --claim "c1" --fetched "2026-01-02" --level N1
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" log ch --claim "c2" --fetched "2026-03-04" --level N1
  grep -F -- '- Última consulta: ' "$SDD_RESEARCH_SPECS_DIR/ch/research.md" | grep -qF 'fuente(s) más antiguas: 2026-01-02'
}
