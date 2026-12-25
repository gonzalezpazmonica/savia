#!/usr/bin/env bats
# Órdenes git de consulta, descarga y envío: las opciones, claves, variables y
# transportes que ejecutan un programa o escriben un fichero se frenan.
# Target: .claude/hooks/validate-bash-global.sh
# Motor: scripts/lib/git_op_targets.py --programs
# Port: .opencode/plugins/guards/validate-bash-global.ts
# Ref: docs/rules/domain/hook-profiles.md

setup() {
  set -uo pipefail
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="$ROOT/.claude/hooks/validate-bash-global.sh"
  ENGINE="$ROOT/scripts/lib/git_op_targets.py"
  GUARD_TS="$ROOT/.opencode/plugins/guards/validate-bash-global.ts"
  FIX="$ROOT/tests/fixtures/git-opciones"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/git-opc.XXXXXX")"
  git init -q -b agent/prueba "$WORK/repo"
  export CLAUDE_PROJECT_DIR="$WORK/repo"
}

teardown() {
  rm -rf "$WORK"
}

# Evento completo que recibe un hook PreToolUse.
event() {
  jq -cn --arg c "$1" --arg d "$WORK/repo" \
    '{session_id:"s1",hook_event_name:"PreToolUse",cwd:$d,tool_name:"Bash",tool_input:{command:$c,description:"x"}}'
}

hook() {
  run bash -c 'cd "$2" && printf "%s" "$1" | bash "$3"' _ "$(event "$1")" "$WORK/repo" "$HOOK"
}

# Recorre un corpus por el hook y deja en $output los casos que no dan el estado pedido.
corpus_bash() {
  local want="$1" file="$2" cmd st bad=0
  [ "$(jq length "$file")" -ge 40 ] || return 1
  while IFS= read -r -d '' cmd; do
    st=0
    (cd "$WORK/repo" && event "$cmd" | bash "$HOOK" >/dev/null 2>&1) || st=$?
    [ "$st" -eq "$want" ] || { echo "estado $st: $cmd"; bad=$((bad + 1)); }
  done < <(jq -j '.[] + "\u0000"' "$file")
  echo "fallos: $bad"
  [ "$bad" -eq 0 ]
}

corpus_ts() {
  local want="$1" file="$2"
  command -v bun >/dev/null 2>&1 || skip "sin bun"
  cat > "$WORK/run.ts" <<EOF
import { validateBashGlobal } from "$GUARD_TS";
const cases: string[] = await Bun.file("$file").json();
let bad = 0;
for (const command of cases) {
  let got = 0;
  try {
    await validateBashGlobal({ tool: "bash", args: { command, workdir: "$WORK/repo" } } as any, {} as any);
  } catch { got = 2; }
  if (got !== $want) { console.log("estado " + got + ": " + command); bad++; }
}
console.log("fallos: " + bad);
process.exit(bad ? 1 : 0);
EOF
  bun "$WORK/run.ts"
}

@test "el hook declara set -uo pipefail" {
  grep -q "set -uo pipefail" "$HOOK"
}

@test "premisa: la opción ejecuta el programa que nombra (solo crea un fichero vacío)" {
  printf '#!/bin/sh\n: > "%s/marca"\n' "$WORK" > "$WORK/marcar"
  chmod +x "$WORK/marcar"
  git init -q "$WORK/origen"
  run git ls-remote --upload-pack="$WORK/marcar" "$WORK/origen"
  [ "$status" -ne 0 ]
  [ -f "$WORK/marca" ]
  [ ! -s "$WORK/marca" ]
}

@test "bash: frena cada caso del inventario" {
  run corpus_bash 2 "$FIX/frena.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "bash: cero bloqueos en el corpus de lectura y descarga" {
  run corpus_bash 0 "$FIX/pasa.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "OpenCode: frena el mismo corpus" {
  run corpus_ts 2 "$FIX/frena.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "OpenCode: deja pasar el mismo corpus" {
  run corpus_ts 0 "$FIX/pasa.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "el motivo dice qué se frena y no muestra el valor" {
  hook "git fetch --upload-pack=prog-con-valor origin"
  [ "$status" -eq 2 ]
  [[ "$output" == *"--upload-pack"* ]]
  [[ "$output" != *"prog-con-valor"* ]]
}

@test "error: sin el motor, una orden con una opción de estas sigue frenada" {
  mkdir -p "$WORK/copia/.claude" "$WORK/copia/scripts"
  cp -r "$ROOT/.claude/hooks" "$WORK/copia/.claude/hooks"
  cp -r "$ROOT/scripts/lib" "$WORK/copia/scripts/lib"
  cp "$ROOT/scripts/savia-env.sh" "$WORK/copia/scripts/"
  rm "$WORK/copia/scripts/lib/git_op_targets.py"
  HOOK="$WORK/copia/.claude/hooks/validate-bash-global.sh"
  hook "git fetch --upload-pack=prog origin"
  [ "$status" -eq 2 ]
  [[ "$output" == *"fail-closed"* ]]
  hook "git status"
  [ "$status" -eq 0 ]
  hook "git log --oneline -5"
  [ "$status" -eq 0 ]
}

@test "edge: empty input, nonexistent cwd y orden sin git no emiten hallazgos" {
  run bash -c 'printf "" | python3 "$1" --programs "$2"' _ "$ENGINE" "$WORK"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash -c 'printf "ls -la" | python3 "$1" --programs "$2"' _ "$ENGINE" "$WORK/nonexistent"
  [ -z "$output" ]
  hook ""
  [ "$status" -eq 0 ]
}

@test "edge: max depth de anidamiento y orden large se resuelven sin timeout" {
  local deep="git log" i
  for i in 1 2 3 4 5 6 7 8 9; do deep="echo \$($deep)"; done
  run bash -c 'printf "%s" "$1" | timeout 5 python3 "$2" --programs "$3"' _ "$deep" "$ENGINE" "$WORK"
  [ "$status" -eq 0 ]
  [[ "$output" == *"anidada"* ]]
  local big
  big="git log $(printf 'f%.0s ' {1..5000})"
  hook "$big"
  [ "$status" -eq 0 ]
}

@test "boundary: el destino de commit y add no cambia con el modo --programs" {
  run bash -c 'printf "git -C %s add -A" "$1" | python3 "$2" "$1"' _ "$WORK/repo" "$ENGINE"
  [[ "$output" == add$'\t'* ]]
}
