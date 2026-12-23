#!/usr/bin/env bats
# test-aud3-agent-frontmatter-update.bats — arreglos de la auditoría externa de agent-frontmatter-update.py
# Catálogo de prueba en un directorio temporal; nunca toca .opencode/agents real.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/agent-frontmatter-update.py"
  T="$(mktemp -d)"
  export REPO_ROOT_UNDER_TEST="$T"
  A="$T/.opencode/agents"
  mkdir -p "$A"
}

teardown() { rm -rf "$T"; }

run_update() { REPO_ROOT="$T" run python3 "$SCRIPT" "$@"; }

mk_agent() {  # nombre, frontmatter extra (texto), descripción
  local name="$1" extra="$2" desc="${3:-agente de prueba}"
  printf -- '---\nname: %s\npermission_level: L1\nmodel_tier: mid\ndescription: %s\n%s---\nCuerpo de %s\n' \
    "$name" "$desc" "$extra" "$name" > "$A/$name.md"
}

fm_json() {  # fichero -> JSON del frontmatter
  python3 - "$1" <<'PY'
import json, re, sys, yaml
t = open(sys.argv[1], encoding="utf-8").read()
m = re.match(r'^---\s*\n(.*?)\n---\s*\n', t, re.S)
print(json.dumps(yaml.safe_load(m.group(1)), sort_keys=True))
PY
}

# ── P2 bloqueante: no duplica claves existentes ─────────────────────────────

@test "P2: un agente con permission.task existente no se modifica" {
  mk_agent con-permisos $'maxSteps: 15\npermission.task:\n  allowlist: ["test-engineer"]\n'
  cp "$A/con-permisos.md" "$T/antes.md"
  run_update
  [ "$status" -eq 0 ]
  cmp "$A/con-permisos.md" "$T/antes.md"
  [ "$(grep -c '^permission.task:' "$A/con-permisos.md")" -eq 1 ]
}

@test "P2: la lista efectiva de permission.task se conserva tal cual" {
  mk_agent lista-propia $'permission.task:\n  allowlist: ["a-medida", "otro"]\n'
  fm_json "$A/lista-propia.md" > "$T/antes.json"
  run_update
  fm_json "$A/lista-propia.md" > "$T/despues.json"
  python3 - "$T/antes.json" "$T/despues.json" <<'PY'
import json, sys
a, d = (json.load(open(p)) for p in sys.argv[1:3])
assert d["permission.task"] == a["permission.task"] == {"allowlist": ["a-medida", "otro"]}, d
PY
}

@test "P2: segunda ejecución no cambia nada (idempotente) y no hay claves duplicadas" {
  mk_agent nuevo-uno ''
  mk_agent nuevo-dos $'maxTurns: 12\n'
  run_update
  [ "$status" -eq 0 ]
  cp -r "$A" "$T/tras-primera"
  run_update
  [ "$status" -eq 0 ]
  diff -r "$A" "$T/tras-primera"
  for f in "$A"/*.md; do
    [ "$(grep -c '^permission.task:' "$f")" -eq 1 ]
    [ "$(grep -c '^maxSteps:' "$f")" -eq 1 ]
  done
}

# ── P2 bloqueante: delegaciones por identidad ───────────────────────────────

@test "P2: un juez cuya descripción menciona al orquestador no recibe delegaciones" {
  mk_agent repetition-truth-judge '' 'Recommendation Tribunal judge. Use when recommendation-tribunal-orchestrator convenes a review'
  mk_agent security-judge '' 'Code Review Court judge. Use when the Code Review Court (court-orchestrator) is in session'
  run_update
  [ "$status" -eq 0 ]
  for j in repetition-truth-judge security-judge; do
    python3 - "$A/$j.md" <<'PY'
import re, sys, yaml
t = open(sys.argv[1], encoding="utf-8").read()
fm = yaml.safe_load(re.match(r'^---\s*\n(.*?)\n---\s*\n', t, re.S).group(1))
assert fm["permission.task"]["allowlist"] == [], fm["permission.task"]
PY
  done
}

@test "P2: el orquestador del tribunal sí conserva su lista explícita" {
  mk_agent court-orchestrator '' 'Convenes the Code Review Court'
  run_update
  grep -q 'architecture-judge' "$A/court-orchestrator.md"
  grep -q 'fix-assigner' "$A/court-orchestrator.md"
}

# ── P2 bloqueante: enlaces ──────────────────────────────────────────────────

@test "P2: un enlace simbólico en el catálogo no modifica el fichero externo" {
  printf -- '---\nname: externo\nmodel_tier: mid\ndescription: fuera\n---\nCuerpo externo\n' > "$T/externo.md"
  cp "$T/externo.md" "$T/externo.antes"
  ln -s "$T/externo.md" "$A/enlace.md"
  run_update
  cmp "$T/externo.md" "$T/externo.antes"
  [ "$status" -ne 0 ]
  [[ "$output" == *"enlace"* ]] || [[ "$output" == *"symlink"* ]]
}

@test "P2: un enlace duro/ruta resuelta fuera del catálogo se rechaza" {
  mkdir -p "$T/otro"
  printf -- '---\nname: x\nmodel_tier: mid\ndescription: d\n---\ncuerpo\n' > "$T/otro/x.md"
  ln -s "$T/otro" "$A/subdir-enlazado"
  run_update
  cmp <(cat "$T/otro/x.md") <(printf -- '---\nname: x\nmodel_tier: mid\ndescription: d\n---\ncuerpo\n')
}

@test "regresión: un agente sin permisos recibe maxSteps y permission.task una sola vez" {
  mk_agent simple ''
  run_update
  [ "$status" -eq 0 ]
  [ "$(grep -c '^permission.task:' "$A/simple.md")" -eq 1 ]
  [ "$(grep -c '^maxSteps:' "$A/simple.md")" -eq 1 ]
  grep -q 'Cuerpo de simple' "$A/simple.md"
}
