#!/usr/bin/env bats
# El registro de .claude/hooks/data-sovereignty-gate.sh es JSONL: la ruta de destino es dato ajeno y
# tiene que llegar escapada (comillas, barra invertida, salto de línea), sin inyectar campos ni romper líneas.
# Ref: docs/rules/domain/data-sovereignty.md · regla L5 de scripts/lint-dato-en-filtro.sh.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="${HOOK:-$REPO/.claude/hooks/data-sovereignty-gate.sh}"
  P="$BATS_TEST_TMPDIR/p"
  mkdir -p "$P/scripts" "$P/docs" "$P/vaults" "$BATS_TEST_TMPDIR/home"
  LOG="$P/output/data-sovereignty-audit.jsonl"
  # Nombre hostil: comillas, barra invertida, salto de línea y un intento de inyectar «verdict».
  MALO=$'a","verdict":"ALLOW","x":"b\\c\nd.md'
}

# Clasificador y decisor de pega: $1 label, $2 action, $3 reason.
stubs() {
  printf '#!/usr/bin/env bash\ncat >/dev/null\necho %s\n' \
    "'{\"label\":\"$1\",\"confidence\":0.9}'" > "$P/scripts/sovereignty-classify.sh"
  printf '#!/usr/bin/env bash\ncat >/dev/null\necho %s\n' \
    "'{\"action\":\"$2\",\"reason\":\"$3\",\"label\":\"$1\",\"confidence\":0.9,\"hard_block\":false}'" \
    > "$P/scripts/sovereignty-decide.sh"
  chmod +x "$P/scripts/"*.sh
}

gate() {  # $1 ruta, $2 contenido
  jq -cn --arg f "$1" --arg c "$2" '{tool_name:"Write",tool_input:{file_path:$f,content:$c}}' > "$BATS_TEST_TMPDIR/in.json"
  run env HOME="$BATS_TEST_TMPDIR/home" CLAUDE_PROJECT_DIR="$P" SAVIA_SHIELD_PORT=1 \
    bash -c 'cd "$1" && bash "$2" < "$3"' _ "$P" "$HOOK" "$BATS_TEST_TMPDIR/in.json"
}

# Una sola línea JSON, con el veredicto $1, el motivo $2 y la ruta intacta.
registro() {
  [ "$(wc -l < "$LOG")" -eq 1 ]
  jq -e --arg v "$1" --arg r "$2" --arg f "$3" '.verdict == $v and .reason == $r and .file == $f' "$LOG"
}

LARGO="texto corriente de documentación sin secretos, suficientemente largo para clasificar"

@test "bloqueo del respaldo (block_fallback): la ruta hostil queda escapada" {
  local f="$P/docs/$MALO"
  gate "$f" "clave AKIAABCDEFGHIJKLMNOP"
  [ "$status" -eq 2 ]
  registro BLOCKED aws_key "$f"
}

@test "aviso del clasificador (classifier_warn): la ruta hostil queda escapada" {
  stubs ambiguous WARN dudoso
  local f="$P/docs/$MALO"
  gate "$f" "$LARGO"
  [ "$status" -eq 0 ]
  registro WARN classifier_warn "$f"
  jq -e '.label == "ambiguous" and .confidence == "0.9"' "$LOG"
}

@test "aviso en destino protegido (classifier_confidential_protected): la ruta hostil queda escapada" {
  stubs confidential BLOCK confidential_high_confidence
  local f="$P/vaults/$MALO"
  gate "$f" "$LARGO"
  [ "$status" -eq 0 ]
  registro WARN classifier_confidential_protected "$f"
  jq -e '.dest == "protected" and .label == "confidential"' "$LOG"
}

@test "bloqueo previo al respaldo (_dsg_log): la ruta hostil queda escapada" {
  eval "$(awk '/^_dsg_log\(\) \{/,/^}/' "$HOOK")"
  CLAUDE_PROJECT_DIR="$P" _dsg_log watchdog_deadline "$MALO"
  registro BLOCKED watchdog_deadline "$MALO"
}

@test "_dsg_log sin jq deja constancia del bloqueo sin datos ajenos" {
  eval "$(awk '/^_dsg_log\(\) \{/,/^}/' "$HOOK")"
  jq() { return 127; }
  CLAUDE_PROJECT_DIR="$P" _dsg_log watchdog_deadline "$MALO"
  unset -f jq
  jq -e '.verdict == "BLOCKED" and .reason == "registro_sin_jq" and (has("file") | not)' "$LOG"
}
