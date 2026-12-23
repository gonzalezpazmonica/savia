#!/usr/bin/env bats
# Ref: PR #1839, P1-1 · segunda tanda: los demás guards que bloquean.
# Con `set -o pipefail`, `printf … | grep -q` acaba en 141 cuando grep acierta antes de que el
# productor termine, y el acierto se lee como «nada». Cada caso pone el dato en la primera línea y
# más de 64 KB detrás (salvo donde el hook recorta el contenido, que se indica).

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="$ROOT/.claude/hooks"

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME" "$BATS_TEST_TMPDIR/vacio"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  export SAVIA_DOD_GATE_MODE=block SAVIA_DOD_GATE_LOG_DIR="$BATS_TEST_TMPDIR/log"
  unset SAVIA_DELEGATION_DEPTH SAVIA_AUTONOMOUS_MODE SAVIA_AUTONOMOUS_SKILL SAVIA_PROTECTED_JOB_OVERRIDE
  unset SAVIA_PERMISSION_MODE SAVIA_AUTO_MEMORY_DIR CLAUDE_CONFIG_DIR SAVIA_VERIFIED_MEMORY_DISABLED
  unset SAVIA_DOD_GATE SAVIA_DOD_STATUS_MODE SAVIA_TRUSTED_BIN_DIRS
}

# repite LÍNEA N → N copias.
repite() { local i; for ((i = 0; i < $2; i++)); do printf '%s\n' "$1"; done; }
# grande DATO [RELLENO] → DATO en la primera línea y unos 160 KB detrás.
grande() { printf '%s\n' "$1"; repite "${2:-echo relleno inofensivo numero .........}" 4000; }

# hook NOMBRE → ejecuta el hook con in.json.
hook() { bash "$HOOKS/$1" < "$BATS_TEST_TMPDIR/in.json"; }
orden() { jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
escritura() { jq -Rsc --arg p "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
agente() { jq -Rsc '{tool_name:"Agent",tool_input:{prompt:.,subagent_type:"general-purpose"}}' > "$BATS_TEST_TMPDIR/in.json"; }
respuesta() {
  jq -Rsc '{type:"assistant",message:{content:[{type:"text",text:.}]}}' > "$BATS_TEST_TMPDIR/transcript.jsonl"
  # session_id con «/» sin directorio: los contadores antibucle no se escriben y cada caso evalúa.
  jq -nc --arg t "$BATS_TEST_TMPDIR/transcript.jsonl" '{session_id:"x/no-existe",transcript_path:$t}' \
    > "$BATS_TEST_TMPDIR/in.json"
}

repo_savia_en_main() {
  git -C "$BATS_TEST_TMPDIR" init -q -b main savia
  git -C "$BATS_TEST_TMPDIR/savia" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m base
}

@test "git-discipline: cada orden destructiva al principio de una entrada grande bloquea" {
  local d fallos=""
  for d in ': > /etc/hosts' 'mkfs.ext4 /dev/sda1' 'chown -R nadie /home/x' 'git reset --hard' \
    'git clean -fd' 'git stash' 'git checkout .' 'git push origin --delete main'; do
    grande "$d" | orden
    run hook agent-git-discipline.sh
    [[ "$status" -eq 2 && "$output" == *"BLOCKED [agent-git-discipline]"* ]] || fallos="$fallos «$d»($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "git-discipline: miles de dd a un disco bloquean (la cadena de greps supera 64 KB)" {
  repite 'dd if=a of=/dev/sda' 8000 | orden
  run hook agent-git-discipline.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"dispositivo de bloque"* ]]
}

@test "git-discipline: el aviso de git add -A no se pierde en una entrada grande" {
  { echo 'git add -A'; repite 'echo relleno inofensivo numero .........' 4000; } | orden
  run hook agent-git-discipline.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARN [agent-git-discipline]"* ]]
}

@test "git-discipline control: entrada grande sin orden destructiva pasa" {
  grande 'git status' | orden
  run hook agent-git-discipline.sh
  [ "$status" -eq 0 ]
}

@test "bash-global: git commit en main al principio de una orden grande bloquea" {
  repo_savia_en_main
  grande 'git commit -m x' | orden
  cd "$BATS_TEST_TMPDIR/savia"
  run hook validate-bash-global.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"rama 'main'"* ]]
}

@test "bash-global sin resolvedor: commit suelto en una orden grande falla cerrado" {
  local b="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$b"
  for t in bash cat grep sed tr timeout jq git dirname basename realpath date mkdir sort wc head cut env uname; do
    ln -sf "$(command -v "$t")" "$b/$t"
  done
  export SAVIA_TRUSTED_BIN_DIRS="$b"
  grande 'x -C /tmp/r commit -m x' | orden
  run hook validate-bash-global.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"resolvedor de destino no disponible"* ]]
}

@test "referencias gitignored: cada regla con el dato al principio bloquea (30000 caracteres, >64 KB en UTF-8)" {
  # El hook recorta a 30000 caracteres: el relleno es de 4 bytes por carácter.
  local d fallos=""
  for d in "ver out""put/20260101-x.md" "ver private-agent-""memory/a" "ver config"".local/x" \
    "sco""re 90/""100" "debt-sco""re: 7/""10" "3 vulnerabilities ""found" "projects/pp/.human""-maps/m"; do
    { printf '%s\n' "$d"; repite '🌿🌿🌿🌿🌿🌿🌿🌿' 3300; } | escritura "$WS/scripts/nuevo.sh"
    run hook block-gitignored-references.sh
    [[ "$status" -eq 2 && "$output" == *"Contenido gitignored"* ]] || fallos="$fallos «$d»($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "memoria verificada: cada forma de cita al principio de una nota grande se reconoce" {
  local d fallos=""
  for d in 'visto en scripts/foo.sh:42' '[nota](docs/x.pdf)' 'Source: reunion' \
    'https://ejemplo.invalid/x' $'---\ntype: feedback\n---'; do
    grande "$d" 'relleno inofensivo numero ......' | escritura "$HOME/.claude/projects/p/memory/nota.md"
    run hook memory-verified-gate.sh
    [[ "$status" -eq 0 ]] || fallos="$fallos «$d»($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "memoria verificada control: nota grande sin cita bloquea" {
  grande 'una afirmacion' 'relleno inofensivo numero ......' | escritura "$HOME/.claude/projects/p/memory/nota.md"
  run hook memory-verified-gate.sh
  [ "$status" -eq 2 ]
}

@test "despacho: un encargo grande que toca CHANGELOG sin orden descendente bloquea" {
  grande 'edita el CHANGELOG' 'relleno inofensivo numero ......' | agente
  run hook agent-dispatch-validate.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"orden descendente"* ]]
}

@test "aplazamiento: la frase al principio de una respuesta grande bloquea el cierre" {
  grande 'lo dejamos para mañana' 'relleno inofensivo numero ......' | respuesta
  run hook postponement-judge.sh
  [[ "$output" == *'"decision"'* ]]
}

@test "aplazamiento: la justificación al principio de una respuesta grande permite el cierre" {
  grande 'lo dejamos para mañana, bloqueado por la revision' 'relleno inofensivo numero ......' | respuesta
  run hook postponement-judge.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *'"decision"'* ]]
}

@test "DoD-001: promesa sin acción al principio de una respuesta grande bloquea" {
  grande 'a partir de ahora lo miro' 'relleno inofensivo numero ......' | respuesta
  cd "$BATS_TEST_TMPDIR/vacio"
  run hook stop-dod-gate.sh
  [[ "$output" == *"DOD-001"* ]]
}

@test "DoD-004: estado sin comprobar al principio de una respuesta grande bloquea" {
  grande 'el proceso esta en marcha' 'relleno inofensivo numero ......' | respuesta
  run hook stop-dod-gate.sh
  [[ "$output" == *"DOD-004"* ]]
}

@test "DoD-005: pregunta en prosa seguida de muchas líneas con palabra de decisión bloquea" {
  { echo '¿lo hago?'; repite 'hago una linea de relleno inofensivo' 4000; } | respuesta
  run hook stop-dod-gate.sh
  [[ "$output" == *"DOD-005"* ]]
}

@test "DoD-002: cifra al principio sin referencia en una respuesta grande avisa" {
  grande '3/3 tests verde' 'relleno inofensivo numero ......' | respuesta
  run hook stop-dod-gate.sh
  [[ "$output" == *"DOD-002"* ]]
}

@test "DoD-002: la referencia al principio de una respuesta grande evita el aviso" {
  { echo '3/3 tests verde, ver tests/x.bats:1'; repite 'relleno inofensivo numero ......' 4000; } | respuesta
  run hook stop-dod-gate.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"DOD-002"* ]]
}

@test "job protegido: el agente al principio de una lista de más de 64 KB bloquea" {
  { echo 'protected_agents:'; echo '  - agente-caro'; local i
    for ((i = 0; i < 6000; i++)); do echo "  - agente-relleno-$i"; done; } > "$WS/.opencode/protected-jobs.yaml"
  export SAVIA_AUTONOMOUS_MODE=1
  echo '{"tool_name":"Task","tool_input":{"subagent_type":"agente-caro"}}' > "$BATS_TEST_TMPDIR/in.json"
  run hook protected-job-guard.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"PROTECTED_JOB_NAMES"* ]]
}

@test "solo lectura: un rm seguido de muchas líneas cortas bloquea y la orden no llega a grep por tubería" {
  # El hook recorta a 600 caracteres: cabe en la tubería y el fallo es una carrera (medido: 3 de 200
  # con la máquina cargada). No se puede forzar en un test, así que el rojo determinista es la forma:
  # la orden no puede ir a `grep -q` por tubería.
  export SAVIA_PERMISSION_MODE=read-only
  { echo 'rm fichero'; repite x 280; } | orden
  local i
  for ((i = 0; i < 20; i++)); do
    run hook permission-mode-gate.sh
    [ "$status" -eq 2 ]
  done
  run grep -cE '"\$TOOL_INPUT" *\| *grep' "$HOOKS/permission-mode-gate.sh"
  [ "$output" = "0" ]
}
