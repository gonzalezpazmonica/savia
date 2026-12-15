#!/usr/bin/env bats
# Motor del auditor de tests: un @test sin ninguna sentencia que pueda fallar es vacío (V4)
# y un fichero con alguno no se certifica.
# Ref: docs/specs/SE-456-test-vacuity-evidence-criteria.spec.md
# Auditoría externa Codex 2026-12-15, hallazgo P1 «El auditor certifica tests sin aserciones».
# SCRIPT="scripts/test-auditor-engine.py"
SCRIPT="scripts/test-auditor-engine.py"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  cd "$REPO_ROOT"
  FX="$BATS_TEST_TMPDIR/fx"
  mkdir -p "$FX/tests"
}


# Fichero con N tests vacíos: cuerpo `:` o solo `echo`.
empty_suite() {
  local f="$FX/tests/vacio.bats"
  printf '#!/usr/bin/env bats\n# SPEC-456 set -uo pipefail mktemp TMPDIR\nsetup() { :; }\nteardown() { :; }\n' > "$f"
  chmod +x "$f"
  local i
  for i in $(seq 1 12); do
    printf '@test "caso %s" {\n  echo "hola"\n}\n' "$i" >> "$f"
  done
  for i in 1 2 3 4; do
    printf '@test "error empty %s" {\n  echo "hola"\n}\n' "$i" >> "$f"
  done
  printf '@test "una linea" { :; }\n' >> "$f"
  printf '@test "sin cuerpo" {\n}\n' >> "$f"
  echo "$f"
}

@test "V4: tests sin sentencia que pueda fallar se detectan" {
  f="$(empty_suite)"
  run python3 "$SCRIPT" "$f" "$FX"
  [ "$status" -eq 0 ]
  n=$(printf '%s' "$output" | python3 -c 'import json,sys; print(sum(1 for v in json.load(sys.stdin)["vacuity"] if v["kind"]=="V4"))')
  [ "$n" -eq 18 ]
}

@test "V4: un fichero con tests vacíos no se certifica aunque el total suba de 80" {
  f="$(empty_suite)"
  run python3 "$SCRIPT" "$f" "$FX"
  [ "$status" -eq 0 ]
  c=$(printf '%s' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["certified"])')
  [ "$c" = "False" ]
}

@test "V4: --vacuity-scan lista los tests vacíos" {
  empty_suite >/dev/null
  run python3 "$SCRIPT" --vacuity-scan "$FX"
  [ "$status" -eq 0 ]
  n=$(printf '%s' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["count"])')
  [ "$n" -eq 18 ]
}

@test "V4 (negativo): tests con aserción real no se marcan" {
  f="$FX/tests/bueno.bats"
  printf '@test "ok" {\n  run echo hola\n  [ "$status" -eq 0 ]\n  [[ "$output" == *hola* ]]\n}\n@test "uno" { [ -f /etc/passwd ]; }\n@test "llama" {\n  mi_funcion arg\n}\n' > "$f"
  run python3 "$SCRIPT" "$f" "$FX"
  [ "$status" -eq 0 ]
  n=$(printf '%s' "$output" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["vacuity"]))')
  [ "$n" -eq 0 ]
}

# ── audit-test-quality.sh: el nivel no se infiere de la extensión ─────────────

@test "audit-test-quality: un .bats de hooks sin aserciones no cuenta como test real" {
  mkdir -p "$FX/scripts" "$FX/tests/hooks"
  cp scripts/audit-test-quality.sh scripts/test-auditor-engine.py "$FX/scripts/"
  printf '#!/usr/bin/env bats\n@test "does nothing" { :; }\n' > "$FX/tests/hooks/nada.bats"
  printf '#!/usr/bin/env bats\n@test "afirma" {\n  run echo hola\n  [ "$status" -eq 0 ]\n  [[ "$output" == *hola* ]]\n}\n' > "$FX/tests/hooks/bueno.bats"
  run bash "$FX/scripts/audit-test-quality.sh" --detail
  [ "$status" -eq 0 ]
  [[ "$output" == *"L0  nada.bats"* ]]
  [[ "$output" == *"L3  bueno.bats"* ]]
  run bash "$FX/scripts/audit-test-quality.sh" --summary
  [[ "$output" == *"Real tests (L2+L3): 1 / 2"* ]]
}

@test "audit-test-quality: un .bats de hooks cuyo único test solo hace run (V2) no cuenta como test real" {
  mkdir -p "$FX/scripts" "$FX/tests/hooks"
  cp scripts/audit-test-quality.sh scripts/test-auditor-engine.py "$FX/scripts/"
  printf '#!/usr/bin/env bats\n@test "solo run" {\n  run echo hola\n}\n' > "$FX/tests/hooks/solo-run.bats"
  printf '#!/usr/bin/env bats\n@test "afirma" {\n  run echo hola\n  [ "$status" -eq 0 ]\n  [[ "$output" == *hola* ]]\n}\n' > "$FX/tests/hooks/bueno.bats"
  run bash "$FX/scripts/audit-test-quality.sh" --detail
  [ "$status" -eq 0 ]
  [[ "$output" == *"L0  solo-run.bats"* ]]
  [[ "$output" == *"L3  bueno.bats"* ]]
}

@test "audit-test-quality: un .bats de hooks con un test real y otro vacío no cuenta como test real" {
  mkdir -p "$FX/scripts" "$FX/tests/hooks"
  cp scripts/audit-test-quality.sh scripts/test-auditor-engine.py "$FX/scripts/"
  printf '#!/usr/bin/env bats\n@test "real" {\n  run echo hola\n  [ "$status" -eq 0 ]\n  [[ "$output" == *hola* ]]\n}\n@test "vacio" { :; }\n' > "$FX/tests/hooks/mixto.bats"
  run bash "$FX/scripts/audit-test-quality.sh" --detail
  [ "$status" -eq 0 ]
  [[ "$output" == *"L0  mixto.bats"* ]]
}
