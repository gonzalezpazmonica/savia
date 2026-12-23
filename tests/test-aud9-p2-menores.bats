#!/usr/bin/env bats
# Auditoría 9 P2 menores: node_tmp_clean avisa si safe_rm_rf falla.
# INSTALL_SRC permite probar otra versión del instalador (p. ej. la previa).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SRC="${INSTALL_SRC:-$ROOT/scripts/savia-install.sh}"
  D="$(mktemp -d)"
  mkdir -p "$D/lib"
  # Extrae node_tmp_clean del instalador a un script con su propia lib simulada.
  {
    echo 'NODE_TMP_ROOT="$1"; NODE_TMP="$2"'
    awk '/^  node_tmp_clean\(\) \{/,/^  \}/' "$SRC"
    echo 'node_tmp_clean; echo "rc=$?"'
  } > "$D/run.sh"
}
teardown() { rm -rf "$D"; }

@test "node_tmp_clean advierte a stderr con la ruta si safe_rm_rf falla y no aborta" {
  echo 'safe_rm_rf() { return 1; }' > "$D/lib/path-contain.sh"
  run bash -c "bash '$D/run.sh' /tmp /tmp/savia-node.ABC 2>&1 >/dev/null"
  [[ "$output" == *"WARN"* ]]
  [[ "$output" == *"/tmp/savia-node.ABC"* ]]
  run bash "$D/run.sh" /tmp /tmp/savia-node.ABC
  [[ "$output" == *"rc=0"* ]]
}

@test "node_tmp_clean no avisa si safe_rm_rf tiene éxito" {
  echo 'safe_rm_rf() { return 0; }' > "$D/lib/path-contain.sh"
  run bash -c "bash '$D/run.sh' /tmp /tmp/savia-node.ABC 2>&1 >/dev/null"
  [ -z "$output" ]
}
