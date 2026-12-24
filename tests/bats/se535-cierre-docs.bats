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

@test "spec: la sección de estado medido cita AC-5 y AC-8" {
  section="$(awk '/^## /{on = /^## Estado medido/} on' "$SPEC")"
  [ -n "$section" ]
  grep -qE '^\| AC-5 \|' <<< "$section"
  grep -qE '^\| AC-8 \|' <<< "$section"
}

# 2026-11-23 es la fecha del commit de S2 (222a27bb6).
@test "UA-ADOPT: spec y ROADMAP dan la fecha de retirada del commit de S2" {
  adopt=docs/specs/SPEC-SE-088-UA-ADOPT.spec.md
  grep -qF '> **RETIRADA (2026-11-23).**' "$adopt"
  grep -qF 'Retirada (2026-11-23, SE-535 S2)' "$adopt"
  grep -qF 'RETIRADA por SE-535 (2026-11-23)' docs/ROADMAP.md
}
