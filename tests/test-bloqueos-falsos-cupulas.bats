#!/usr/bin/env bats
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md y SE-436 (guard de cúpulas)
# Un directorio con muchos ficheros normales se puede analizar entero: no «puede esconder un enlace».
# Un enlace hacia una cúpula se encuentra igual, y por encima del tope de análisis se sigue preguntando.
# Script bajo prueba: .claude/hooks/dome-guard.sh (set -uo pipefail) y su gemelo TypeScript.

SCRIPT=".claude/hooks/dome-guard.sh"

setup_file() {
  export BASE="${BATS_FILE_TMPDIR}/cupulas"
  mkdir -p "$BASE/ws/vaults/Cup" "$BASE/ws/vaults/Secreta" "$BASE/ws/projects/savia-vaults" \
           "$BASE/runs" "$BASE/con-enlace" "$BASE/muchos-dirs" "$BASE/enorme"
  cat > "$BASE/ws/projects/savia-vaults/savia-vaults.domes.json" <<EOF
{"version":1,"domes":{
 "Cup":{"name":"Cup","path":"$BASE/ws/vaults/Cup","confidentiality":"N2"},
 "Secreta":{"name":"Secreta","path":"$BASE/ws/vaults/Secreta","confidentiality":"N3"}}}
EOF
  echo nota > "$BASE/ws/vaults/Cup/nota.md"
  python3 - "$BASE" <<'EOF'
import os, sys
base = sys.argv[1]
def files(d, n):
    for i in range(n):
        open(f"{base}/{d}/f{i}.cadena", "w").close()
files("runs", 6000)
files("con-enlace", 6000)
os.symlink(f"{base}/ws/vaults/Cup", f"{base}/con-enlace/zz-atajo")
for i in range(5001):
    os.mkdir(f"{base}/muchos-dirs/d{i}")
files("enorme", 100001)
EOF
}

setup() {
  cd "$BATS_TEST_DIRNAME/.." || return 1
  ROOT="$(pwd -P)"
  WS="$BASE/ws"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_HOOK_PROFILE=standard
  export SAVIA_DOME_GRANTS_DIR="$BASE/grants" SAVIA_DOME_READ_DIR="$BASE/read"
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN SAVIA_SPACE_DOMES_FILE
}

teardown() {
  cd /
}

llama() {
  local tool="$1" input="$2"
  run bash "${HOOKS_DIR:-$ROOT/.claude/hooks}/dome-guard.sh" <<< "$(jq -nc --arg t "$tool" --argjson i "$input" --arg d "$WS" \
    '{tool_name:$t,tool_input:$i,cwd:$d,session_id:"s"}')"
}

in_glob() { jq -nc --arg p "$1" '{pattern:"*.cadena",path:$p}'; }
in_grep() { jq -nc --arg p "$1" '{pattern:"^PR ",path:$p,glob:"*.cadena"}'; }
in_bash() { jq -nc --arg c "$1" '{command:$c}'; }

pasa() {
  llama "$1" "$2"
  [[ "$status" -eq 0 && -z "$output" ]] || { echo "rc=$status $output"; return 1; }
}

frena() {
  llama "$1" "$2"
  [[ "$output" == *'"permissionDecision": "ask"'* || "$output" == *'"permissionDecision": "deny"'* \
     || "$output" == *'"permissionDecision":"ask"'* ]] || { echo "PASA: $1 $2 -> $output"; return 1; }
}

@test "Glob y Grep en un directorio de 6000 registros fuera de las cúpulas pasan" {
  pasa Glob "$(in_glob "$BASE/runs")"
  pasa Grep "$(in_grep "$BASE/runs")"
}

@test "una orden bash que lee esos registros pasa" {
  pasa Bash "$(in_bash "cd $BASE/runs && grep -l '^PR ' *.cadena | head -3")"
}

@test "un comodín sobre esos registros pasa; el que alcanza una cúpula, no" {
  pasa Bash "$(in_bash "tail -n 1 $BASE/runs/*.cadena")"
  frena Bash "$(in_bash "tail -n 1 $BASE/con-enlace/*")"
  frena Bash "$(in_bash "tail -n 1 $BASE/enorme/*.cadena")"
  frena Bash "$(in_bash "cat $WS/vaults/*/nota.md")"
  frena Bash "$(in_bash "rm -rf $BASE/*")"
}

@test "un enlace a una cúpula al final de un directorio grande se sigue viendo" {
  frena Glob "$(in_glob "$BASE/con-enlace")"
  frena Grep "$(in_grep "$BASE/con-enlace")"
}

@test "block boundary: por encima del tope de directorios y enlaces se sigue preguntando" {
  frena Glob "$(in_glob "$BASE/muchos-dirs")"
}

@test "block large: por encima del tope de entradas listadas se sigue preguntando" {
  frena Grep "$(in_grep "$BASE/enorme")"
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
    llama Bash "$(in_bash "$cmd")"
    [[ "$output" == *'"ask"'* || "$output" == *'"deny"'* ]] || { echo "PASA: $cmd"; fallos=$((fallos + 1)); }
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
