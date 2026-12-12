#!/usr/bin/env bats
# Auditoría externa Codex 2026-12-11 (soberanía de datos), hallazgos P1:
#   P1-2: block-pat-file-write.sh concedía las excepciones tests/ y docs/ por subcadena antes de
#         canonicalizar: `docs/../secrets_pat.txt` salía 0 y la ruta canónica salía 2.
#   P1-3: data-sovereignty-gate (bash y TS) solo cruzaba lo ya escrito con el patrón Server/Password
#         y solo clasificaba contenido de más de 50 caracteres: dos escrituras de 34 caracteres de
#         base64 que recompuestas decodifican a un texto confidencial pasaban las dos.
# Todo en directorios temporales y con clasificador y decisor simulados: sin red ni ~/.savia.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PAT_HOOK="$REPO/.claude/hooks/block-pat-file-write.sh"
  GATE="$REPO/.claude/hooks/data-sovereignty-gate.sh"
  TS_GATE="$REPO/.opencode/plugins/guards/data-sovereignty-gate.ts"
  BUN_BIN="$(command -v bun || echo "$HOME/.bun/bin/bun")"
  P="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$P/scripts" "$P/output" "$P/docs"
  # Clasificador simulado: confidencial si el texto que recibe contiene la marca del informe.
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
  unset SAVIA_SHIELD_ENABLED SAVIA_PAT_BLOCK
  SECRETO="N3: informe clínico sintético, paciente ficticio."
  B64="$(printf '%s' "$SECRETO" | base64 -w0)"
  FRAG_A="${B64:0:34}"
  FRAG_B="${B64:34}"
}

pat() { printf '{"tool_input":{"file_path":"%s"}}' "$1" | bash "$PAT_HOOK"; }

gate_write() {  # gate_write <ruta> <contenido>
  jq -nc --arg p "$1" --arg c "$2" '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' | bash "$GATE"
}

# --- P1-2: «..» no evade el bloqueo de rutas PAT ---

@test "PAT: docs/../secrets_pat.txt se bloquea (exit 2) igual que la ruta canónica" {
  run pat "secrets_pat.txt"
  [ "$status" -eq 2 ]
  run pat "docs/../secrets_pat.txt"
  [ "$status" -eq 2 ]
}

@test "PAT: tests/../scripts/github-pat.txt y docs/a/../../x-token.json se bloquean" {
  run pat "tests/../scripts/github-pat.txt"
  [ "$status" -eq 2 ]
  run pat "docs/a/../../x-token.json"
  [ "$status" -eq 2 ]
}

@test "PAT: sin regresión, docs/ y tests/ legítimos siguen permitidos" {
  run pat "docs/rules/domain/github-pat.md"
  [ "$status" -eq 0 ]
  run pat "tests/structure/test-github-pat.txt"
  [ "$status" -eq 0 ]
  run pat "docs/../scripts/parallel-dispatch.sh"
  [ "$status" -eq 0 ]
}

# --- P1-3: escrituras fragmentadas en base64 (hook bash) ---

@test "gate bash: dos fragmentos base64 de 34 caracteres que recompuestos son confidenciales: el segundo se bloquea" {
  [ "${#FRAG_A}" -eq 34 ]
  run gate_write "$P/docs/frag.md" "$FRAG_A"
  [ "$status" -eq 0 ]
  printf '%s' "$FRAG_A" > "$P/docs/frag.md"
  run gate_write "$P/docs/frag.md" "$FRAG_B"
  [ "$status" -eq 2 ]
}

@test "gate bash: fragmentos separados por salto de línea también se recomponen" {
  printf '%s\n' "$FRAG_A" > "$P/docs/frag2.md"
  run gate_write "$P/docs/frag2.md" "$FRAG_B"
  [ "$status" -eq 2 ]
}

@test "gate bash: un bloque base64 corto que decodifica a texto confidencial se bloquea" {
  run gate_write "$P/docs/solo.md" "$B64"
  [ "$status" -eq 2 ]
}

@test "gate bash: sin regresión, fragmentos base64 inocuos se permiten" {
  ok="$(printf '%s' 'texto público de ejemplo sin nada sensible' | base64 -w0)"
  printf '%s' "${ok:0:30}" > "$P/docs/ok.md"
  run gate_write "$P/docs/ok.md" "${ok:30}"
  [ "$status" -eq 0 ]
}

@test "gate bash: sin regresión, identificadores largos que no son base64 se permiten" {
  run gate_write "$P/docs/id.md" "AbstractSingletonProxyFactoryBeanImplementation"
  [ "$status" -eq 0 ]
}

# --- P1-3: gate TS de OpenCode ---

run_ts() {  # run_ts <ruta> <contenido>; imprime BLOQUEA o PERMITE
  "$BUN_BIN" -e "
    const { dataSovereigntyGate } = await import('$TS_GATE');
    try { await dataSovereigntyGate({ tool: 'write' }, { args: { filePath: process.argv[1], content: process.argv[2] } }); console.log('PERMITE') }
    catch { console.log('BLOQUEA') }
  " "$1" "$2" 2>/dev/null
}

@test "gate TS: fragmentos base64 recompuestos confidenciales: el segundo se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  [ "$(run_ts "$P/docs/tsfrag.md" "$FRAG_A")" = "PERMITE" ]
  printf '%s' "$FRAG_A" > "$P/docs/tsfrag.md"
  [ "$(run_ts "$P/docs/tsfrag.md" "$FRAG_B")" = "BLOQUEA" ]
}

@test "gate TS: sin regresión, fragmentos inocuos se permiten" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  ok="$(printf '%s' 'texto público de ejemplo sin nada sensible' | base64 -w0)"
  printf '%s' "${ok:0:30}" > "$P/docs/tsok.md"
  [ "$(run_ts "$P/docs/tsok.md" "${ok:30}")" = "PERMITE" ]
}
