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
  # Un Write reemplaza el fichero; añadir al final es un Edit sobre la marca de cierre.
  printf '%s\n<!--fin-->' "$FRAG_A" > "$P/docs/frag.md"
  run gate_edit "$P/docs/frag.md" "<!--fin-->" "$FRAG_B"
  [ "$status" -eq 2 ]
}

@test "gate bash: fragmentos separados por salto de línea también se recomponen" {
  printf '%s\n<!--fin-->' "$FRAG_A" > "$P/docs/frag2.md"
  run gate_edit "$P/docs/frag2.md" "<!--fin-->" "$FRAG_B"
  [ "$status" -eq 2 ]
}

@test "gate bash: un bloque base64 corto que decodifica a texto confidencial se bloquea" {
  run gate_write "$P/docs/solo.md" "$B64"
  [ "$status" -eq 2 ]
}

@test "gate bash: sin regresión, fragmentos base64 inocuos se permiten" {
  ok="$(printf '%s' 'texto público de ejemplo sin nada sensible' | base64 -w0)"
  printf '%s\n<!--fin-->' "${ok:0:30}" > "$P/docs/ok.md"
  run gate_edit "$P/docs/ok.md" "<!--fin-->" "${ok:30}"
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
  printf '%s\n<!--fin-->' "$FRAG_A" > "$P/docs/tsfrag.md"
  [ "$(run_ts_edit "$P/docs/tsfrag.md" "<!--fin-->" "$FRAG_B")" = "BLOQUEA" ]
}

@test "gate TS: sin regresión, fragmentos inocuos se permiten" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  ok="$(printf '%s' 'texto público de ejemplo sin nada sensible' | base64 -w0)"
  printf '%s\n<!--fin-->' "${ok:0:30}" > "$P/docs/tsok.md"
  [ "$(run_ts_edit "$P/docs/tsok.md" "<!--fin-->" "${ok:30}")" = "PERMITE" ]
}

# --- Revisión r1: el contenido a juzgar es el RESULTADO de la escritura, no «existente + nuevo» ---

gate_edit() {  # gate_edit <ruta> <old> <new> [replace_all]
  jq -nc --arg p "$1" --arg o "$2" --arg n "$3" --argjson r "${4:-false}" \
    '{tool_name:"Edit",tool_input:{file_path:$p,old_string:$o,new_string:$n,replace_all:$r}}' | bash "$GATE"
}

run_ts_edit() {  # run_ts_edit <ruta> <old> <new>
  "$BUN_BIN" -e "
    const { dataSovereigntyGate } = await import('$TS_GATE');
    try { await dataSovereigntyGate({ tool: 'edit' }, { args: { filePath: process.argv[1], oldString: process.argv[2], newString: process.argv[3] } }); console.log('PERMITE') }
    catch { console.log('BLOQUEA') }
  " "$1" "$2" "$3" 2>/dev/null
}

@test "gate bash r1: Edit al principio que deja FRAG_A delante de FRAG_B se bloquea" {
  printf 'cabecera\n%s' "$FRAG_B" > "$P/docs/e1.md"
  run gate_edit "$P/docs/e1.md" "cabecera" "$FRAG_A"
  [ "$status" -eq 2 ]
}

@test "gate bash r1: Edit en medio que deja FRAG_A y FRAG_B contiguos se bloquea" {
  printf '%sMARCA\nfin' "$FRAG_A" > "$P/docs/e2.md"
  run gate_edit "$P/docs/e2.md" "MARCA" "$FRAG_B"
  [ "$status" -eq 2 ]
}

@test "gate bash r1: Edit con replace_all se evalúa sobre todas las sustituciones" {
  # Solo la segunda aparición de «M» queda pegada a FRAG_B: sin replace_all se sustituye la primera y no hay secreto.
  printf 'M\nlinea\nM\n%s' "$FRAG_B" > "$P/docs/e3.md"
  run gate_edit "$P/docs/e3.md" "M" "$FRAG_A"
  [ "$status" -eq 0 ]
  run gate_edit "$P/docs/e3.md" "M" "$FRAG_A" true
  [ "$status" -eq 2 ]
}

@test "gate bash r1: Edit cuyo old_string no está en el fichero se bloquea (no se puede calcular)" {
  printf 'contenido\n' > "$P/docs/e4.md"
  run gate_edit "$P/docs/e4.md" "no-esta" "texto inocuo"
  [ "$status" -eq 2 ]
}

@test "gate bash r1: Write que reemplaza no se cruza con lo anterior (sin falso positivo)" {
  printf '%s' "$FRAG_A" > "$P/docs/w1.md"
  run gate_write "$P/docs/w1.md" "$FRAG_B"
  [ "$status" -eq 0 ]
}

@test "gate bash r1: relleno de 21000 caracteres delante no anula el texto decodificado" {
  relleno="$(python3 -c "print('relleno inocuo ' * 1400)")"
  run gate_write "$P/docs/pad.md" "${relleno} ${B64}"
  [ "$status" -eq 2 ]
}

@test "gate bash r1: Edit inocuo sobre fichero inocuo se permite" {
  printf 'cabecera\nnada' > "$P/docs/e5.md"
  run gate_edit "$P/docs/e5.md" "cabecera" "titulo"
  [ "$status" -eq 0 ]
}

@test "gate TS r1: Edit al principio que deja FRAG_A delante de FRAG_B se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf 'cabecera\n%s' "$FRAG_B" > "$P/docs/te1.md"
  [ "$(run_ts_edit "$P/docs/te1.md" "cabecera" "$FRAG_A")" = "BLOQUEA" ]
}

@test "gate TS r1: Edit en medio que deja FRAG_A y FRAG_B contiguos se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf '%sMARCA\nfin' "$FRAG_A" > "$P/docs/te2.md"
  [ "$(run_ts_edit "$P/docs/te2.md" "MARCA" "$FRAG_B")" = "BLOQUEA" ]
}

@test "gate TS r1: Edit cuyo oldString no está en el fichero se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf 'contenido\n' > "$P/docs/te3.md"
  [ "$(run_ts_edit "$P/docs/te3.md" "no-esta" "texto inocuo")" = "BLOQUEA" ]
}

@test "gate TS r1: Write que reemplaza no se cruza con lo anterior (sin falso positivo)" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf '%s' "$FRAG_A" > "$P/docs/tw1.md"
  [ "$(run_ts "$P/docs/tw1.md" "$FRAG_B")" = "PERMITE" ]
}

@test "gate TS r1: relleno de 21000 caracteres delante no anula el texto decodificado" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  relleno="$(python3 -c "print('relleno inocuo ' * 1400)")"
  [ "$(run_ts "$P/docs/tpad.md" "${relleno} ${B64}")" = "BLOQUEA" ]
}

# --- Revisión r1 P2: el enlace simbólico no evade las exenciones de rutas PAT ---

@test "PAT r1: docs/enlace -> .. no evade el bloqueo de secrets_pat.txt" {
  mkdir -p "$P/docs"
  ln -s .. "$P/docs/enlace"
  run pat "$P/docs/enlace/secrets_pat.txt"
  [ "$status" -eq 2 ]
}

# --- Revisión r2: Edit que BORRA el separador recompone el secreto ---

run_ts_edit_del() {  # run_ts_edit_del <ruta> <old>  (newString vacío)
  "$BUN_BIN" -e "
    const { dataSovereigntyGate } = await import('$TS_GATE');
    try { await dataSovereigntyGate({ tool: 'edit' }, { args: { filePath: process.argv[1], oldString: process.argv[2], newString: '' } }); console.log('PERMITE') }
    catch { console.log('BLOQUEA') }
  " "$1" "$2" 2>/dev/null
}

largo() {  # secreto de 88+ caracteres partido en dos bloques
  SECRETO_L="N3: informe clínico sintético con datos de contacto añadidos, paciente ficticio. ok"
  B64L="$(printf '%s' "$SECRETO_L" | base64 -w0)"
  LA="${B64L:0:60}"
  LB="${B64L:60}"
}

@test "gate bash r2: Edit que borra el separador y recompone el secreto (49 caracteres) se bloquea" {
  printf '%s--%s' "$FRAG_A" "$FRAG_B" > "$P/docs/d1.md"
  run gate_edit "$P/docs/d1.md" "--" ""
  [ "$status" -eq 2 ]
}

@test "gate bash r2: Edit que borra el separador y recompone un secreto largo se bloquea" {
  largo
  printf '%s--%s' "$LA" "$LB" > "$P/docs/d2.md"
  run gate_edit "$P/docs/d2.md" "--" ""
  [ "$status" -eq 2 ]
}

@test "gate bash r2: Edit de borrado inocuo se permite" {
  printf 'uno--dos' > "$P/docs/d3.md"
  run gate_edit "$P/docs/d3.md" "--" ""
  [ "$status" -eq 0 ]
}

@test "gate TS r2: Edit que borra el separador y recompone un secreto largo se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  largo
  printf '%s--%s' "$LA" "$LB" > "$P/docs/td2.md"
  [ "$(run_ts_edit_del "$P/docs/td2.md" "--")" = "BLOQUEA" ]
}

@test "gate TS r2: Edit que borra el separador y recompone el secreto (49 caracteres) se bloquea" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf '%s--%s' "$FRAG_A" "$FRAG_B" > "$P/docs/td1.md"
  [ "$(run_ts_edit_del "$P/docs/td1.md" "--")" = "BLOQUEA" ]
}

@test "gate TS r2: Edit de borrado inocuo se permite" {
  [ -x "$BUN_BIN" ] || skip "bun no disponible"
  printf 'uno--dos' > "$P/docs/td3.md"
  [ "$(run_ts_edit_del "$P/docs/td3.md" "--")" = "PERMITE" ]
}

# --- Revisión r2 P2: coste con replace_all sobre un fichero grande ---

@test "gate bash r2: replace_all con 190 apariciones sobre 6 MB termina muy por debajo del timeout del hook" {
  python3 - "$P/docs/big.md" <<'PY'
import sys
bloque = "linea inocua de relleno sin nada sensible " * 300 + "\n"
partes = []
for i in range(480):
    partes.append(bloque)
    if i % 2 == 0 and i < 380:
        partes.append("MARCA\n")
open(sys.argv[1], "w").write("".join(partes))
PY
  inicio=$SECONDS
  run gate_edit "$P/docs/big.md" "MARCA" "titulo" true
  [ "$status" -eq 0 ]
  [ "$((SECONDS - inicio))" -le 8 ]
}
