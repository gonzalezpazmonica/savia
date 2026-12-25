#!/usr/bin/env bats
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md y SE-436 (guard de cúpulas)
# Un directorio con muchos ficheros normales se puede analizar entero: no «puede esconder un enlace».
# Un enlace hacia una cúpula se encuentra igual, y por encima del tope de análisis se sigue preguntando.
# Script bajo prueba: .claude/hooks/dome-guard.sh (set -uo pipefail) y su gemelo TypeScript.
# Los topes por directorio se prueban en tests/python/test_dome_guard_caps.py y en
# scripts/opencode-plugin/savia-gates/__tests__/dome-guard-caps.test.ts, sin crear los ficheros.

SCRIPT=".claude/hooks/dome-guard.sh"

setup_file() {
  export BASE="${BATS_FILE_TMPDIR}/cupulas"
  mkdir -p "$BASE/ws/vaults/Cup" "$BASE/ws/vaults/Secreta" "$BASE/ws/projects/savia-vaults" \
           "$BASE/runs" "$BASE/con-enlace" "$BASE/cadena"
  cat > "$BASE/ws/projects/savia-vaults/savia-vaults.domes.json" <<EOF
{"version":1,"domes":{
 "Cup":{"name":"Cup","path":"$BASE/ws/vaults/Cup","confidentiality":"N2"},
 "Secreta":{"name":"Secreta","path":"$BASE/ws/vaults/Secreta","confidentiality":"N3"}}}
EOF
  echo nota > "$BASE/ws/vaults/Cup/nota.md"
  # 5001 ficheros normales: justo por encima del tope anterior.
  python3 - "$BASE" <<'EOF'
import os, sys
base = sys.argv[1]
for i in range(5001):
    open(f"{base}/runs/f{i}.cadena", "w").close()
os.symlink(f"{base}/ws/vaults/Cup", f"{base}/con-enlace/zz-atajo")
os.symlink(f"{base}/ws/vaults/Cup", f"{base}/cadena/segundo")
os.symlink(f"{base}/cadena/segundo", f"{base}/cadena/primero")
EOF
}

setup() {
  cd "$BATS_TEST_DIRNAME/.." || return 1
  ROOT="$(pwd -P)"
  WS="$BASE/ws"
  TS_CLI="$ROOT/scripts/opencode-plugin/savia-gates/__tests__/dome-guard-cli.ts"
  if command -v bun >/dev/null 2>&1; then TS_RUNTIME="bun"
  elif [[ -x "$HOME/.bun/bin/bun" ]]; then TS_RUNTIME="$HOME/.bun/bin/bun"
  else TS_RUNTIME="node --experimental-strip-types --no-warnings"; fi
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_HOOK_PROFILE=standard
  export SAVIA_DOME_GRANTS_DIR="$BASE/grants" SAVIA_DOME_READ_DIR="$BASE/read"
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN SAVIA_SPACE_DOMES_FILE
}

teardown() {
  cd /
}

payload() {
  jq -nc --arg t "$1" --argjson i "$2" --arg d "$WS" '{tool_name:$t,tool_input:$i,cwd:$d,session_id:"s"}'
}

llama() {
  run bash "${HOOKS_DIR:-$ROOT/.claude/hooks}/dome-guard.sh" <<< "$(payload "$1" "$2")"
}

llama_ts() {
  # shellcheck disable=SC2086
  $TS_RUNTIME "$TS_CLI" --root "$WS" <<< "$(payload "$1" "$2")" | jq -r .decision
}

in_glob() { jq -nc --arg p "$1" '{pattern:"*.cadena",path:$p}'; }
in_grep() { jq -nc --arg p "$1" '{pattern:"^PR ",path:$p,glob:"*.cadena"}'; }
in_bash() { jq -nc --arg c "$1" '{command:$c}'; }

# El hook bash y su gemelo TypeScript tienen que dar el mismo veredicto.
pasa() {
  llama "$1" "$2"
  [[ "$status" -eq 0 && -z "$output" ]] || { echo "rc=$status $output"; return 1; }
  local ts
  ts="$(llama_ts "$1" "$2")"
  [[ "$ts" == pass ]] || { echo "TS=$ts: $1 $2"; return 1; }
}

frena() {
  llama "$1" "$2"
  [[ "$output" == *'"permissionDecision": "ask"'* || "$output" == *'"permissionDecision": "deny"'* \
     || "$output" == *'"permissionDecision":"ask"'* ]] || { echo "PASA: $1 $2 -> $output"; return 1; }
  local ts
  ts="$(llama_ts "$1" "$2")"
  [[ "$ts" == ask || "$ts" == deny ]] || { echo "TS=$ts: $1 $2"; return 1; }
}

@test "Glob y Grep en un directorio de 5001 registros fuera de las cúpulas pasan" {
  pasa Glob "$(in_glob "$BASE/runs")"
  pasa Grep "$(in_grep "$BASE/runs")"
}

@test "una orden bash que lee esos registros pasa" {
  pasa Bash "$(in_bash "cd $BASE/runs && grep -l '^PR ' *.cadena | head -3")"
}

@test "un comodín sobre esos registros pasa; el que alcanza una cúpula, no" {
  pasa Bash "$(in_bash "tail -n 1 $BASE/runs/*.cadena")"
  frena Bash "$(in_bash "tail -n 1 $BASE/con-enlace/*")"
  frena Bash "$(in_bash "cat $WS/vaults/*/nota.md")"
  frena Bash "$(in_bash "rm -rf $BASE/*")"
}

@test "un enlace a una cúpula al final de un directorio grande se sigue viendo" {
  ln -s "$WS/vaults/Cup" "$BASE/runs/zz-atajo"
  local fallo=0
  frena Glob "$(in_glob "$BASE/runs")" || fallo=1
  frena Grep "$(in_grep "$BASE/runs")" || fallo=1
  frena Bash "$(in_bash "tail -n 1 $BASE/runs/*")" || fallo=1
  unlink "$BASE/runs/zz-atajo"
  [[ "$fallo" -eq 0 ]]
}

@test "block: un enlace que apunta a otro enlace llega igual a la cúpula" {
  frena Glob "$(in_glob "$BASE/cadena")"
  frena Grep "$(in_grep "$BASE/cadena")"
  frena Bash "$(in_bash "cat $BASE/cadena/primero/nota.md")"
}

@test "block: un fichero normal cambiado por un enlace a la cúpula se frena en la llamada siguiente" {
  pasa Glob "$(in_glob "$BASE/runs")"
  mv "$BASE/runs/f0.cadena" "$BASE/f0.guardado"
  ln -s "$WS/vaults/Cup/nota.md" "$BASE/runs/f0.cadena"
  local fallo=0
  frena Glob "$(in_glob "$BASE/runs")" || fallo=1
  frena Bash "$(in_bash "tail -n 1 $BASE/runs/*.cadena")" || fallo=1
  mv -f "$BASE/f0.guardado" "$BASE/runs/f0.cadena"
  [[ "$fallo" -eq 0 ]]
}

@test "block large: un comodín que lista más entradas que el tope total se frena" {
  # Sin crear más ficheros: cada `veces/dN/../../runs` vuelve a listar los mismos 5001.
  local tope veces d
  tope="$(sed -n 's/^MAX_LISTED = \([0-9_]*\).*/\1/p' "$ROOT/.claude/hooks/lib/dome_guard.py" | tr -d _)"
  veces=$((tope / 5001 + 1))
  mkdir "$BASE/veces"
  for ((d = 0; d < veces; d++)); do mkdir "$BASE/veces/d$d"; done
  frena Bash "$(in_bash "tail -n 1 $BASE/veces/*/../../runs/*.cadena")"
}

@test "block: las herramientas de lectura sobre las cúpulas siguen frenadas" {
  frena Read "$(jq -nc --arg p "$WS/vaults/Cup/nota.md" '{file_path:$p}')"
  frena Glob "$(in_glob "$WS/vaults/Cup")"
  frena Grep "$(in_grep "$WS")"
  frena Grep "$(in_grep "$BASE")"
  llama Read "$(jq -nc --arg p "$WS/vaults/Secreta/x.md" '{file_path:$p}')"
  [[ "$output" == *'"deny"'* ]]
}

@test "block: las órdenes sobre las cúpulas siguen frenadas, también envueltas y compuestas" {
  local c=vaults/Cup cmd fallos=0
  local ordenes=(
    "cat $c/nota.md"
    "ls; cat $c/nota.md"
    "true && head $c/nota.md"
    "false || tail $c/nota.md"
    "cat $c/nota.md | wc -l"
    $'ls\ncat vaults/Cup/nota.md'
    "cat \"$c/nota.md"
    "echo \$(cat $c/nota.md)"
    "sudo rm -rf $c"
    "env rm -r $c"
    "echo $c | xargs rm -rf"
    "bash -c 'rm -rf $c'"
    "find $c -delete"
    "find vaults -name '*.md' -exec rm {} +"
    "cd $c && git checkout ."
    "git switch otra -- $c"
    "git merge x; cp $c/nota.md /tmp/x"
    "git read-tree -u HEAD -- ; rm -rf vaults"
    "rm -rf $BASE"
    "ls -R $WS/vaults"
  )
  for cmd in "${ordenes[@]}"; do
    frena Bash "$(in_bash "$cmd")" || fallos=$((fallos + 1))
  done
  [[ "$fallos" -eq 0 ]]
}

@test "empty o invalid: payload vacío o sin ruta: el guard no lo da por bueno" {
  run bash "${HOOKS_DIR:-$ROOT/.claude/hooks}/dome-guard.sh" <<< ""
  [[ "$output" == *'"ask"'* ]]
  frena Read '{}'
}

@test "nonexistent: un directorio que no existe no alcanza ninguna cúpula" {
  pasa Grep "$(in_grep "$BASE/no-existe")"
}
