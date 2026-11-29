#!/usr/bin/env bats
# Datos de juez y rúbrica nunca se ejecutan como código (lecciones L1 y L2).
#
# truth-tribunal.sh metía la línea `score:` de cada juez dentro de un
# `python3 -c "…"`; banner.sh y expertise-rewrite.sh metían JSON del juez
# entre `'''…'''`; tribunal-critic.sh metía la ruta de la rúbrica en
# `open('…')` y sus pesos en `$(( ))`. La salida de un juez la escribe un
# modelo: es entrada no fiable. Estos tests ponen un centinela en cada
# camino y comprueban que no se crea y que los valores válidos siguen
# dando el mismo resultado.

setup() {
  ROOT_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TT="$ROOT_DIR/scripts/truth-tribunal.sh"
  CRITIC="$ROOT_DIR/scripts/tribunal-critic.sh"
  BANNER="$ROOT_DIR/scripts/recommendation-tribunal/banner.sh"
  REWRITE="$ROOT_DIR/scripts/recommendation-tribunal/expertise-rewrite.sh"
  WORK="$(mktemp -d)"
  export TRUTH_TRIBUNAL_CACHE="$WORK/cache"
  export SAVIA_CRITIC_SCORES_DIR="$WORK/scores"
  JUDGES="$WORK/judges"
  mkdir -p "$JUDGES"
  REPORT="$WORK/informe.md"
  printf '# Informe\n' > "$REPORT"
  SENT="$WORK/CENTINELA"
}

teardown() {
  [[ -n "${WORK:-}" && -d "$WORK" ]] && find "$WORK" -mindepth 0 -delete 2>/dev/null || true
}

ALL_JUDGES="factuality source-traceability hallucination coherence calibration completeness compliance"

# Escribe los 7 jueces con la misma línea de puntuación.
all_judges_score() {
  local line="$1" j
  for j in $ALL_JUDGES; do
    printf '%s\nverdict: pass\nconfidence: 0.9\n' "$line" > "$JUDGES/$j.yaml"
  done
}

crc_field() {
  awk -v k="$1" '$0 ~ "^"k":" {sub("^"k":[[:space:]]*",""); print; exit}' "$REPORT.truth.crc"
}

# ── truth-tribunal.sh ─────────────────────────────────────────────────────

@test "truth-tribunal: código en score no se ejecuta y la nota es 0" {
  all_judges_score "score: 0"
  printf "score: 9 + __import__('os').system('touch %s')\nverdict: pass\n" "$SENT" \
    > "$JUDGES/factuality.yaml"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ ! -e "$SENT" ]
  [ "$(crc_field weighted_score)" = "0.0" ]
}

@test "truth-tribunal: 'score: 100 or 1' no sube la nota ponderada" {
  all_judges_score "score: 0"
  printf 'score: 100 or 1\nverdict: pass\n' > "$JUDGES/factuality.yaml"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ "$status" -ne 0 ]
  [ "$(crc_field weighted_score)" = "0.0" ]
  [ "$(crc_field verdict)" = "ITERATE" ]
}

@test "truth-tribunal: 'score: 1e9' es inválida y cuenta como 0" {
  all_judges_score "score: 0"
  printf 'score: 1e9\nverdict: pass\n' > "$JUDGES/factuality.yaml"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ "$status" -ne 0 ]
  [ "$(crc_field weighted_score)" = "0.0" ]
}

@test "truth-tribunal: score fuera de rango (101) cuenta como 0" {
  all_judges_score "score: 101"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ "$status" -ne 0 ]
  [ "$(crc_field weighted_score)" = "0.0" ]
}

@test "truth-tribunal: score vacío cuenta como 0 sin error de Python" {
  all_judges_score "score:"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ "$status" -ne 0 ]
  [ "$(crc_field weighted_score)" = "0.0" ]
}

@test "truth-tribunal: puntuaciones válidas enteras dan la nota ponderada correcta" {
  all_judges_score "score: 80"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  [ "$(crc_field weighted_score)" = "80.0" ]
  [ "$(crc_field verdict)" = "CONDITIONAL" ]
}

@test "truth-tribunal: puntuaciones válidas decimales y mixtas" {
  all_judges_score "score: 95.5"
  printf 'score: 100\nverdict: pass\n' > "$JUDGES/factuality.yaml"
  run bash "$TT" aggregate "$REPORT" "$JUDGES"
  # default: 0.20*100 + 0.80*95.5 = 96.4
  [ "$status" -eq 0 ]
  [ "$(crc_field weighted_score)" = "96.4" ]
  [ "$(crc_field verdict)" = "PUBLISHABLE" ]
}

# ── recommendation-tribunal/banner.sh ─────────────────────────────────────

@test "banner: comillas triples en el JSON agregado no ejecutan código" {
  agg="{\"verdict\":\"WARN\",\"consensus_score\":55,\"x\":\"'''+__import__('os').system('touch $SENT')+'''\"}"
  run bash -c 'printf "%s" "$1" | bash "$2" --draft "borrador"' _ "$agg" "$BANNER"
  [ ! -e "$SENT" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"[TRIBUNAL: WARN] consensus_score=55"* ]]
}

@test "banner: VETO válido sigue listando jueces" {
  run bash -c 'printf "%s" "$1" | bash "$2" --draft "borrador"' _ \
    '{"verdict":"VETO","consensus_score":10,"veto_judges":["a","b"]}' "$BANNER"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Jueces que vetaron: a,b"* ]]
}

# ── recommendation-tribunal/expertise-rewrite.sh ──────────────────────────

@test "expertise-rewrite: alternativa con comillas triples no ejecuta código" {
  alt="' + __import__('os').system('touch $SENT') + '-"
  run bash -c 'printf "borrador\n" | bash "$1" --audit-level blind --alternatives "$2"' _ "$REWRITE" "$alt"
  [ ! -e "$SENT" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"- $alt"* ]]
}

@test "expertise-rewrite: alternativa JSON válida se decodifica" {
  run bash -c 'printf "borrador\n" | bash "$1" --audit-level blind --alternatives "$2"' _ "$REWRITE" \
    '{"option":"pgbouncer","rejected_because":"latencia"}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"- pgbouncer: latencia"* ]]
}

@test "expertise-rewrite: ruta de judge-json con comilla no ejecuta código" {
  cd "$WORK"
  f="$WORK/j');__import__('os').system('touch CENTINELA');('.json"
  printf '{"audit_level":"blind","reasoning":"r","domain":"d"}' > "$f"
  run bash -c 'printf "borrador\n" | bash "$1" --judge-json "$2"' _ "$REWRITE" "$f"
  [ ! -e "$SENT" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"blind-area — d"* ]]
}

# ── tribunal-critic.sh ────────────────────────────────────────────────────

@test "tribunal-critic: ruta de rúbrica con comilla no ejecuta código" {
  cd "$WORK"
  r="$WORK/r');__import__('os').system('touch CENTINELA');('.json"
  printf '{"correctness":25,"completeness":25,"security":25,"spec_compliance":25}' > "$r"
  printf 'PASS OWASP security test AC-1 acceptance error null API\n' > "$WORK/v.crc"
  SAVIA_CRITIC_THRESHOLD=1 run bash "$CRITIC" --json --rubric "$r" "$WORK/v.crc"
  [ ! -e "$SENT" ]
  [ "$status" -eq 0 ]
  [[ "$output" == *'"score":100'* ]]
}

@test "tribunal-critic: peso no entero en la rúbrica no se evalúa como aritmética" {
  cd "$WORK"
  printf '{"correctness":"HOME[$(touch %s)]"}' "$SENT" > "$WORK/rubric.json"
  printf 'PASS OWASP security test AC-1 acceptance error null API\n' > "$WORK/v.crc"
  SAVIA_CRITIC_THRESHOLD=1 run bash "$CRITIC" --json --rubric "$WORK/rubric.json" "$WORK/v.crc"
  [ ! -e "$SENT" ]
  [ "$status" -ne 0 ]
  [[ "$output" == *"rubric"* ]]
}

@test "tribunal-critic: umbral no entero en el entorno no se evalúa" {
  printf 'PASS OWASP security test AC-1 acceptance error null API\n' > "$WORK/v.crc"
  SAVIA_CRITIC_THRESHOLD="HOME[\$(touch $SENT)]" run bash "$CRITIC" --json "$WORK/v.crc"
  [ ! -e "$SENT" ]
  [ "$status" -ne 0 ]
}

@test "tribunal-critic: rúbrica válida aplica sus pesos" {
  printf '{"correctness":40,"completeness":20,"security":20,"spec_compliance":20}' > "$WORK/rubric.json"
  printf 'PASS OWASP security test AC-1 acceptance error null API\n' > "$WORK/v.crc"
  SAVIA_CRITIC_THRESHOLD=1 run bash "$CRITIC" --json --rubric "$WORK/rubric.json" "$WORK/v.crc"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"correctness":40'* ]]
  [[ "$output" == *'"score":100'* ]]
}
