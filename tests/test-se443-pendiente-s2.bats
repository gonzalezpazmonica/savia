#!/usr/bin/env bats
# SE-443 — el inventario de la spec dice el estado de las dos invocaciones de `--osv` que S2 exige:
# `/mcp-recommend` ya la hace; queda pendiente la del alta de conectores de Space.
# Ref: docs/specs/SE-443-mcp-connector-governance.spec.md (S2).

setup() {
  SPEC="$BATS_TEST_DIRNAME/../docs/specs/SE-443-mcp-connector-governance.spec.md"
}

# Párrafo del inventario que declara lo pendiente de S2, en una sola línea.
pendiente_s2() { awk -v RS= '/Pendiente de S2/' "$SPEC" | tr '\n' ' '; }

@test "lo pendiente de S2 es solo el alta de conectores de Space, fuera de este repositorio" {
  [[ "$(pendiente_s2)" == *"Pendiente de S2: solo la invocación desde el alta de conectores de Space, que no está en este repositorio."* ]]
}

@test "el párrafo dice que /mcp-recommend ya invoca el chequeo" {
  [[ "$(pendiente_s2)" == *'`/mcp-recommend` ya invoca `--osv`'* ]]
}
