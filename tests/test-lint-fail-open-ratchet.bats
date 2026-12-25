#!/usr/bin/env bats
# nightly: serial (recorre el repo real; otra suite que crea o borra ficheros a la vez lo da por ilegible y sale 2)
# Ref: lección de seguridad L10; contrato del paso «Fail-open» y de su ratchet en scripts/ci-extended-checks.sh.
# Separada de tests/test-lint-fail-open.bats (global): cada test ejecuta ci-extended-checks.sh entero (~3 min
# en CI) y el barrido real ya corre en cada CI. Esta corre cuando la PR la toca y en la nocturna.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d)"
  mkdir -p "$R/scripts"
}
teardown() { rm -rf "$R"; }

@test "r2 P1 corr: ci-extended-checks ejecuta el lint y falla ante un fail-open no congelado" {
  B="$R/cb"; mkdir -p "$B"
  cp "$REPO"/.ci-baseline/*.count "$REPO"/.ci-baseline/*.pct "$B/"
  printf 'Critical hooks: 20 (violations: %s)\n' "$(tr -d '[:space:]' < "$REPO/.ci-baseline/hook-critical-violations.count")" > "$R/hb.md"
  : > "$R/vacia.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/vacia.baseline" \
    run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open (L10)"* ]]
}
_ratchet_env() {
  B="$R/cb"; mkdir -p "$B"
  cp "$REPO"/.ci-baseline/*.count "$REPO"/.ci-baseline/*.pct "$B/"
  printf 'Critical hooks: 20 (violations: %s)\n' "$(tr -d '[:space:]' < "$REPO/.ci-baseline/hook-critical-violations.count")" > "$R/hb.md"
}

# r3 P2 (Codex, PR #1777): la lista base de la PR no puede dar de alta hallazgos nuevos;
# solo puede encoger respecto a la de la rama base.
@test "r3 P2: una entrada nueva en la lista base respecto a la rama base falla el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  cp "$R/base-ref.baseline" "$R/pr.baseline"
  printf 'FO1\tscripts/nuevo.sh\tx=$(cmd || true)\n' >> "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" == *"scripts/nuevo.sh"* ]]
}
@test "r4 P2: duplicar una entrada ya presente en la rama base falla el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  dup=$(grep -E '^FO' "$R/base-ref.baseline" | head -1)
  [ -n "$dup" ]
  cp "$R/base-ref.baseline" "$R/pr.baseline"
  printf '%s\n' "$dup" >> "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
}
@test "r5 P2: con la lista base de la rama base vacía, cualquier entrada de la PR es alta y falla" {
  _ratchet_env
  : > "$R/base-ref.baseline"
  printf 'FOa\nFOb\n' > "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" == *"FOa"* && "$output" == *"FOb"* ]]
}
@test "r6 P2: si el comparador falla (lista de la PR ilegible), el ratchet falla cerrado" {
  _ratchet_env
  printf 'FOa\n' > "$R/base-ref.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/no-existe.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" != *"✅ Fail-open ratchet"* ]]
}
@test "r3 P2: una lista base que solo encoge respecto a la rama base pasa el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  grep -v '^FO' "$R/base-ref.baseline" > "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"✅ Fail-open ratchet"* ]]
}
@test "r3 P2: sin rama base resoluble y con CI=true el ratchet falla cerrado" {
  _ratchet_env
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" CI=true LINT_FAIL_OPEN_BASE_REF=no-existe-ref \
    run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
}
@test "r3 P2: la lista base ausente en la rama base (alta inicial) no falla el ratchet" {
  _ratchet_env
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" CI=true \
    LINT_FAIL_OPEN_BASE_FILE="$R/no-hay" run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"✅ Fail-open ratchet"* ]]
}
