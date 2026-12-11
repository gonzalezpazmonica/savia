#!/usr/bin/env bats
# Auditoría externa de egreso (2026-12-11): hallazgos 2 y 6 en scripts/.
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

# ── Hallazgo 2: credential-egress run no devuelve el valor por stdout/stderr ──

@test "H2: el hijo que imprime el marcador no filtra el valor por stdout" {
  printf '%s' "valor-ficticio-777" | "$EGRESS" store pat-x >/dev/null
  run "$EGRESS" run --dest github.com cat savia:cred:pat-x
  [[ "$output" != *"valor-ficticio-777"* ]]
}

@test "H2: tampoco por stderr" {
  printf '%s' "valor-ficticio-778" | "$EGRESS" store pat-x >/dev/null
  run --separate-stderr "$EGRESS" run --dest github.com bash -c 'cat "$1" >&2' _ savia:cred:pat-x
  [[ "$output" != *"valor-ficticio-778"* ]]
  [[ "$stderr" != *"valor-ficticio-778"* ]]
}

@test "H2: el hijo sigue pudiendo usar el valor (lo compara) y su código de salida se conserva" {
  printf '%s' "valor-ficticio-779" | "$EGRESS" store pat-x >/dev/null
  run "$EGRESS" run --dest github.com bash -c '[[ "$(cat "$1")" == valor-ficticio-779 ]] && exit 7' _ savia:cred:pat-x
  [ "$status" -eq 7 ]
}
