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
  # El verificador deduce la raíz del directorio actual si no se le dice.
  export PROJECT_ROOT="$REPO_ROOT"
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
  printf 'agent: %s\n' "${RETIRED[2]}" > "$TMP/root/scripts/x.yaml"
  run python3 "$CHECKER" --root "$TMP/root" "${RETIRED[2]}"
  [ "$status" -eq 1 ]
}

@test "AC-S0 negativo: el comprobador ve los retirados en una lista en prosa con comas" {
  mkdir -p "$TMP/root/.opencode/agents" "$TMP/root/docs"
  # Forma exacta del árbol de decisión: viñeta con comas y último nombre en la línea siguiente.
  printf -- '- %s, %s, %s,\n  %s.\n' "${RETIRED[@]}" > "$TMP/root/docs/arbol.md"
  run python3 "$CHECKER" --root "$TMP/root" "${RETIRED[@]}"
  echo "$output"
  [ "$status" -eq 1 ]
  for n in "${RETIRED[@]}"; do
    [[ "$output" == *"'$n'"* ]]
  done
}

@test "AC-S0 límite: una palabra común entre comas en prosa no es referencia" {
  mkdir -p "$TMP/root/.opencode/agents" "$TMP/root/docs"
  printf 'Un proceso paso-a-paso, reconciler, y poco más.\n' > "$TMP/root/docs/prosa.md"
  run python3 "$CHECKER" --root "$TMP/root" reconciler
  echo "$output"
  [ "$status" -eq 0 ]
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

@test "arnés: los casos de routing no dependen del directorio de lanzamiento" {
  cd "$TMP"
  run env -u PROJECT_ROOT bats -f '^routing' "$BATS_TEST_FILENAME"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^ok ' <<<"$output")" -eq 2 ]
}

@test "AC-S1: CLAUDE.md declara el nº real de agentes (83)" {
  real=$(find "$REPO_ROOT/.opencode/agents" -maxdepth 1 -type f -name '*.md' ! -name README.md | wc -l)
  [ "$real" -eq 83 ]
  grep -q "agents(${real})" "$REPO_ROOT/CLAUDE.md"
  grep -q "Catálogo ${real} agentes" "$REPO_ROOT/CLAUDE.md"
}

# check_counts <raíz>: todo total de catálogo (>= 20) en README*, docs/readme* y
# llms-full.txt es el nº de agentes de <raíz>/.opencode/agents (AC-S1).
check_counts() {
  python3 - "$1" <<'PY'
import glob, os, re, sys
root = sys.argv[1]
real = len([f for f in glob.glob(os.path.join(root, ".opencode/agents/*.md"))
            if os.path.basename(f) != "README.md"])
word = r"(?:sub)?(?:agenten|agentes|agents?|agenti|agente|axentes)\b"
pats = [re.compile(r"(?<![\d.,-])(\d{2,})\s+(?:[^\W\d_]+\s+)?" + word, re.I),
        re.compile(r"\bagents\((\d+)", re.I)]
files = [f for g in ("README*.md", "docs/readme/*.md", "docs/readme_en/*.md", "docs/llms-full.txt")
         for f in sorted(glob.glob(os.path.join(root, g)))]
bad, seen = [], 0
for f in files:
    for i, line in enumerate(open(f, encoding="utf-8"), 1):
        for p in pats:
            for m in p.finditer(line):
                n = int(m.group(1))
                if n < 20:
                    continue
                seen += 1
                if n != real:
                    bad.append("%s:%d: %d (real %d)" % (os.path.relpath(f, root), i, n, real))
for b in bad:
    print(b)
sys.exit(1 if bad or not seen else 0)
PY
}

@test "AC-S1: README*, docs/readme* y llms-full.txt declaran el nº real de agentes" {
  run check_counts "$REPO_ROOT"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "AC-S1 negativo: un recuento desfasado en una traducción falla" {
  mkdir -p "$TMP/root/.opencode/agents" "$TMP/root/docs/readme"
  touch "$TMP/root/.opencode/agents/uno.md"
  printf '90 spezialisierte Agenten\n' > "$TMP/root/docs/readme/x.de.md"
  run check_counts "$TMP/root"
  [ "$status" -eq 1 ]
  [[ "$output" == *"x.de.md:1: 90 (real 1)"* ]]
}

@test "AC-S0: el árbol de decisión del orquestador no nombra sub-jueces retirados" {
  tree="$REPO_ROOT/.claude/agents/decision-trees/coherence-court-orchestrator-decisions.md"
  for n in "${RETIRED[@]}"; do
    run grep -nF -- "$n" "$tree"
    echo "$output"
    [ "$status" -eq 1 ]
  done
  grep -qF 'coherence-stage-judge' "$tree"
}

@test "informe: no deja pendiente el árbol de decisión una vez aplicado su parche" {
  report="$REPO_ROOT/docs/evidence/SE-527-S2-validacion.md"
  run grep -nE '^## Pendiente|se entrega como parche' "$report"
  echo "$output"
  [ "$status" -eq 1 ]
}

@test "arnés: run usa TMPDIR y no crea rutas propias bajo HOME" {
  mkdir -p "$TMP/home" "$TMP/tmpdir"
  run env HOME="$TMP/home" TMPDIR="$TMP/tmpdir" PYTHONDONTWRITEBYTECODE=1 \
    python3 - "$REPO_ROOT/tests/evals/se527-s2" <<'PY'
import os, sys, tempfile, types
sys.path.insert(0, sys.argv[1])
import run
seen = []
fake = types.SimpleNamespace(call=None, run=lambda *a: seen.append(tempfile.gettempdir()))
run.harness = lambda: fake
sys.argv = ["run.py", "run"]
run.main()
assert seen == [os.environ["TMPDIR"]], seen
assert not os.path.exists(os.path.join(os.environ["HOME"], ".cache"))
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "informe: declara que el caso SW es ambiguo y que falta el ejemplo de la spec" {
  report="$REPO_ROOT/docs/evidence/SE-527-S2-validacion.md"
  grep -qE 'SW.*ambiguo' "$report"
  grep -qE 'premise-drift.*no está en el corpus' "$report"
}

@test "informe: recoge la ejecución real de /coherence-court antes y después (Q2)" {
  report="$REPO_ROOT/docs/evidence/SE-527-S2-validacion.md"
  grep -qE '^## Ejecución real de `/coherence-court`' "$report"
  grep -qE '^\| Antes .*coherence-factual-judge.*FAIL' "$report"
  grep -qE '^\| Después .*coherence-stage-judge.*factual, scope, objectives, premise-drift.*FAIL' "$report"
  run grep -nF 'Sigue pendiente, o la dispensa la operadora' "$report"
  [ "$status" -eq 1 ]
}
