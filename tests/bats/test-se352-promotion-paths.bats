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
