#!/usr/bin/env bats
# Auditoría de mutación de #1675 (c0b46959a): comprobación 7b de `roadmap.sh validate`
# (no volver de IMPLEMENTED, SE-378 §3) y validación de línea y commit de labs-preregister.sh.
# Cada test mata un superviviente de la suite de la PR o cubre el defecto D1 (estados no
# canónicos tras IMPLEMENTED pasaban como salida legítima).
# Ref: docs/specs/SE-378-planning-state-machine.spec.md (§3, «salidas legítimas»),
#      docs/evidence/mutacion/pr1675-roadmap-labs.md (tabla de mutantes).
# Todo corre en $BATS_TEST_TMPDIR: un repo de planificación falso y un Labs falso.

SCRIPT="scripts/roadmap.sh"
REGRESS_MSG="FAIL: vuelta atrás desde IMPLEMENTED en LOG.md"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  FIXTURE="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FIXTURE/docs/propuestas" "$FIXTURE/docs/specs"
  cat > "$FIXTURE/docs/propuestas/planning-state.json" <<'JSON'
{"version":2,"tracked_spec_floor":375,"completion_contract_floor":396,"initiatives":[
  {"id":"SE-375","status":"IMPLEMENTED","approval":"human approval","evidence":"PR #42"}
]}
JSON
  printf '%s\n' 'status: IMPLEMENTED' > "$FIXTURE/docs/specs/SE-375-example.spec.md"
  printf '## 2026-09-05 SE-375 IMPLEMENTED\n' > "$FIXTURE/docs/propuestas/LOG.md"
  git -C "$FIXTURE" init -q
  git -C "$FIXTURE" config user.email test@example.invalid
  git -C "$FIXTURE" config user.name "Planning Test"
  git -C "$FIXTURE" add .
  git -C "$FIXTURE" commit -qm 'baseline'
  git -C "$FIXTURE" commit --allow-empty -qm 'feat: implementation (#42)'
  git -C "$FIXTURE" update-ref refs/remotes/origin/main HEAD
}

# log_and_validate <cabeceras...>: escribe LOG.md con una entrada por argumento y valida.
log_and_validate() {
  local h
  : > "$FIXTURE/docs/propuestas/LOG.md"
  for h in "$@"; do printf '%s\n\nentrada\n\n' "$h" >> "$FIXTURE/docs/propuestas/LOG.md"; done
  run env REPO_ROOT="$FIXTURE" bash "$SCRIPT" validate
}

# ---- roadmap validate, 7b ----

@test "M-R07: IDEA después de IMPLEMENTED es vuelta atrás" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 IDEA' '## 2026-09-07 SE-375 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "M-R08: IMPLEMENTING después de IMPLEMENTED es vuelta atrás" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 IMPLEMENTING' '## 2026-09-07 SE-375 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "M-R02 boundary: el mismo día no se compara (IMPLEMENTED y APPROVED con igual fecha)" {
  log_and_validate '## 2026-09-05 SE-375 APPROVED' '## 2026-09-05 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
  [ "$status" -eq 0 ]
}

@test "M-R13: una cabecera de nivel 3 dentro de una entrada no cuenta como estado" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '### 2026-09-06 SE-375 PROPOSED' '## 2026-09-07 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
  [ "$status" -eq 0 ]
}

@test "M-R14: el estado es el último campo (cabecera «IMPLEMENTED APPROVED» con espacio)" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 IMPLEMENTED APPROVED' '## 2026-09-07 SE-375 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "M-R15/R03: ancla en la IMPLEMENTED de fecha mínima aunque aparezca después en el fichero" {
  log_and_validate '## 2026-09-07 SE-375 IMPLEMENTED' '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 PROPOSED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "M-R16: IMPLEMENTING no ancla; volver de IMPLEMENTING a APPROVED no es vuelta desde IMPLEMENTED" {
  log_and_validate '## 2026-09-04 SE-375 IMPLEMENTING' '## 2026-09-05 SE-375 APPROVED' '## 2026-09-06 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
  [ "$status" -eq 0 ]
}

@test "M-R16 boundary: IMPLEMENTED_PENDING_HUMAN_REVIEW no ancla" {
  log_and_validate '## 2026-09-04 SE-375 IMPLEMENTED_PENDING_HUMAN_REVIEW' '## 2026-09-05 SE-375 PROPOSED' '## 2026-09-06 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
  [ "$status" -eq 0 ]
}

@test "M-R17 invalid: un id con sufijo (SE-375b) no es una iniciativa y no se evalúa" {
  log_and_validate '## 2026-09-04 SE-375b IMPLEMENTED' '## 2026-09-05 SE-375b PROPOSED' '## 2026-09-06 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
}

@test "D1: APPROVED_WITH_CONCERNS después de IMPLEMENTED es vuelta atrás (no es salida legítima)" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 APPROVED_WITH_CONCERNS' '## 2026-09-07 SE-375 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "D1: IMPLEMENTED_PENDING_HUMAN_REVIEW después de IMPLEMENTED es vuelta atrás" {
  log_and_validate '## 2026-09-05 SE-375 IMPLEMENTED' '## 2026-09-06 SE-375 IMPLEMENTED_PENDING_HUMAN_REVIEW' '## 2026-09-07 SE-375 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375"* ]]
}

@test "D1 positive: las cuatro salidas legítimas y una IMPLEMENTED repetida no son vuelta atrás" {
  log_and_validate '## 2026-09-01 SE-375 IMPLEMENTED' '## 2026-09-02 SE-375 RETIRED' '## 2026-09-03 SE-375 REJECTED' \
    '## 2026-09-04 SE-375 DEFERRED' '## 2026-09-05 SE-375 SUPERSEDED' '## 2026-09-06 SE-375 IMPLEMENTED'
  [[ "$output" != *"$REGRESS_MSG"* ]]
  [ "$status" -eq 0 ]
}

@test "R11/R12: dos iniciativas que vuelven atrás salen ambas y validate falla" {
  jq '.initiatives += [{"id":"SE-376","status":"IMPLEMENTED","approval":"human approval","evidence":"PR #42"}]' \
    "$FIXTURE/docs/propuestas/planning-state.json" > "$FIXTURE/state.tmp"
  mv "$FIXTURE/state.tmp" "$FIXTURE/docs/propuestas/planning-state.json"
  printf '%s\n' 'status: IMPLEMENTED' > "$FIXTURE/docs/specs/SE-376-other.spec.md"
  log_and_validate '## 2026-09-05 SE-376 IMPLEMENTED' '## 2026-09-05 SE-375 IMPLEMENTED' \
    '## 2026-09-06 SE-376 APPROVED' '## 2026-09-06 SE-375 PROPOSED' \
    '## 2026-09-07 SE-375 IMPLEMENTED' '## 2026-09-07 SE-376 IMPLEMENTED'
  [ "$status" -ne 0 ]
  [[ "$output" == *"$REGRESS_MSG: SE-375 SE-376"* ]]
}

# ---- labs-preregister.sh ----

labs_sandbox() { # <contenido de ROADMAP.md>
  SANDBOX="$BATS_TEST_TMPDIR/sandbox"
  mkdir -p "$SANDBOX/scripts" "$SANDBOX/labs/notebook"
  cp "$BATS_TEST_DIRNAME/../scripts/labs-preregister.sh" "$SANDBOX/scripts/"
  printf '%s\n' "$1" > "$SANDBOX/labs/ROADMAP.md"
  git -C "$SANDBOX/labs" init -q
  git -C "$SANDBOX/labs" config user.email t@example.com
  git -C "$SANDBOX/labs" config user.name tester
  git -C "$SANDBOX/labs" config commit.gpgsign false
  git -C "$SANDBOX/labs" add -A
  git -C "$SANDBOX/labs" commit -q -m init
}

pre() { # <linea>
  run bash "$SANDBOX/scripts/labs-preregister.sh" --title "Hipotesis X" --line "$1" --method m \
    --metric x --success s --failure f --sample 10
}

@test "M-P01: L0 no es una línea válida aunque aparezca en ROADMAP" {
  labs_sandbox '| L0 | cero |'
  pre L0
  [ "$status" -ne 0 ]
  [[ "$output" == *"positive integer"* ]]
  [ ! -e "$SANDBOX/labs/hypotheses" ]
}

@test "M-P01 boundary: L042 con cero a la izquierda se rechaza aunque aparezca en ROADMAP" {
  labs_sandbox '| L042 | con cero |'
  pre L042
  [ "$status" -ne 0 ]
  [[ "$output" == *"positive integer"* ]]
  [ ! -e "$SANDBOX/labs/hypotheses" ]
}

@test "M-P04/P05 boundary: L10 y L100 se aceptan si existen" {
  labs_sandbox $'| L10 | diez |\n| L100 | cien |'
  pre L10
  [ "$status" -eq 0 ]
  pre L100
  [ "$status" -eq 0 ]
  [[ "$output" == *"Preregistered:"* ]]
}

@test "M-P02 invalid: --line 'L4.' no casa con L42 como patrón" {
  labs_sandbox '| L42 | linea |'
  pre 'L4.'
  [ "$status" -ne 0 ]
  [[ "$output" == *"positive integer"* ]]
  [ ! -e "$SANDBOX/labs/hypotheses" ]
}

@test "M-P03 invalid: --line 'Q|L42' no se acepta por alternancia" {
  labs_sandbox '| L42 | linea |'
  pre 'Q|L42'
  [ "$status" -ne 0 ]
  [[ "$output" == *"positive integer"* ]]
  [ ! -e "$SANDBOX/labs/hypotheses" ]
}

@test "M-P07: L7 no existe solo porque ROADMAP mencione XL7" {
  labs_sandbox '| XL7 | otra cosa |'
  pre L7
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not exist"* ]]
}

@test "M-P09: sin ROADMAP.md el error lo dice (not found), no «does not exist»" {
  labs_sandbox '| L1 | base |'
  rm -f "$SANDBOX/labs/ROADMAP.md"
  pre L1
  [ "$status" -eq 1 ]
  [[ "$output" == *"labs/ROADMAP.md not found"* ]]
}

@test "M-P10: sin Labs el error dice que Labs no está disponible" {
  labs_sandbox '| L1 | base |'
  rm -rf "$SANDBOX/labs"
  pre L1
  [ "$status" -eq 1 ]
  [[ "$output" == *"Labs not available"* ]]
}

@test "P12-P15 empty: un Labs sin repo git falla y no dice Preregistered" {
  labs_sandbox '| L1 | base |'
  rm -rf "$SANDBOX/labs/.git"
  export GIT_CEILING_DIRECTORIES="$SANDBOX"   # git no sube a un repo padre
  pre L1
  [ "$status" -ne 0 ]
  [[ "$output" == *"commit failed"* ]]
  [[ "$output" != *"Preregistered:"* ]]
}
