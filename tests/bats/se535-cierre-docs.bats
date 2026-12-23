#!/usr/bin/env bats
# SE-535 — la documentación dice el estado real tras las tres retiradas.
# Ref: docs/specs/SE-535-puerta-de-entrada-de-skills-externas.spec.md

setup() {
  cd "$(git rev-parse --show-toplevel)" || return 1
  SPEC=docs/specs/SE-535-puerta-de-entrada-de-skills-externas.spec.md
}

@test "ROADMAP: cada bloque que propone SE-088-UA-ADOPT avisa de su retirada" {
  run python3 -I - docs/ROADMAP.md <<'PYEOF'
import re, sys
bad = []
# Un bloque es un párrafo o tabla (separado por línea en blanco) o la sección de su era.
text = open(sys.argv[1], encoding="utf-8").read()
for block in re.split(r"\n\s*\n", text):
    if "SE-088-UA" in block and not re.search(r"(?i)retirad[oa].{0,60}SE-535", block):
        bad.append(block.strip().splitlines()[0][:90])
print("\n".join(bad))
sys.exit(1 if bad else 0)
PYEOF
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "planning: la nota de SE-535 no dice que nada se ha retirado" {
  run python3 -I -c 'import json;print(json.load(open("docs/propuestas/planning.d/SE-535.json"))["note"])'
  [ "$status" -eq 0 ]
  [[ "$output" != *"nada se retira todavía"* ]]
  [[ "$output" == *"S1, S2 y S3 fusionados"* ]]
}

@test "spec: AC-5 consta como no cumplido a la letra" {
  run grep -E '^\| AC-5 \| No se cumple a la letra' "$SPEC"
  [ "$status" -eq 0 ]
}

@test "spec: AC-8 consta como no cumplido hoy en S1 y S2" {
  run grep -E '^\| AC-8 \| No se cumple hoy en S1 ni S2' "$SPEC"
  [ "$status" -eq 0 ]
}
