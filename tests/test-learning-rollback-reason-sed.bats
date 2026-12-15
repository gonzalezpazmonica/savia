#!/usr/bin/env bats
# learning-rollback.sh --no-git: --reason es dato, nunca programa de sed.
# Hallazgo P1 de la auditoría externa sobre bc04e00 (learning-rollback.sh:81-84).

set -uo pipefail

setup_file() {
  REPO_ROOT="$(git rev-parse --show-toplevel)"
  export REPO_ROOT
}

setup() {
  RB="$REPO_ROOT/scripts/learning-rollback.sh"
  TMPD="$(mktemp -d -t scl-rbsed-XXXXXX)"
  F="$TMPD/LP-SED.md"
  cat > "$F" <<'EOF'
---
id: LP-SED
type: learning_proposal
provenance: human_authored
lifecycle: active
---

# Test
EOF
}

teardown() {
  [ -n "${TMPD:-}" ] && command rm -rf "$TMPD"
}

@test "reason con salto de linea y 'w fichero' se rechaza y no escribe el fichero" {
  PROOF="$TMPD/rollback-proof"
  run bash "$RB" --file "$F" --no-git --reason $'motivo\nw '"$PROOF" --ledger "$TMPD/rb.jsonl"
  [ "$status" -eq 2 ]
  [ ! -e "$PROOF" ]
  # el fichero de la propuesta queda intacto al rechazar
  grep -q '^lifecycle: active$' "$F"
}

@test "reason con retorno de carro se rechaza" {
  run bash "$RB" --file "$F" --no-git --reason $'motivo\rotro' --ledger "$TMPD/rb.jsonl"
  [ "$status" -eq 2 ]
  grep -q '^lifecycle: active$' "$F"
}

@test "reason con barra invertida, ampersand y barras se escribe literal en el tombstone" {
  run bash "$RB" --file "$F" --no-git --reason 'a\nb & c/d \1' --ledger "$TMPD/rb.jsonl"
  [ "$status" -eq 0 ]
  grep -qF -- ' — a\nb & c/d \1' "$F"
  grep -q '^lifecycle: proposed$' "$F"
  grep -q '^provenance: INFERRED$' "$F"
  [ "$(grep -c '^tombstone:' "$F")" -eq 1 ]
}

@test "reason con byte no UTF-8 no deja el fichero truncado" {
  ANTES="$(wc -c < "$F")"
  run bash "$RB" --file "$F" --no-git --reason $'bad\xffbyte' --ledger "$TMPD/rb.jsonl"
  # o se escribe (0) o se rechaza antes de tocar nada (2); nunca 3 con el fichero vacio
  [ "$(wc -c < "$F")" -gt 0 ]
  if [ "$status" -ne 0 ]; then
    [ "$(wc -c < "$F")" -eq "$ANTES" ]
    grep -q '^lifecycle: active$' "$F"
  else
    grep -q '^lifecycle: proposed$' "$F"
  fi
}

@test "linea 'lifecycle:' sin espacio no se reescribe (mismo prefijo que el sed original)" {
  printf -- '---\nid: LP-X\nprovenance:human\nlifecycle:active\nlifecycle: active\n---\n' > "$F"
  run bash "$RB" --file "$F" --no-git --reason 'x' --ledger "$TMPD/rb.jsonl"
  [ "$status" -eq 0 ]
  grep -q '^lifecycle:active$' "$F"
  grep -A1 '^lifecycle:active$' "$F" | grep -q '^tombstone: rolled-back '
  grep -q '^provenance:human$' "$F"
  grep -q '^lifecycle: proposed$' "$F"
}

@test "tombstone se anade tras 'lifecycle:' sin espacio (prefijo del sed original)" {
  printf -- '---\nid: LP-X\nprovenance: human\nlifecycle:active\n---\n' > "$F"
  run bash "$RB" --file "$F" --no-git --reason 'x' --ledger "$TMPD/rb.jsonl"
  [ "$status" -eq 0 ]
  grep -q '^lifecycle:active$' "$F"
  grep -A1 '^lifecycle:active$' "$F" | grep -q '^tombstone: rolled-back .* — x$'
  [ "$(grep -c '^tombstone:' "$F")" -eq 1 ]
}

@test "atomicidad: si no se puede escribir en el directorio, fichero intacto y sin temporales" {
  [ "$(id -u)" -ne 0 ] || skip "root ignora los permisos de directorio"
  ANTES="$(cat "$F")"
  chmod 555 "$TMPD"
  run bash "$RB" --file "$F" --no-git --reason 'x' --ledger "$TMPD/rb.jsonl"
  chmod 755 "$TMPD"
  [ "$status" -ne 0 ]
  [ "$(cat "$F")" = "$ANTES" ]
  [ -z "$(find "$TMPD" -name '.rollback-*')" ]
}
