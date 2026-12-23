#!/usr/bin/env bats
# SE-443 — el inventario de la spec nombra las dos invocaciones de `--osv` que S2 exige:
# `/mcp-recommend` y el alta de conectores de Space.
# Ref: docs/specs/SE-443-mcp-connector-governance.spec.md (S2).

setup() {
  SPEC="$BATS_TEST_DIRNAME/../docs/specs/SE-443-mcp-connector-governance.spec.md"
}

# Párrafo del inventario que declara lo pendiente de S2, en una sola línea.
pendiente_s2() { awk -v RS= '/Pendiente de S2/' "$SPEC" | tr '\n' ' '; }

@test "lo pendiente de S2 nombra el alta de conectores de Space" {
  [[ "$(pendiente_s2)" == *"alta de conectores de Space"* ]]
}
