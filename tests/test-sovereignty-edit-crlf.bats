#!/usr/bin/env bats
# Revisión del tren A (#1836), hallazgo 2: un Edit sobre un fichero CRLF con old_string
# de varias líneas en LF (o al revés) no debe bloquearse como «no calculable», y el
# secreto recompuesto por ese Edit se sigue bloqueando. Los dos gates, misma entrada.
# Ref: docs/propuestas/SE-314-sovereignty-classifier-redesign.md

setup() {
  set -uo pipefail
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATE="$REPO/.claude/hooks/data-sovereignty-gate.sh"
  TS_GATE="$REPO/.opencode/plugins/guards/data-sovereignty-gate.ts"
  BUN_BIN="$(command -v bun || echo "$HOME/.bun/bin/bun")"
  P="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$P/scripts" "$P/docs"
  cat > "$P/scripts/sovereignty-classify.sh" <<'SH'
#!/usr/bin/env bash
t=$(cat)
if [[ "$t" == *"paciente ficticio"* ]]; then
  printf '{"label":"confidential","confidence":0.95}'
else
  printf '{"label":"public","confidence":0.5}'
fi
SH
  cat > "$P/scripts/sovereignty-decide.sh" <<'SH'
#!/usr/bin/env bash
l=$(jq -r .label)
if [[ "$l" == "confidential" ]]; then
  echo '{"action":"BLOCK","reason":"confidential_high_confidence","label":"confidential","confidence":0.95,"hard_block":false}'; exit 1
fi
echo '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
SH
  chmod +x "$P/scripts/"*.sh
  export CLAUDE_PROJECT_DIR="$P" SAVIA_SHIELD_PORT=65535 SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED
  F="$P/docs/nota.md"
  B64="$(printf '%s' "N3: informe clínico sintético, paciente ficticio." | base64 -w0)"
}

payload() {  # payload <tool> <old> <new>
  jq -nc --arg t "$1" --arg p "$F" --arg o "$2" --arg n "$3" \
    '{tool_name:$t,tool_input:{file_path:$p,old_string:$o,new_string:$n}}'
}
gate_bash() { payload Edit "$1" "$2" | bash "$GATE"; }
gate_ts() {
  payload edit "$1" "$2" > "$BATS_TEST_TMPDIR/in.json"
  "$BUN_BIN" -e '
    const { dataSovereigntyGate } = await import(process.argv[1]);
    const d = await Bun.file(process.argv[2]).json();
    try {
      await dataSovereigntyGate({ tool: d.tool_name }, { args: d.tool_input });
    } catch (e) { console.error(e.message); process.exit(2); }
  ' "$TS_GATE" "$BATS_TEST_TMPDIR/in.json"
}

@test "bash: fichero CRLF y old_string LF de varias líneas pasa" {
  printf 'uno\r\ndos\r\ntres\r\n' > "$F"
  run gate_bash $'uno\ndos' $'uno\nDOS'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "ts: fichero CRLF y old_string LF de varias líneas pasa" {
  printf 'uno\r\ndos\r\ntres\r\n' > "$F"
  run gate_ts $'uno\ndos' $'uno\nDOS'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "ts: fichero LF y old_string CRLF de varias líneas pasa" {
  printf 'uno\ndos\ntres\n' > "$F"
  run gate_ts $'uno\r\ndos' $'uno\r\nDOS'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "bash: fichero LF y old_string CRLF de varias líneas pasa" {
  printf 'uno\ndos\ntres\n' > "$F"
  run gate_bash $'uno\r\ndos' $'uno\r\nDOS'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "los dos gates: un secreto recompuesto por un Edit sobre CRLF se sigue bloqueando" {
  printf 'cabecera\r\n%s\r\nHUECO\r\n' "${B64:0:34}" > "$F"
  run gate_bash $'\nHUECO' "${B64:34}"
  [ "$status" -eq 2 ] || { echo "bash: $output"; false; }
  run gate_ts $'\nHUECO' "${B64:34}"
  [ "$status" -eq 2 ] || { echo "ts: $output"; false; }
}

@test "los dos gates: rechaza el secreto de new_string CRLF sobre un fichero empty" {
  : > "$F"
  run gate_bash $'uno\r\ndos' $'uno\r\n'"$B64"
  [ "$status" -eq 2 ] || { echo "bash: $output"; false; }
  run gate_ts $'uno\r\ndos' $'uno\r\n'"$B64"
  [ "$status" -eq 2 ] || { echo "ts: $output"; false; }
}

@test "los dos gates: old_string boundary de un solo salto CRLF sobre LF pasa" {
  printf 'uno\ndos\n' > "$F"
  run gate_bash $'\r\n' $'\r\n'
  [ "$status" -eq 0 ] || { echo "bash: $output"; false; }
  run gate_ts $'\r\n' $'\r\n'
  [ "$status" -eq 0 ] || { echo "ts: $output"; false; }
}

@test "los dos gates: large, fichero CRLF de miles de líneas con old_string LF pasa" {
  printf 'linea %s\r\n' {1..3000} > "$F"
  run gate_bash $'linea 2999\nlinea 3000' $'linea 2999\nfin'
  [ "$status" -eq 0 ] || { echo "bash: $output"; false; }
  run gate_ts $'linea 2999\nlinea 3000' $'linea 2999\nfin'
  [ "$status" -eq 0 ] || { echo "ts: $output"; false; }
}

@test "los dos gates: falla cerrado si un secreto llega sobre un fichero nonexistent" {
  [ ! -e "$F" ]
  run gate_bash $'uno\r\ndos' "$B64"
  [ "$status" -eq 2 ] || { echo "bash: $output"; false; }
  [[ "$output" == *"BLOQUEADO"* ]]
  run gate_ts $'uno\r\ndos' "$B64"
  [ "$status" -eq 2 ] || { echo "ts: $output"; false; }
}

@test "los dos gates: rechaza un old_string que no está en el fichero (error)" {
  printf 'uno\r\ndos\r\n' > "$F"
  run gate_bash $'no\nestá' 'x'
  [ "$status" -eq 2 ]
  run gate_ts $'no\nestá' 'x'
  [ "$status" -eq 2 ]
}
