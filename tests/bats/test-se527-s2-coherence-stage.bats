#!/usr/bin/env bats
# SE-527 S2 — Coherence Court: cuatro sub-jueces → coherence-stage-judge (86 → 83).
# Spec: docs/specs/SE-527-recorte-de-agentes-sobrantes.spec.md (AC-S0, AC-S1, AC-S2, AC-S4)

RETIRED=(coherence-factual-judge coherence-objectives-judge coherence-scope-judge coherence-premise-drift-judge)
MODES=(factual scope objectives premise-drift)

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  CHECKER="$REPO_ROOT/tests/se527_retired_refs.py"
  VERIFY="$REPO_ROOT/scripts/judge-routing-verify.sh"
  AGENT="$REPO_ROOT/.opencode/agents/coherence-stage-judge.md"
  ORCH="$REPO_ROOT/.opencode/agents/coherence-court-orchestrator.md"
  TMP="$BATS_TEST_TMPDIR"
}

# check_modes <fichero>: cada modo tiene su sección, su prefijo de hallazgo y su abstención.
check_modes() {
  local f="$1" m
  for m in "${MODES[@]}"; do
    grep -qE "^### Mode: ${m}\$" "$f" || { echo "falta el modo $m"; return 1; }
  done
  for m in CFA CSC COB CPD no-factual-premises-to-verify no-scope-premises-to-verify \
           no-objective-premises-to-verify insufficient-premises-to-detect-drift invalid-mode; do
    grep -q -- "$m" "$f" || { echo "falta $m"; return 1; }
  done
}

@test "AC-S0: los cuatro sub-jueces no tienen fichero y existe el fusionado" {
  for n in "${RETIRED[@]}"; do
    [ ! -e "$REPO_ROOT/.opencode/agents/$n.md" ]
    [ ! -e "$REPO_ROOT/.claude/agents/$n.md" ]
  done
  [ -f "$AGENT" ]
}

@test "AC-S0: ninguna referencia viva a los cuatro sub-jueces" {
  run python3 "$CHECKER" --root "$REPO_ROOT" "${RETIRED[@]}"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "AC-S0 negativo: el comprobador falla si vuelve un nombre retirado" {
  mkdir -p "$TMP/root/.opencode/agents" "$TMP/root/scripts"
  printf 'agent: coherence-scope-judge\n' > "$TMP/root/scripts/x.yaml"
  run python3 "$CHECKER" --root "$TMP/root" coherence-scope-judge
  [ "$status" -eq 1 ]
}

@test "modos: el agente fusionado declara los cuatro modos, ids y abstenciones" {
  run check_modes "$AGENT"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "modos negativo: sin un modo la comprobación falla" {
  sed 's/^### Mode: scope$/### Otra/' "$AGENT" > "$TMP/mutado.md"
  run check_modes "$TMP/mutado.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"falta el modo scope"* ]]
}

@test "AC-S4: mismo nivel, tier, herramientas y allowlist vacía que los sub-jueces" {
  run python3 - "$AGENT" <<'PY'
import sys, yaml
fm = yaml.safe_load(open(sys.argv[1], encoding="utf-8").read().split("---")[1])
assert fm["permission_level"] == "L1", fm["permission_level"]
assert fm["model_tier"] == "mid", fm["model_tier"]
assert sorted(k for k, v in fm["tools"].items() if v) == ["glob", "grep", "read"], fm["tools"]
assert fm["permission.task"]["allowlist"] == []
assert fm["max_context_tokens"] == 8000 and fm["output_max_tokens"] == 500
assert fm["token_budget"]["per_invocation"] == 60000 and fm["maxSteps"] == 15
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "orquestador: despacha solo coherence-stage-judge y nombra los cuatro modos" {
  grep -qF 'allowlist: ["coherence-stage-judge"]' "$ORCH"
  for m in "${MODES[@]}"; do
    grep -qF "mode: $m" "$ORCH"
  done
}

@test "routing: una sola fila para el juez fusionado y el verificador pasa" {
  [ "$(grep -c 'agent: coherence-stage-judge' "$REPO_ROOT/config/judge-routing.yaml")" -eq 1 ]
  run bash "$VERIFY" --strict
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "routing negativo: sin la fila del juez fusionado el verificador falla" {
  grep -v 'agent: coherence-stage-judge' "$REPO_ROOT/config/judge-routing.yaml" > "$TMP/routing.yaml"
  JUDGE_ROUTING_FILE="$TMP/routing.yaml" run bash "$VERIFY"
  [ "$status" -eq 1 ]
  [[ "$output" == *"MISSING ROW: coherence-stage-judge"* ]]
}

@test "AC-S1: CLAUDE.md declara el nº real de agentes (83)" {
  real=$(find "$REPO_ROOT/.opencode/agents" -maxdepth 1 -type f -name '*.md' ! -name README.md | wc -l)
  [ "$real" -eq 83 ]
  grep -q "agents(${real})" "$REPO_ROOT/CLAUDE.md"
  grep -q "Catálogo ${real} agentes" "$REPO_ROOT/CLAUDE.md"
}
