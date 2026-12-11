#!/usr/bin/env bats
# test-se251-pre-tribunal-gates.bats — SE-251: deterministic pre-tribunal gates tests
#
# Acceptance criteria from SE-251:
# 1. Script exists and is executable
# 2. set -uo pipefail present
# 3. --help exits 0
# 4. --decision missing exits 1
# 5. spec_status=PROPOSED -> G1 BLOCK (exit 1)
# 6. spec_status=APPROVED -> no G1 block
# 7. risk_score=0.9 -> G3 BLOCK (exit 1) with RISK_GATE_THRESHOLD=0.8
# 8. risk_score=0.5 -> no G3 block
# 9. source_branch=feature/foo target=main -> G4 BLOCK (exit 1)
# 10. source_branch=nido/se248 target=main -> no G4 block
# 11. PRETRIBUNAL_GATES_ENABLED=false -> always exit 0
# 12. Unknown decision type -> SKIP (exit 2)
# 13. JSON output has "gate" and "verdict" fields
# 14. PASS output has verdict=PASS

SCRIPT="scripts/pre-tribunal-gates.sh"

load "fixtures/fake-gh"

setup() {
  cd "${BATS_TEST_DIRNAME}/.."
  # Los tests de G1/G3/G4 usan el savia-env.sh real: necesitan una revisora
  # resuelta para no detenerse en G2. Sin ella, savia-env devuelve el centinela
  # @local-user, que G2 trata como «sin revisora» y bloquea. G2 no cree a la variable
  # SAVIA_AUTONOMOUS_REVIEWER (la puede prefijar un agente): la revisora de prueba va en
  # el ~/.savia/preferences.yaml de una persona de prueba (700/600).
  export HOME="$BATS_TEST_TMPDIR/persona"
  mkdir -p "$HOME/.savia"; chmod 700 "$HOME/.savia"
  printf 'autonomous_reviewer: "@revisora-de-prueba"\n' > "$HOME/.savia/preferences.yaml"
  chmod 600 "$HOME/.savia/preferences.yaml"
  unset SAVIA_AUTONOMOUS_REVIEWER AUTONOMOUS_REVIEWER SAVIA_AGENT_IDENTITY
  # G2 valida la revisora contra GitHub (permiso write/maintain/admin), no contra el fichero.
  # Sin red real: gh falso (tests/fixtures/fake-gh.bash).
  fake_gh_install
  fake_gh_perm revisora-de-prueba write
  # La puerta real no lee variables que cambien qué se ejecuta: se prueba una copia con el gh falso
  # en sus rutas fijas (fixtures/fake-gh.bash, g2_make_gate).
  g2_make_gate "$BATS_TEST_TMPDIR/gate0"
  G2_GATE0="$GATE_COPIA"
  SCRIPT="$G2_GATE0"
}

# ── Structure tests ──────────────────────────────────────────────────────────

@test "SE-251-T01: script exists and is executable" {
  [[ -f "$SCRIPT" ]]
  [[ -x "$SCRIPT" ]]
}

@test "SE-251-T02: set -uo pipefail is present" {
  grep -q "set -uo pipefail" "$SCRIPT"
}

# ── Invocation tests ─────────────────────────────────────────────────────────

@test "SE-251-T03: --help exits 0" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
}

@test "SE-251-T04: --decision missing exits 1" {
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
}

# ── G1: Spec Approval Gate ───────────────────────────────────────────────────

@test "SE-251-T05: spec_status=PROPOSED -> G1 BLOCK" {
  run bash "$SCRIPT" --decision merge \
    --context '{"spec_status":"PROPOSED","source_branch":"nido/test","target_branch":"main"}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"G1"* ]]
  [[ "$output" == *"BLOCK"* ]]
}

@test "SE-251-T06: spec_status=APPROVED -> no G1 block" {
  run bash "$SCRIPT" --decision merge \
    --context '{"spec_status":"APPROVED","source_branch":"nido/test","target_branch":"main"}'
  # Must not produce a G1 BLOCK (may still PASS or block on other gates)
  [[ "$output" != *'"gate":"G1"'* ]] || [[ "$output" != *"BLOCK"* ]]
}

# ── G3: Risk Score Gate ──────────────────────────────────────────────────────

@test "SE-251-T07: risk_score=0.9 -> G3 BLOCK with threshold=0.8" {
  run env RISK_GATE_THRESHOLD=0.8 bash "$SCRIPT" --decision deploy \
    --context '{"risk_score":0.9}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"G3"* ]]
  [[ "$output" == *"BLOCK"* ]]
}

@test "SE-251-T08: risk_score=0.5 -> no G3 block" {
  run env RISK_GATE_THRESHOLD=0.8 bash "$SCRIPT" --decision deploy \
    --context '{"risk_score":0.5}'
  # Must not block on G3
  [[ "$output" != *'"gate":"G3"'* ]] || [[ "$output" != *"BLOCK"* ]]
  [ "$status" -ne 1 ] || [[ "$output" != *"G3"* ]]
}

# ── G4: Branch Safety Gate ───────────────────────────────────────────────────

@test "SE-251-T09: source_branch=feature/foo target=main -> G4 BLOCK" {
  run bash "$SCRIPT" --decision merge \
    --context '{"spec_status":"APPROVED","source_branch":"feature/foo","target_branch":"main"}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"G4"* ]]
  [[ "$output" == *"BLOCK"* ]]
}

@test "SE-251-T10: source_branch=nido/se248 target=main -> no G4 block" {
  run bash "$SCRIPT" --decision merge \
    --context '{"spec_status":"APPROVED","source_branch":"nido/se248","target_branch":"main"}'
  # Must not produce a G4 BLOCK
  if [ "$status" -eq 1 ]; then
    [[ "$output" != *'"gate":"G4"'* ]]
  fi
}

# ── Environment gates ────────────────────────────────────────────────────────

@test "SE-251-T11: PRETRIBUNAL_GATES_ENABLED=false -> always exit 0" {
  run env PRETRIBUNAL_GATES_ENABLED=false bash "$SCRIPT" --decision merge \
    --context '{"spec_status":"PROPOSED","risk_score":0.99,"source_branch":"feature/x","target_branch":"main"}'
  [ "$status" -eq 0 ]
}

@test "SE-251-T12: unknown decision type -> SKIP exit 2" {
  run bash "$SCRIPT" --decision unknown-type
  [ "$status" -eq 2 ]
  [[ "$output" == *"SKIP"* ]]
}

# ── JSON output structure ────────────────────────────────────────────────────

@test "SE-251-T13: JSON output contains 'gate' and 'verdict' fields" {
  run bash "$SCRIPT" --decision deploy \
    --context '{"risk_score":0.9}'
  [[ "$output" == *'"gate"'* ]]
  [[ "$output" == *'"verdict"'* ]]
}

@test "SE-251-T14: PASS output has verdict=PASS" {
  run bash "$SCRIPT" --decision deploy \
    --context '{"risk_score":0.1}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'"verdict":"PASS"'* ]]
}

# ── Comportamiento: precedencia de gates, fronteras y JSON exacto ─────────
# Se ejecuta desde un directorio temporal. La puerta lee savia-env.sh junto a
# sí misma (no relativo al cwd), así que para controlar la revisora con un stub
# se ejecuta una copia de la puerta con el stub al lado. Sin argumento se usa la
# puerta real con el savia-env.sh real (revisora del entorno, ver setup).

OWNER_T="org-test"; REPO_T="repo-test"
_origin_url() { printf 'https://%s/%s/%s.git' github.com "$OWNER_T" "$REPO_T"; }

_w() {  # _w [reviewer]  → cwd aislado; con argumento, copia de la puerta + stub de savia-env
  W="$BATS_TEST_TMPDIR/w"; rm -rf "$W"; mkdir -p "$W/scripts"; cd "$W"
  ABS="$G2_GATE0"
  if [[ $# -gt 0 ]]; then
    g2_make_gate "$W"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "$1" > "$W/scripts/savia-env.sh"
    ABS="$W/scripts/pre-tribunal-gates.sh"
    # La revisora del stub es colaboradora con write en el gh falso si su handle es válido.
    local h="${1//[[:space:]\"\']/}"; h="${h#@}"
    if [[ "$h" =~ ^[A-Za-z0-9-]+$ ]]; then fake_gh_perm "$h" write; fi
  fi
}

_g() { bash "$ABS" "$@"; }
_gate() { echo "$output" | jq -r .gate; }
_verd() { echo "$output" | jq -r .verdict; }

@test "args: bandera desconocida sale 1 con 'Unknown arg' en stderr" {
  _w
  run _g --raro
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unknown arg: --raro"* ]]
}

@test "args: --help muestra uso y sale 0 sin exigir --decision" {
  _w
  run _g -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: pre-tribunal-gates.sh"* ]]
}

@test "args: sin --decision el error es explícito" {
  _w
  run _g --context '{}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"--decision is required"* ]]
}

@test "salida PASS: JSON exacto con escalate_to none" {
  _w
  run _g --decision deploy --context '{"risk_score":0.1}'
  [ "$status" -eq 0 ]
  [ "$output" = '{"gate":"ALL","verdict":"PASS","reason":"all gates passed","escalate_to":"none"}' ]
}

@test "salida BLOCK: escalate_to human" {
  _w
  run _g --decision deploy --context '{"risk_score":0.95}'
  [ "$status" -eq 1 ]
  [ "$(echo "$output" | jq -r .escalate_to)" = "human" ]
}

@test "decisión desconocida: SKIP con verdict y escalate_to none, aun con contexto malo" {
  _w
  run _g --decision release --context '{"risk_score":0.99}'
  [ "$status" -eq 2 ]
  [ "$(_gate)" = "SKIP" ]
  [ "$(_verd)" = "SKIP" ]
  [ "$(echo "$output" | jq -r .escalate_to)" = "none" ]
  [[ "$output" == *"'release' not classified"* ]]
}

@test "las tres decisiones críticas se evalúan (merge, deploy, devops)" {
  _w
  for d in merge deploy devops; do
    run _g --decision "$d" --context '{"spec_status":"APPROVED","risk_score":0.99}'
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G3" ]
  done
}

@test "deshabilitado: PASS con gate ALL y razón, aunque la decisión sea desconocida" {
  _w
  PRETRIBUNAL_GATES_ENABLED=false run _g --decision cualquiera
  [ "$status" -eq 0 ]
  [ "$(_gate)" = "ALL" ]
  [[ "$output" == *"disabled via PRETRIBUNAL_GATES_ENABLED=false"* ]]
}

@test "G1: DRAFT, NONE y PROPOSED bloquean un merge; la razón cita el estado" {
  _w
  for st in DRAFT NONE PROPOSED; do
    run _g --decision merge --context "{\"spec_status\":\"$st\"}"
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G1" ]
    [[ "$output" == *"spec_status=$st"* ]]
  done
}

@test "G1: APPROVED e IMPLEMENTED pasan" {
  _w
  for st in APPROVED IMPLEMENTED; do
    run _g --decision merge --context "{\"spec_status\":\"$st\"}"
    [ "$status" -eq 0 ]
  done
}

@test "G1: un estado desconocido bloquea (solo APPROVED/IMPLEMENTED pasan)" {
  _w
  run _g --decision merge --context '{"spec_status":"WEIRD"}'
  [ "$status" -eq 1 ]
  [ "$(_gate)" = "G1" ]
}

@test "G1: solo aplica a merge, no a deploy" {
  _w
  run _g --decision deploy --context '{"spec_status":"PROPOSED"}'
  [ "$status" -eq 0 ]
}

@test "G1: SPEC_GATE_ENABLED=false lo desactiva" {
  _w
  SPEC_GATE_ENABLED=false run _g --decision merge --context '{"spec_status":"PROPOSED"}'
  [ "$status" -eq 0 ]
}

@test "G1: sin spec_status en el contexto bloquea un merge" {
  _w
  run _g --decision merge --context '{}'
  [ "$status" -eq 1 ]
  [ "$(_gate)" = "G1" ]
}

@test "G2: stub con revisor válido deja pasar" {
  _w "alguien"
  run _g --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "G2: revisor vacío o con comillas vacías bloquea" {
  for r in "" '""' "''"; do
    _w "$r"
    run _g --decision deploy --context '{}'
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G2" ]
    [[ "$output" == *"AUTONOMOUS_REVIEWER unresolvable"* ]]
  done
}

@test "G2: el centinela @local-user es «sin revisora» y bloquea" {
  for r in "@local-user" '"@local-user"' " @local-user "; do
    _w "$r"
    run _g --decision deploy --context '{}'
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G2" ]
    [[ "$output" == *"AUTONOMOUS_REVIEWER unresolvable"* ]]
  done
}

@test "G2: un handle que solo contiene local-user no es el centinela y pasa" {
  _w "@local-user-2"
  run _g --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "G2: con el savia-env.sh real y sin revisora configurada, bloquea" {
  _w
  mkdir -p "$BATS_TEST_TMPDIR/home"
  run env -u SAVIA_AUTONOMOUS_REVIEWER -u AUTONOMOUS_REVIEWER HOME="$BATS_TEST_TMPDIR/home" \
    bash "$ABS" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(_gate)" = "G2" ]
}

# P1 de la revisión de Codex (#1771): un agente puede prefijar la variable al invocar la puerta.
# G2 solo cree a un origen autenticable: ~/.savia/preferences.yaml de la persona (700/600).
@test "G2 P1: SAVIA_AUTONOMOUS_REVIEWER prefijada por quien invoca la puerta no la satisface" {
  _w
  cp "${BATS_TEST_DIRNAME}/../scripts/savia-env.sh" "$W/scripts/"
  cp -r "${BATS_TEST_DIRNAME}/../scripts/lib" "$W/scripts/"
  mkdir -p "$BATS_TEST_TMPDIR/home"
  run env -u AUTONOMOUS_REVIEWER HOME="$BATS_TEST_TMPDIR/home" SAVIA_AUTONOMOUS_REVIEWER="@suplantada" \
    bash "$ABS" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(_gate)" = "G2" ]
}

@test "G2 P1: la revisora de ~/.savia/preferences.yaml de la persona sí la satisface" {
  _w
  cp "${BATS_TEST_DIRNAME}/../scripts/savia-env.sh" "$W/scripts/"
  cp -r "${BATS_TEST_DIRNAME}/../scripts/lib" "$W/scripts/"
  local h="$BATS_TEST_TMPDIR/home"
  mkdir -p "$h/.savia"; chmod 700 "$h/.savia"
  printf 'autonomous_reviewer: "@ana"\n' > "$h/.savia/preferences.yaml"; chmod 600 "$h/.savia/preferences.yaml"
  git -C "$W" init -q; git -C "$W" remote add origin "$(_origin_url)"; fake_gh_perm ana write
  run env -u AUTONOMOUS_REVIEWER -u SAVIA_AUTONOMOUS_REVIEWER HOME="$h" \
    bash "$ABS" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "G2: sin savia-env.sh el gate no se evalúa" {
  _w
  run _g --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "orden de gates: G1 antes que G2, G2 antes que G3, G3 antes que G4" {
  _w '""'
  run _g --decision merge --context '{"spec_status":"DRAFT","risk_score":0.99,"source_branch":"x","target_branch":"main"}'
  [ "$(_gate)" = "G1" ]
  run _g --decision merge --context '{"spec_status":"APPROVED","risk_score":0.99,"source_branch":"x","target_branch":"main"}'
  [ "$(_gate)" = "G2" ]
  _w "ok"
  run _g --decision merge --context '{"spec_status":"APPROVED","risk_score":0.99,"source_branch":"x","target_branch":"main"}'
  [ "$(_gate)" = "G3" ]
  run _g --decision merge --context '{"spec_status":"APPROVED","risk_score":0.1,"source_branch":"x","target_branch":"main"}'
  [ "$(_gate)" = "G4" ]
}

@test "G3: frontera estricta, igual al umbral pasa y justo por encima bloquea" {
  _w
  run _g --decision deploy --context '{"risk_score":0.8}'
  [ "$status" -eq 0 ]
  run _g --decision deploy --context '{"risk_score":0.81}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"risk_score=0.81 > threshold=0.8"* ]]
}

@test "G3: RISK_GATE_THRESHOLD se respeta" {
  _w
  RISK_GATE_THRESHOLD=0.3 run _g --decision deploy --context '{"risk_score":0.5}'
  [ "$status" -eq 1 ]
  RISK_GATE_THRESHOLD=0.95 run _g --decision deploy --context '{"risk_score":0.9}'
  [ "$status" -eq 0 ]
}

@test "G3: risk_score como cadena entre comillas también se evalúa" {
  _w
  run _g --decision deploy --context '{"risk_score":"0.99"}'
  [ "$status" -eq 1 ]
  [ "$(_gate)" = "G3" ]
}

@test "G3: sin risk_score no bloquea; aplica también a merge y devops" {
  _w
  run _g --decision devops --context '{}'
  [ "$status" -eq 0 ]
  run _g --decision devops --context '{"risk_score":0.9}'
  [ "$status" -eq 1 ]
}

@test "G4: ramas agent/, nido/ y hotfix/ pueden ir a main, develop y master" {
  _w
  for src in agent/x nido/y hotfix/z; do
    for tgt in main develop master; do
      run _g --decision merge --context "{\"spec_status\":\"APPROVED\",\"source_branch\":\"$src\",\"target_branch\":\"$tgt\"}"
      [ "$status" -eq 0 ]
    done
  done
}

@test "G4: rama humana a main, develop o master bloquea y la razón cita ambas" {
  _w
  for tgt in main develop master; do
    run _g --decision merge --context "{\"spec_status\":\"APPROVED\",\"source_branch\":\"feature/x\",\"target_branch\":\"$tgt\"}"
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G4" ]
    [[ "$output" == *"source_branch=feature/x"* ]]
    [[ "$output" == *"unsafe merge to $tgt"* ]]
  done
}

@test "G4: el prefijo se ancla al inicio (xagent/ no vale)" {
  _w
  run _g --decision merge --context '{"spec_status":"APPROVED","source_branch":"xagent/a","target_branch":"main"}'
  [ "$status" -eq 1 ]
}

@test "G4: destino que no es principal no bloquea" {
  _w
  run _g --decision merge --context '{"spec_status":"APPROVED","source_branch":"feature/x","target_branch":"release"}'
  [ "$status" -eq 0 ]
}

@test "G4: sin una de las dos ramas no se evalúa; y no aplica a deploy" {
  _w
  run _g --decision merge --context '{"spec_status":"APPROVED","target_branch":"main"}'
  [ "$status" -eq 0 ]
  run _g --decision merge --context '{"spec_status":"APPROVED","source_branch":"feature/x"}'
  [ "$status" -eq 0 ]
  run _g --decision deploy --context '{"source_branch":"feature/x","target_branch":"main"}'
  [ "$status" -eq 0 ]
}

# ── Barrido Python 2026-11-27: risk_score nunca entra como código Python ─────

@test "G3: un risk_score con comillas no ejecuta código (inyección en python3 -c)" {
  sentinel="$BATS_TEST_TMPDIR/pwned-g3"
  ctx=$(SENT="$sentinel" python3 -c 'import os; print("{\"risk_score\":\"0\x27)*0+0*len(str(__import__(\x27pathlib\x27).Path(\x27%s\x27).touch()))+float(\x270\"}" % os.environ["SENT"])')
  run env RISK_GATE_THRESHOLD=0.8 bash "$SCRIPT" --decision deploy --context "$ctx"
  [ ! -e "$sentinel" ]
}

@test "G3: el umbral con comillas tampoco se evalúa como código" {
  sentinel="$BATS_TEST_TMPDIR/pwned-g3-umbral"
  thr=$(SENT="$sentinel" python3 -c 'import os; print("0\x27)*0+__import__(\x27os\x27).system(\x27touch %s\x27)+float(\x270" % os.environ["SENT"])')
  run env RISK_GATE_THRESHOLD="$thr" bash "$SCRIPT" --decision deploy --context '{"risk_score":0.5}'
  [ ! -e "$sentinel" ]
}

@test "G3: tras el arreglo la comparación numérica sigue igual (0.9 bloquea, 0.5 no)" {
  run env RISK_GATE_THRESHOLD=0.8 bash "$SCRIPT" --decision deploy --context '{"risk_score":0.9}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"G3"* ]]
  run env RISK_GATE_THRESHOLD=0.8 bash "$SCRIPT" --decision deploy --context '{"risk_score":0.5}'
  [[ "$output" != *'"gate":"G3"'* ]]
}

# ── G3 falla cerrado (barrido Python, hallazgo fuera de clase) ──────────────

@test "G3 fail-closed: risk_score no numérico bloquea" {
  _w
  for v in '"alto"' 'null' '"NaN"' '"inf"' '[0.9]' '""' 'true'; do
    run _g --decision deploy --context "{\"risk_score\":$v}"
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G3" ]
    [ "$(_verd)" = "BLOCK" ]
    [[ "$output" == *"no numérico"* ]]
  done
}

@test "G3 fail-closed: umbral no numérico bloquea si hay risk_score" {
  _w
  for t in abc nan inf 0.8x; do
    RISK_GATE_THRESHOLD="$t" run _g --decision deploy --context '{"risk_score":0.1}'
    [ "$status" -eq 1 ]
    [ "$(_gate)" = "G3" ]
    [[ "$output" == *"RISK_GATE_THRESHOLD"* ]]
  done
}

@test "G3 fail-closed: números válidos siguen funcionando" {
  _w
  run _g --decision deploy --context '{"risk_score": 0}'
  [ "$status" -eq 0 ]
  run _g --decision deploy --context '{"risk_score":1e-3}'
  [ "$status" -eq 0 ]
  run _g --decision deploy --context '{"risk_score":-0.2}'
  [ "$status" -eq 0 ]
  run _g --decision deploy --context '{"risk_score":9E-1}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"> threshold"* ]]
}
