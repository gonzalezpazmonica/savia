#!/usr/bin/env bats
# Auditoría externa de egreso (2026-12-11): hallazgo 6 en scripts (H2 queda como parche: ver la marca)/.
bats_require_minimum_version 1.5.0
# Todo en directorios temporales: sin red, sin ~/.savia, sin repos reales.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMP="$(mktemp -d)"
  export PROJECT_ROOT="$TMP/root"
  mkdir -p "$PROJECT_ROOT/output"
  export SAVIA_CRED_STORE_DIR="$TMP/store"
  EGRESS="$REPO_ROOT/scripts/credential-egress.sh"
}

teardown() { rm -rf "$TMP"; }

# ── Hallazgo 6: sin allowlist, denegar (no crearla con dominios permitidos) ──

@test "H6: sin egress.yaml, check github.com se deniega" {
  run bash "$REPO_ROOT/scripts/egress-gate.sh" check github.com
  [ "$status" -ne 0 ]
}

@test "H6: sin egress.yaml no se crea ninguno" {
  run bash "$REPO_ROOT/scripts/egress-gate.sh" check github.com
  [ ! -e "$PROJECT_ROOT/engagements/default/egress.yaml" ]
}

@test "H6/control: con egress.yaml explícito, github.com se permite" {
  mkdir -p "$PROJECT_ROOT/engagements/default"
  cp "$REPO_ROOT/engagements/default/egress.yaml" "$PROJECT_ROOT/engagements/default/egress.yaml"
  run bash "$REPO_ROOT/scripts/egress-gate.sh" check github.com
  [ "$status" -eq 0 ]
}
