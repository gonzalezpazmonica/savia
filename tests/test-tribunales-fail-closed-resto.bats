#!/usr/bin/env bats
# Auditoría Codex sobre main bc04e00 (tribunales), hallazgos P1 3-6:
# los runners y el agregador de tribunales deben fallar cerrado.
#   3  async-runner: fallo/timeout de juez agregado como PASS
#   4  async-runner: cero jueces sale con código de éxito
#   5  tiered-runner: salida no JSON o juez ausente cuenta como PASS
#   6  recommendation aggregate: sin scores utilizables da PASS

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  # Raíz aislada: los runners derivan ROOT del directorio de su propio guion.
  FAKE="$BATS_TEST_TMPDIR/root"
  mkdir -p "$FAKE/scripts" "$FAKE/.opencode/agents"
  cp "$REPO_ROOT/scripts/tribunal-async-runner.sh" "$FAKE/scripts/"
  cp "$REPO_ROOT/scripts/tribunal-tiered-runner.sh" "$FAKE/scripts/"
  : > "$FAKE/.opencode/agents/j1.md"
  : > "$FAKE/.opencode/agents/j2.md"
}

# ── 3: ERROR y TIMEOUT de un juez no pueden ser PASS ─────────────────────────

@test "async: un juez que termina con error sin imprimir BLOCK bloquea (exit 1)" {
  printf '#!/usr/bin/env bash\necho "algo fallo"\nexit 3\n' > "$FAKE/scripts/run-judge.sh"
  run bash "$FAKE/scripts/tribunal-async-runner.sh" --mode sync j1
  [ "$status" -eq 1 ]
  [[ "$output" != *"VERDICT=PASS"* ]]
  # Un error ordinario se etiqueta ERROR, no TIMEOUT (código real de timeout).
  [[ "$output" =~ j1[[:space:]]+ERROR ]]
  [[ "$output" != *"timed out"* ]]
}

@test "async: un juez que agota el timeout bloquea (exit 1)" {
  printf '#!/usr/bin/env bash\nsleep 5\n' > "$FAKE/scripts/run-judge.sh"
  run bash "$FAKE/scripts/tribunal-async-runner.sh" --mode sync --timeout 1 j1
  [ "$status" -eq 1 ]
  [[ "$output" != *"VERDICT=PASS"* ]]
  # El código 124 de timeout debe conservarse: etiqueta TIMEOUT, no ERROR.
  [[ "$output" =~ j1[[:space:]]+TIMEOUT ]]
}

@test "async: un resultado desconocido o ERROR en el agregador bloquea" {
  mkdir -p "$BATS_TEST_TMPDIR/res"
  echo ERROR > "$BATS_TEST_TMPDIR/res/result-e"
  echo 1 > "$BATS_TEST_TMPDIR/res/time-e"
  cat > "$BATS_TEST_TMPDIR/w.sh" <<EOF
set -uo pipefail
TRIBUNAL_SOURCED=1
source "$FAKE/scripts/tribunal-async-runner.sh"
TMPDIR_RUN="$BATS_TEST_TMPDIR/res"
aggregate_results e g
EOF
  run bash "$BATS_TEST_TMPDIR/w.sh"
  [ "$status" -eq 1 ]
}

@test "async: un juez que imprime PASS limpio sigue pasando (control)" {
  printf '#!/usr/bin/env bash\necho ok\nexit 0\n' > "$FAKE/scripts/run-judge.sh"
  run bash "$FAKE/scripts/tribunal-async-runner.sh" --mode sync j1
  [ "$status" -eq 0 ]
  [[ "$output" == *"VERDICT=PASS"* ]]
}

# ── 4: cero jueces no es éxito ───────────────────────────────────────────────

@test "async: sin jueces sale con 3 (no evaluable), nunca 0" {
  run bash "$FAKE/scripts/tribunal-async-runner.sh"
  [ "$status" -eq 3 ]
  [[ "$output" != *"VERDICT=PASS"* ]]
}

# ── 5: tiered, JSON inválido y juez ausente ──────────────────────────────────

@test "tiered: un juez con salida no JSON y código 0 produce VETO (exit 1)" {
  printf '#!/usr/bin/env bash\necho "esto no es json"\nexit 0\n' > "$FAKE/scripts/run-judge.sh"
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: JSON válido pero con otro nombre de juez produce VETO (exit 1)" {
  printf '#!/usr/bin/env bash\necho "{\\"judge\\":\\"impostor\\",\\"score\\":90,\\"veto\\":false,\\"confidence\\":0.9}"\n' > "$FAKE/scripts/run-judge.sh"
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: un veto no booleano (cadena) produce VETO aun con confianza baja" {
  printf '#!/usr/bin/env bash\necho "{\\"judge\\":\\"$1\\",\\"score\\":90,\\"veto\\":\\"false\\",\\"confidence\\":0.1}"\n' > "$FAKE/scripts/run-judge.sh"
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: confianza NaN con veto true produce VETO (no neutraliza el veto)" {
  printf '#!/usr/bin/env bash\necho "{\\"judge\\":\\"$1\\",\\"score\\":90,\\"veto\\":true,\\"confidence\\":NaN}"\n' > "$FAKE/scripts/run-judge.sh"
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: un juez de tier 1 sin fichero de resultado produce VETO (exit 1)" {
  # El juez de tier 1 deja el directorio temporal sin escritura: ni su salida
  # ni su código de resultado llegan a disco, como si el subproceso hubiera muerto.
  mkdir -p "$BATS_TEST_TMPDIR/tmpd"
  cat > "$FAKE/scripts/run-judge.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "j2" ]]; then chmod -R a-w "$TMPDIR"/tmp.* 2>/dev/null; fi
echo "{\"judge\":\"$1\",\"score\":90,\"veto\":false,\"confidence\":0.9}"
EOF
  run env TMPDIR="$BATS_TEST_TMPDIR/tmpd" SAVIA_TIERED_TRIBUNAL=on \
    bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  chmod -R u+w "$BATS_TEST_TMPDIR/tmpd" 2>/dev/null || true
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: un juez ausente (sin guion ni agente) produce VETO (exit 1)" {
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges inexistente --tier1-judges j2
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: un juez ausente en tier 1 produce VETO (exit 1)" {
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges inexistente
  [ "$status" -eq 1 ]
  [[ "$output" == *'"verdict": "VETO"'* ]]
}

@test "tiered: jueces con JSON válido sin veto siguen dando PASS (control)" {
  printf '#!/usr/bin/env bash\necho "{\\"judge\\":\\"$1\\",\\"score\\":90,\\"veto\\":false,\\"confidence\\":0.9}"\n' > "$FAKE/scripts/run-judge.sh"
  run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
    --tribunal court --tier0-judges j1 --tier1-judges j2
  [ "$status" -eq 0 ]
  [[ "$output" == *'"verdict": "PASS"'* ]]
}

@test "tiered: un veredicto sin veto o sin confidence numérica produce VETO" {
  local full body
  for full in '{"judge":"%s"}' '{"judge":"%s","veto":false}' '{"judge":"%s","confidence":0.9}' \
    '{"judge":"%s","veto":false,"confidence":"0.9"}' '{"judge":"%s","veto":false,"confidence":true}'; do
    body="${full//%s/\$1}"
    printf '#!/usr/bin/env bash\ncat <<JSON\n%s\nJSON\n' "$body" > "$FAKE/scripts/run-judge.sh"
    run env SAVIA_TIERED_TRIBUNAL=on bash "$FAKE/scripts/tribunal-tiered-runner.sh" \
      --tribunal court --tier0-judges j1 --tier1-judges j2
    [ "$status" -eq 1 ]
    [[ "$output" == *'"verdict": "VETO"'* ]]
  done
}

# ── 6: recommendation aggregate sin scores utilizables ───────────────────────

@test "recommendation aggregate: cuatro JSON sin score no dan PASS" {
  AGG="$REPO_ROOT/scripts/recommendation-tribunal/aggregate.sh"
  D="$BATS_TEST_TMPDIR"
  for n in a b c d; do
    printf '{"judge":"j-%s"}\n' "$n" > "$D/$n.json"
  done
  run bash "$AGG" --judges "$D/a.json" "$D/b.json" "$D/c.json" "$D/d.json"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"verdict":"PASS"'* ]]
}

@test "recommendation aggregate: scores no numéricos no cuentan como válidos" {
  AGG="$REPO_ROOT/scripts/recommendation-tribunal/aggregate.sh"
  D="$BATS_TEST_TMPDIR"
  for n in a b c d; do
    printf '{"judge":"j-%s","score":"alto","veto":false,"confidence":0.9}\n' "$n" > "$D/$n.json"
  done
  run bash "$AGG" --judges "$D/a.json" "$D/b.json" "$D/c.json" "$D/d.json"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"verdict":"PASS"'* ]]
}

@test "recommendation aggregate: scores fuera de 0-100 no cuentan como válidos" {
  AGG="$REPO_ROOT/scripts/recommendation-tribunal/aggregate.sh"
  D="$BATS_TEST_TMPDIR"
  for n in a b c d; do
    printf '{"judge":"j-%s","score":5000,"veto":false,"confidence":0.9}\n' "$n" > "$D/$n.json"
  done
  run bash "$AGG" --judges "$D/a.json" "$D/b.json" "$D/c.json" "$D/d.json"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"verdict":"PASS"'* ]]
}

@test "recommendation aggregate: un score fuera de rango no infla el consenso" {
  AGG="$REPO_ROOT/scripts/recommendation-tribunal/aggregate.sh"
  D="$BATS_TEST_TMPDIR"
  for n in a b c; do
    printf '{"judge":"j-%s","score":10,"veto":false,"confidence":0.9}\n' "$n" > "$D/$n.json"
  done
  printf '{"judge":"j-d","score":500,"veto":false,"confidence":0.9}\n' > "$D/d.json"
  run bash "$AGG" --judges "$D/a.json" "$D/b.json" "$D/c.json" "$D/d.json"
  [[ "$output" != *'"verdict":"PASS"'* ]]
  [[ "$output" != *'"consensus":132'* ]]
}

@test "recommendation aggregate: con scores válidos sigue dando PASS (control)" {
  AGG="$REPO_ROOT/scripts/recommendation-tribunal/aggregate.sh"
  D="$BATS_TEST_TMPDIR"
  for n in a b c d; do
    printf '{"judge":"j-%s","score":90,"veto":false,"confidence":0.9}\n' "$n" > "$D/$n.json"
  done
  run bash "$AGG" --judges "$D/a.json" "$D/b.json" "$D/c.json" "$D/d.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"verdict":"PASS"'* ]]
}
