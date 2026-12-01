#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-interpolacion.md (scripts/model-capability-resolver.sh).
# Uso documentado: source <(model-capability-resolver.sh). El nombre del modelo (SAVIA_MODEL,
# CLAUDE_MODEL_AGENT o --model) salía sin entrecomillar en «export SAVIA_DETECTED_MODEL=…»,
# así que «x;orden» ejecutaba la orden en la shell que hace source.
# El sed de la l.57 no se alcanza con un nombre hostil: solo corre si el id es una línea exacta del YAML.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/model-capability-resolver.sh"
  TMPD=$(mktemp -d)
}
teardown() { rm -rf "$TMPD"; }

@test "inyección: SAVIA_MODEL con ;orden no ejecuta nada al hacer source" {
  run bash -c 'source <(SAVIA_MODEL="x;touch $1/PWN1" bash "$2" </dev/null); echo "[$SAVIA_DETECTED_MODEL]"' _ "$TMPD" "$SCRIPT"
  [ ! -e "$TMPD/PWN1" ]
  [[ "$output" == *"[x;touch $TMPD/PWN1]"* ]]
}

@test "inyección: --model con \$(orden) y proveedor no ejecuta nada al hacer source" {
  run bash -c 'source <(bash "$2" --model "p\$(touch $1/PWN2)/m\`touch $1/PWN3\`" </dev/null); echo "[$SAVIA_MODEL_PROVIDER|$SAVIA_MODEL_ID]"' _ "$TMPD" "$SCRIPT"
  [ ! -e "$TMPD/PWN2" ]
  [ ! -e "$TMPD/PWN3" ]
}

@test "positivo: modelo conocido mantiene su id y valores tras el source" {
  id=$(grep -E '^  [a-z0-9.-]+:$' "$REPO_ROOT/config/model-capabilities.yaml" | grep -v default | head -1 | tr -d ' :')
  [ -n "$id" ]
  run bash -c 'source <(bash "$2" --model "$1" </dev/null); echo "[$SAVIA_DETECTED_MODEL]"' _ "$id" "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[$id]"* ]]
}
