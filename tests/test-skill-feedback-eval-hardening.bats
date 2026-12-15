#!/usr/bin/env bats
# Hardening de skill-quality-eval(.sh/-all.sh) y skill-feedback-(log|rank).sh
# Origen: auditoria externa de Codex (2 P1, 1 P2 bloqueante, 2 P2).
# Todo en un directorio temporal: sin red, sin ~/.savia, sin repos reales.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export PROJECT_ROOT="$T/root"
  mkdir -p "$PROJECT_ROOT/.opencode/skills" "$T/work"
}
teardown() { rm -rf "$T"; }

mkskill() { # dir name
  mkdir -p "$PROJECT_ROOT/.opencode/skills/$1"
  printf -- '---\nname: %s\n---\nbody\n' "$2" > "$PROJECT_ROOT/.opencode/skills/$1/SKILL.md"
}

# --- P1: inyeccion de codigo Python desde el nombre de una skill ---
@test "all: un name malicioso no ejecuta codigo al generar el JSON" {
  mkskill evil "x'''.strip().split('\\n'):
    __import__('os').system('touch $T/pwned')
#"
  run bash "$REPO_ROOT/scripts/skill-quality-eval-all.sh"
  [ ! -e "$T/pwned" ]
}

@test "all: el JSON por lotes sigue siendo valido con skills normales" {
  mkskill ok-skill ok-skill
  run bash "$REPO_ROOT/scripts/skill-quality-eval-all.sh"
  J="$(ls "$PROJECT_ROOT"/output/skill-quality/batch-*.json)"
  run python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['total']==1 and d['results'][0]['skill']=='ok-skill'" "$J"
  [ "$status" -eq 0 ]
}

# --- P1: traversal por SKILL_ID ---
@test "eval: SKILL_ID con ../ no lee un SKILL.md externo" {
  mkdir -p "$T/ext"; printf -- '---\nname: ext\n---\n' > "$T/ext/SKILL.md"
  run bash "$REPO_ROOT/scripts/skill-quality-eval.sh" "../../../ext" --dry-run
  [ "$status" -ne 0 ]
  [[ "$output" != *dry_run* ]]
}

@test "eval: SKILL_ID con barra absoluta se rechaza" {
  run bash "$REPO_ROOT/scripts/skill-quality-eval.sh" "/etc" --dry-run
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid"* || "$output" == *"inval"* ]]
}

@test "eval: SKILL_ID valido sigue funcionando" {
  mkskill ok-skill ok-skill
  run bash "$REPO_ROOT/scripts/skill-quality-eval.sh" ok-skill --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *dry_run* ]]
}

# --- P2 bloqueante: lote vacio con exito ---
@test "all: sin skills falla con codigo distinto de cero" {
  run bash "$REPO_ROOT/scripts/skill-quality-eval-all.sh"
  [ "$status" -ne 0 ]
}

# --- P2: ranking descarta los registros ---
@test "rank: cuenta las invocaciones del log" {
  cd "$T/work"; mkdir data
  for i in 1 2 3; do
    echo '{"skill":"s1","command":"c","timestamp":"2026-12-01T00:00:00Z","outcome":"success","user_feedback":"accepted"}' >> data/skill-invocations.jsonl
  done
  run bash "$REPO_ROOT/scripts/skill-feedback-rank.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Total invocations: 3"* ]]
}

@test "rank: log corrupto falla, no devuelve 0 invocaciones" {
  cd "$T/work"; mkdir data
  echo 'esto no es json' > data/skill-invocations.jsonl
  run bash "$REPO_ROOT/scripts/skill-feedback-rank.sh"
  [ "$status" -ne 0 ]
}

# --- P2: feedback sin escapar corrompe el JSONL ---
@test "log: feedback con comillas y salto de linea produce JSONL valido" {
  cd "$T/work"
  run bash "$REPO_ROOT/scripts/skill-feedback-log.sh" --skill s --command c --outcome success \
    --project 'p"q' --feedback $'dice "hola"\nsegunda linea'
  [ "$status" -eq 0 ]
  [ "$(wc -l < data/skill-invocations.jsonl)" -eq 1 ]
  run jq -e '.user_feedback == "dice \"hola\"\nsegunda linea" and .project == "p\"q" and .outcome == "success"' data/skill-invocations.jsonl
  [ "$status" -eq 0 ]
}

@test "log: duration no numerico se rechaza" {
  cd "$T/work"
  run bash "$REPO_ROOT/scripts/skill-feedback-log.sh" --skill s --command c --outcome success --duration '1,"x":2'
  [ "$status" -ne 0 ]
  [ ! -s data/skill-invocations.jsonl ]
}

@test "log: fallo de escritura devuelve error" {
  cd "$T/work"; mkdir -p data/skill-invocations.jsonl
  run bash "$REPO_ROOT/scripts/skill-feedback-log.sh" --skill s --command c --outcome success
  [ "$status" -ne 0 ]
}
