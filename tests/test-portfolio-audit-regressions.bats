#!/usr/bin/env bats

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  root="$BATS_TEST_TMPDIR/portfolio"
  mkdir -p "$root/a" "$root/b"
  cat > "$root/a/deps.yaml" <<'YAML'
project: "a"
tenant: "one"
dependencies:
  upstream:
    - project: "b"
      needed_by: "2026-01-01"
      status: "on-track"
YAML
  cat > "$root/b/deps.yaml" <<'YAML'
project: "b"
tenant: "one"
dependencies:
  upstream: []
YAML
}

check_mixed_tenants() {
  sed -i 's/tenant: "one"/tenant: "two"/' "$root/b/deps.yaml"
  if [ "$1" = deps-status ]; then
    run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-deps-status.sh" --project "$root/a" --root "$root" --json
  else
    run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-$1.sh" --root "$root" --json
  fi
  [ "$status" -ne 0 ]
  [[ "$output" != *'"downstream_implicit"'* ]]
  [[ "$output" != *'"project": "b"'* ]]
}

@test "graph rejects mixed tenants" { check_mixed_tenants graph; }
@test "critical path rejects mixed tenants" { check_mixed_tenants critical-path; }
@test "contention rejects mixed tenants" { check_mixed_tenants contention; }
@test "deps status rejects mixed tenants" { check_mixed_tenants deps-status; }

@test "missing tenant fails closed" {
  sed -i '/^tenant:/d' "$root/b/deps.yaml"
  for script in portfolio-graph portfolio-critical-path portfolio-contention; do
    run bash "${PORTFOLIO_SCRIPTS:-scripts}/$script.sh" --root "$root" --json
    [ "$status" -ne 0 ]
  done
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-deps-status.sh" --project "$root/a" --root "$root" --json
  [ "$status" -ne 0 ]
}

@test "critical path rejects cycles and accepts acyclic graphs" {
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-critical-path.sh" --root "$root" --json
  [ "$status" -eq 0 ]
  cat > "$root/b/deps.yaml" <<'YAML'
project: "b"
tenant: "one"
dependencies:
  upstream:
    - project: "a"
      needed_by: "2026-01-02"
      status: "on-track"
YAML
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-critical-path.sh" --root "$root" --json
  [ "$status" -ne 0 ]
  [[ "$output" == *cycle* ]]
}

@test "bottleneck exits one in both output modes" {
  sed -i 's/on-track/blocked/' "$root/a/deps.yaml"
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-critical-path.sh" --root "$root" --json
  [ "$status" -eq 1 ]
  [[ "$output" == *'"bottleneck": {'* ]]
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-critical-path.sh" --root "$root"
  [ "$status" -eq 1 ]
}

@test "invalid shared allocation fails instead of reporting healthy" {
  cat >> "$root/a/deps.yaml" <<'YAML'
shared_resources:
  - person: "@test"
    projects: ["a", "b"]
    allocation_pct: [oops]
    conflict: false
YAML
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-contention.sh" --root "$root" --json
  [ "$status" -ne 0 ]
  [[ "$output" == *deps.yaml* ]]
  [[ "$output" != *'"healthy": true'* ]]
}

@test "invalid shared section fails closed while an empty list is valid" {
  printf '\nshared_resources: [oops]\n' >> "$root/a/deps.yaml"
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-contention.sh" --root "$root" --json
  [ "$status" -eq 2 ]
  [[ "$output" == *deps.yaml* ]]
  sed -i 's/\[oops\]/[]/' "$root/a/deps.yaml"
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-contention.sh" --root "$root" --json
  [ "$status" -eq 0 ]
}

@test "duplicate or mismatched tenant declarations fail closed" {
  printf 'tenant: "one"\n' >> "$root/a/deps.yaml"
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-graph.sh" --root "$root" --json
  [ "$status" -eq 2 ]
  sed -i '$d' "$root/a/deps.yaml"
  sed -i "s/tenant: \"one\"/tenant: 'one\"/" "$root/a/deps.yaml"
  run bash "${PORTFOLIO_SCRIPTS:-scripts}/portfolio-graph.sh" --root "$root" --json
  [ "$status" -eq 2 ]
}
