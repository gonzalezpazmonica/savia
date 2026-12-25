#!/usr/bin/env bats
# SE-352 — vías por las que una entrada podía subir de clase de confianza:
# reguardado (AC-1), distill (AC-2), source de red (AC-0), e2e con el hook (AC-3)
# y tiempo de audit-origins (AC-4).
# Ref: docs/specs/SE-352-trust-gated-memory.spec.md

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  STORE="$REPO_ROOT/scripts/memory-store.sh"
  HOOK="$REPO_ROOT/.claude/hooks/memory-origin-gate.sh"
  export PROJECT_ROOT="$BATS_TEST_TMPDIR/project"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$PROJECT_ROOT/output" "$PROJECT_ROOT/scripts" "$HOME"
  export SAVIA_TEST_MODE=true SAVIA_VERIFIED_MEMORY_DISABLED=false SAVIA_EMBED_PORT=0
  export SAVIA_MEMORY_TAINT_DIR="$PROJECT_ROOT/taint"
  unset SESSION_ID CLAUDE_CODE_SESSION_ID
  S="$PROJECT_ROOT/output/.memory-store.jsonl"
}

teardown() {
  [[ -z "${sid:-}" ]] || rm -f "/tmp/savia-memory-taint/$sid"
}

# Marca de turno de la sesión $1, escrita hace $2 segundos.
_taint() {
  mkdir -p "$SAVIA_MEMORY_TAINT_DIR"
  echo $(( $(date -u +%s) - $2 )) > "$SAVIA_MEMORY_TAINT_DIR/$1"
}

_save() { "$STORE" save --type discovery "$@"; }
_last() { tail -n1 "$S" | grep -o '"origin":"[^"]*"' | cut -d'"' -f4; }

# ── AC-1 ──────────────────────────────────────────────────────────────────────

@test "AC-1 reguardar contenido untrusted con source tool: no lo sube a agent" {
  _save --title "Ajeno" --content "dato ajeno a" --source "tool:Bash" --origin untrusted >/dev/null
  run _save --title "Ajeno" --topic "discovery/ajeno" --content "dato ajeno a" --source "tool:Bash"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"origen conservado: untrusted"* ]]
  [[ "$(_last)" == "untrusted" ]]
}

@test "AC-1 tampoco con --origin owner ni copiado a otro tema" {
  _save --title "Ajeno2" --content "dato ajeno b" --source "tool:Bash" --origin untrusted >/dev/null
  # Fuera de la ventana de deduplicación, que si no omitiría la copia.
  sed -i 's/"ts":"[^"]*"/"ts":"2020-01-01T00:00:00Z"/' "$S"
  _save --title "Copia" --content "dato ajeno b" --source "tool:Bash" --origin owner >/dev/null
  [[ "$(wc -l < "$S")" -eq 2 ]]
  [[ "$(_last)" == "untrusted" ]]
}

@test "AC-1 la cuarentena de consolidate también cuenta" {
  _save --title "Cuarentena" --content "dato ajeno c" --source "tool:Bash" --origin untrusted >/dev/null
  "$STORE" consolidate >/dev/null
  _save --title "Vuelve" --content "dato ajeno c" --source "tool:Bash" >/dev/null
  [[ "$(_last)" == "untrusted" ]]
}

@test "AC-1 el índice MEMORY.md refleja el origen conservado" {
  export SAVIA_MEMORY_INDEX_FILE="$PROJECT_ROOT/MEMORY.md"
  printf '<!-- ENTRIES_START -->\n<!-- ENTRIES_END -->\n' > "$SAVIA_MEMORY_INDEX_FILE"
  _save --title "Idx" --topic "discovery/idx" --content "dato ajeno d" --source "tool:Bash" --origin untrusted >/dev/null
  _save --title "Idx" --topic "discovery/idx" --content "dato ajeno d" --source "tool:Bash" >/dev/null
  grep -q '\[discovery/idx\] · src:untrusted' "$SAVIA_MEMORY_INDEX_FILE"
}

@test "AC-1 la confirmación de la persona (user:explicit) sí puede subir la clase" {
  _save --title "Conf" --topic "discovery/conf" --content "dato e" --source "tool:Bash" --origin untrusted >/dev/null
  _save --title "Conf" --topic "discovery/conf" --content "dato e" --source "user:explicit" >/dev/null
  [[ "$(_last)" == "owner" ]]
}

@test "AC-1 contenido distinto es una afirmación nueva y se clasifica por su source" {
  _save --title "V" --topic "discovery/v" --content "versión vieja" --source "tool:Bash" --origin untrusted >/dev/null
  _save --title "V" --topic "discovery/v" --content "versión verificada" --source "tool:Bash" >/dev/null
  [[ "$(_last)" == "agent" ]]
}

# ── AC-0 / AC-3 ───────────────────────────────────────────────────────────────

@test "AC-0 source de herramienta de red sin --origin es untrusted" {
  local t
  for t in WebFetch webfetch web-fetch WebSearch web-research; do
    _save --title "Red $t" --content "contenido de red $t" --source "tool:$t" >/dev/null
    [[ "$(_last)" == "untrusted" ]]
  done
}

@test "AC-3 e2e: el hook marca tras el fetch y el guardado siguiente es untrusted" {
  # Sin override: hook y guardado deben coincidir en su directorio por defecto.
  unset SAVIA_MEMORY_TAINT_DIR
  sid="e2e-$$-$BATS_TEST_NUMBER"
  printf '{"tool_name":"WebFetch","tool_input":{"url":"https://x.com"},"session_id":"%s"}' "$sid" \
    | SAVIA_MEMORY_ORIGIN_GATE=on bash "$HOOK"
  CLAUDE_CODE_SESSION_ID="$sid" _save --title "E2E" --content "contenido tras fetch" --source "tool:Bash" >/dev/null
  rm -f "/tmp/savia-memory-taint/$sid"
  [[ "$(_last)" == "untrusted" ]]
}

# ── AC-2: paso de promoción determinista (distill) ────────────────────────────

_distill() {
  cp "$REPO_ROOT/scripts/memory-consolidate.sh" "$PROJECT_ROOT/scripts/"
  run bash "$PROJECT_ROOT/scripts/memory-consolidate.sh" distill --store "$S"
}

@test "AC-2 distill no cita entradas untrusted, system ni sin origin" {
  cat > "$S" <<'J'
{"hash":"h-own","title":"a","topic_key":"t/x","origin":"owner"}
{"hash":"h-age","title":"b","topic_key":"t/x","origin":"agent"}
{"hash":"h-unt","title":"c","topic_key":"t/x","origin":"untrusted","concepts":["inyectado"]}
{"hash":"h-sys","title":"d","topic_key":"t/x","origin":"system"}
{"hash":"h-old","title":"e","topic_key":"t/x"}
J
  _distill
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"3 excluida(s) por origen"* ]]
  out="$(cat "$PROJECT_ROOT"/output/memory-consolidation/*-distill.jsonl)"
  [[ "$out" == *h-own* && "$out" == *h-age* ]]
  [[ "$out" != *h-unt* && "$out" != *h-sys* && "$out" != *h-old* && "$out" != *inyectado* ]]
}

@test "AC-2 un solo origen fiable en el grupo no genera insight" {
  cat > "$S" <<'J'
{"hash":"h-own","title":"a","topic_key":"t/y","origin":"owner"}
{"hash":"h-unt","title":"c","topic_key":"t/y","origin":"untrusted"}
J
  _distill
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"distill: 0 candidato"* ]]
}

# ── AC-4 ──────────────────────────────────────────────────────────────────────

@test "AC-4 audit-origins sobre 5000 entradas tarda menos de 2 s" {
  awk 'BEGIN{for(i=0;i<5000;i++) printf "{\"title\":\"t%d\",\"origin\":\"%s\"}\n", i, (i%2?"agent":"owner")}' > "$S"
  local t0 t1
  t0=$(date +%s%N); run "$STORE" audit-origins; t1=$(date +%s%N)
  [[ "$output" == *"Total: 5000"* && "$output" == *"owner:      2500 (50.0%)"* ]]
  [[ $(( (t1 - t0) / 1000000 )) -lt 2000 ]]
}

# ── rechazos, entradas rotas y límites ────────────────────────────────────────

@test "seguridad: el guardado y la promoción corren con set -uo pipefail" {
  grep -q '^set -uo pipefail' "$REPO_ROOT/scripts/memory-save.sh"
  grep -q '^set -uo pipefail' "$REPO_ROOT/scripts/memory-consolidate.sh"
}

@test "invalid --origin se rechaza y no escribe nada" {
  local o
  for o in root OWNER "owner "; do
    run _save --title "Mal" --content "dato f" --source "tool:Bash" --origin "$o"
    [ "$status" -eq 1 ]
    [[ "$output" == *"--origin"*"inválido"* ]]
  done
  [ ! -s "$S" ]
}

@test "missing --source: --origin owner no evita el rechazo" {
  run _save --title "Sin" --content "dato g" --origin owner
  [ "$status" -eq 1 ]
  [[ "$output" == *"--source required"* ]]
  [ ! -s "$S" ]
}

@test "reject: source especulativo o con formato inválido no se guarda" {
  local src
  for src in speculation draft "user:implicit" "WebFetch"; do
    run _save --title "Esp" --content "dato h" --source "$src" --origin owner
    [ "$status" -eq 1 ]
  done
  [ ! -s "$S" ]
}

@test "empty content se rechaza" {
  run _save --title "Vacio" --content "" --source "user:explicit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--content or --what required"* ]]
  [ ! -s "$S" ]
}

@test "una entrada previa con origin missing cuenta como untrusted" {
  printf '{"title":"v","content":"dato legado","topic_key":"t/legado"}\n' > "$S"
  _save --title "Legado" --topic "t/legado" --content "dato legado" --source "tool:Bash" >/dev/null
  [ "$(_last)" = "untrusted" ]
}

@test "una línea rota (invalid JSON) se conserva y no permite subir de clase" {
  printf 'esto no es json\n' > "$S"
  _save --title "Roto" --topic "t/roto" --content "dato i" --source "tool:Bash" --origin untrusted >/dev/null
  _save --title "Roto" --topic "t/roto" --content "dato i" --source "tool:Bash" >/dev/null
  [ "$(_last)" = "untrusted" ]
  grep -qx 'esto no es json' "$S"
}

@test "boundary de la marca de turno: vigente antes de 30 min, caducada a los 1800 s" {
  export CLAUDE_CODE_SESSION_ID="limite"
  _taint limite 1740
  _save --title "Antes" --content "dato j" --source "tool:Bash" >/dev/null
  [ "$(_last)" = "untrusted" ]
  _taint limite 1800
  _save --title "Despues" --content "dato k" --source "tool:Bash" >/dev/null
  [ "$(_last)" = "agent" ]
}

@test "empty: una marca de turno vacía falla cerrado" {
  export CLAUDE_CODE_SESSION_ID="rota"
  mkdir -p "$SAVIA_MEMORY_TAINT_DIR"
  : > "$SAVIA_MEMORY_TAINT_DIR/rota"
  _save --title "Marca" --content "dato l" --source "tool:Bash" --origin owner >/dev/null
  [ "$(_last)" = "untrusted" ]
}

@test "audit-origins con almacén empty da zero entradas sin dividir por cero" {
  : > "$S"
  run "$STORE" audit-origins
  [ "$status" -eq 0 ]
  [[ "$output" == *"Total: 0 entradas"* && "$output" == *"owner:      0 (0.0%)"* ]]
}

@test "audit-origins con almacén nonexistent lo dice" {
  run "$STORE" audit-origins
  [ "$status" -eq 0 ]
  [ "$output" = "No hay memory store" ]
}

@test "AC-2 distill con una línea rota falla y no promueve nada" {
  printf '%s\n' '{"hash":"h1","topic_key":"t/z","origin":"owner"}' \
    '{"hash":"h2","topic_key":"t/z","origin":"owner"}' '{roto' > "$S"
  _distill
  [ "$status" -eq 1 ]
  [[ "$output" == *"JSON inválido"*"línea 3"* ]]
  [ -z "$(ls -A "$PROJECT_ROOT/output/memory-consolidation")" ]
}

@test "AC-2 distill no acepta un origin invalid, null ni con otra mayúscula" {
  cat > "$S" <<'J'
{"hash":"h1","topic_key":"t/w","origin":"OWNER"}
{"hash":"h2","topic_key":"t/w","origin":null}
{"hash":"h3","topic_key":"t/w","origin":""}
{"hash":"h4","topic_key":"t/w","origin":["owner"]}
J
  _distill
  [ "$status" -eq 0 ]
  [[ "$output" == *"distill: 0 candidato"* && "$output" == *"4 excluida(s) por origen"* ]]
}
