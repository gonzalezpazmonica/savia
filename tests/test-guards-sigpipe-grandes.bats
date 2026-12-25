#!/usr/bin/env bats
# Ref: PR #1839, P1-1 · segunda tanda: otros guards que bloquean. No es el censo completo de tuberías
# de .claude/hooks: quedan las que leen una sola línea (no hay carrera), las de hooks que no bloquean y
# una de delegation-guard que no se alcanza (con profundidad >= 1 el hook ya ha bloqueado antes).
# Con `set -o pipefail`, `printf … | grep -q` acaba en 141 cuando grep acierta antes de que el
# productor termine, y el acierto se lee como «nada». Cada caso pone el dato en la primera línea y
# más de 64 KB detrás (salvo donde el hook recorta el contenido, que se indica).

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
# SIGPIPE_HOOKS_DIR mide la misma suite contra otra copia de los hooks (rojo antes, verde después).
HOOKS="${SIGPIPE_HOOKS_DIR:-$ROOT/.claude/hooks}"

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

# productor_lento → `echo` y `printf '%s'` entregan la primera línea, esperan y entregan el resto.
# El hook hereda las funciones: si grep cierra al acertar, el productor muere por SIGPIPE siempre, y
# no solo cuando la carrera se pierde. Sirve para textos recortados que caben en la tubería.
# Se corta con `read`: recortar con ${x%%…} cientos de KB es cuadrático en bash.
_lento() { local l; IFS= read -r l <<<"$1"; builtin printf '%s\n' "$l"; sleep 0.3; builtin printf "$2" "${1:${#l}+1}"; }
productor_lento() {
  echo() { if [[ $# -eq 1 && $1 == *$'\n'* ]]; then _lento "$1" '%s\n'; else builtin echo "$@"; fi; }
  printf() {
    if [[ $# -eq 2 && ( $1 == '%s' || $1 == '%s\n' ) && $2 == *$'\n'* ]]; then _lento "$2" "$1"
    else builtin printf "$@"; fi
  }
  export -f echo printf _lento
}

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

@test "referencias gitignored: cada regla de patrón (1-8) con el dato al principio bloquea (30000 caracteres, >64 KB en UTF-8)" {
  # El hook recorta a 30000 caracteres: el relleno es de 4 bytes por carácter.
  local d fallos=""
  for d in "ver out""put/20260101-x.md" "ver private-agent-""memory/a" "ver config"".local/x" \
    ".claude/profiles/""users/ana/x" "sco""re 90/""100" "debt-sco""re: 7/""10" "3 vulnerabilities ""found" "projects/pp/.human""-maps/m"; do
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
  productor_lento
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
  productor_lento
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

@test "solo lectura: un rm al principio de una orden de varias líneas bloquea" {
  export SAVIA_PERMISSION_MODE=read-only
  # El hook recorta a 600 caracteres: cabe en la tubería. El productor lento fuerza la carrera.
  { echo 'rm fichero'; repite x 280; } | orden
  productor_lento
  run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"SE-354"* ]]
}

# ── Regla 4: ruta de perfil de usuario real ──────────────────────────────────
PERFIL=".claude/profiles/""users"

@test "referencias gitignored: la ruta de un perfil real en un fichero nuevo bloquea" {
  printf '%s\n' "ver $PERFIL/ana/identity.md" | escritura "$WS/scripts/nuevo.sh"
  run hook block-gitignored-references.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"Ruta de perfil de usuario real"* ]]
}

@test "referencias gitignored: nombrar la plantilla en la misma línea no tapa un perfil real" {
  printf '%s\n' "copia $PERFIL/template/ en $PERFIL/ana/" | escritura "$WS/scripts/nuevo.sh"
  run hook block-gitignored-references.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"Ruta de perfil de usuario real"* ]]
}

@test "referencias gitignored control: la plantilla y los marcadores de perfil pasan" {
  printf '%s\n' "$PERFIL/template/a" "$PERFIL/{slug}/a" "$PERFIL/{usuario}/a" | escritura "$WS/scripts/nuevo.sh"
  run hook block-gitignored-references.sh
  [ "$status" -eq 0 ]
}

# ── Contrato de capas, juez de responsabilidad y hook de commit ──────────────
@test "contrato de capas: la referencia a enterprise al principio bloquea" {
  productor_lento
  { echo 'carga @.claude/enterprise/x'; repite relleno 200; } | escritura "$WS/.opencode/commands/foo.md"
  run hook validate-layer-contract.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"layer contract violation"* ]]
}

@test "juez de responsabilidad: cada atajo al principio del contenido bloquea" {
  productor_lento
  local caso patron fichero dato fallos=""
  for caso in 'S-01;cfg/test.yaml;threshold: 0.1' 'S-02;a.py;@Disabled' 'S-03;a.py;except: pass' \
    'S-04;a.sh;run --no-verify' 'S-05;pm-config.txt;min_percent: 1' 'S-06;a.py;# TO''DO arreglar'; do
    IFS=';' read -r patron fichero dato <<<"$caso"
    { builtin printf '%s\n' "$dato"; repite relleno 100; } | escritura "$WS/$fichero"
    run hook responsibility-judge.sh
    [[ "$status" -eq 2 && "$output" == *"($patron "* ]] || fallos="$fallos $patron($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "juez de responsabilidad: una marca con ticket al principio no bloquea" {
  productor_lento
  { echo '# TO''DO(#12) arreglar'; repite relleno 100; } | escritura "$WS/a.py"
  run hook responsibility-judge.sh
  [ "$status" -eq 0 ]
}

# repo_con_alta → repositorio temporal en rama agent/x con un alta preparada, en modo hard-block.
repo_con_alta() {
  git -C "$BATS_TEST_TMPDIR" init -q -b agent/x alta
  cd "$BATS_TEST_TMPDIR/alta" || return 1
  git config user.name t
  git config user.email t@t.invalid
  echo x > nuevo.txt
  git add nuevo.txt
  export PROMPT_HOOKS_MODE=hard-block
}

@test "hook de commit: fix en la primera línea de un mensaje de varias líneas se comprueba" {
  repo_con_alta
  productor_lento
  printf 'git commit -m "fix: corrige el calculo"\ngit commit -m "otra linea de relleno"\n' | orden
  run hook prompt-hook-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"says 'fix'"* ]]
}

@test "hook de commit: feat en la primera línea de un mensaje de varias líneas se comprueba" {
  repo_con_alta
  git commit -q -m alta
  git rm -q nuevo.txt
  productor_lento
  printf 'git commit -m "feat: anade el calculo"\ngit commit -m "otra linea de relleno"\n' | orden
  run hook prompt-hook-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"only deletions"* ]]
}

@test "hook de commit: CHANGELOG.md se detecta entre más de 64 KB de nombres preparados" {
  repo_con_alta
  local i relleno
  relleno=$(builtin printf 'r%.0s' {1..120})
  for ((i = 0; i < 700; i++)); do : > "z-$relleno-$i"; done
  echo x > CHANGELOG.md
  git add -A
  mkdir -p "$WS/scripts"
  printf '#!/bin/sh\nexit 1\n' > "$WS/scripts/validate-changelog-links.sh"
  chmod +x "$WS/scripts/validate-changelog-links.sh"
  echo 'git commit -m "cambios varios del dia"' | orden
  run hook prompt-hook-commit.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"CHANGELOG enlace faltante"* ]]
}

# ── Modo court y hook de ramas con PR abierta ────────────────────────────────
# repo_court FICHERO → repositorio con FICHERO modificado y revisión congelada: a.txt y >64 KB de rutas.
repo_court() {
  git -C "$BATS_TEST_TMPDIR" init -q -b agent/x court
  cd "$BATS_TEST_TMPDIR/court" || return 1
  echo uno > "$1"
  git add "$1"
  git -c user.name=t -c user.email=t@t.invalid commit -q -m base
  echo dos > "$1"
  { echo 'status: frozen'; echo 'paths:'; echo '  - a.txt'; local i
    for ((i = 0; i < 3000; i++)); do echo "  - relleno/ruta-inofensiva-numero-$i"; done; } > .review.crc
  echo '{}' > "$BATS_TEST_TMPDIR/in.json"
}

@test "scope-guard en modo court: una ruta congelada al principio de una lista grande se reconoce" {
  repo_court a.txt
  productor_lento
  run hook scope-guard.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"COURT SCOPE GUARD"* ]]
}

@test "scope-guard control: en modo court una ruta fuera de la lista bloquea" {
  repo_court fuera.txt
  productor_lento
  run hook scope-guard.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"fuera.txt"* ]]
}

# repo_con_pr → rama agent/x con PR abierta (gh simulado); origin/main tiene packages/aaa, tests/aaa
# y detrás más de 64 KB de nombres, para que `git ls-tree` siga escribiendo tras el acierto.
repo_con_pr() {
  local i blob
  mkdir -p "$BATS_TEST_TMPDIR/gh-bin"
  printf '#!/bin/sh\necho 7\n' > "$BATS_TEST_TMPDIR/gh-bin/gh"
  chmod +x "$BATS_TEST_TMPDIR/gh-bin/gh"
  export PATH="$BATS_TEST_TMPDIR/gh-bin:$PATH"
  git -C "$BATS_TEST_TMPDIR" init -q -b agent/x pr
  cd "$BATS_TEST_TMPDIR/pr" || return 1
  blob=$(git hash-object -w --stdin </dev/null)
  { builtin printf "100644 $blob\t%s\n" packages/aaa/x tests/aaa/x
    for ((i = 0; i < 6000; i++)); do builtin printf "100644 $blob\tzzz/nombre-de-relleno-bastante-largo-%s\n" "$i"; done
  } | git update-index --index-info
  git -c user.name=t -c user.email=t@t.invalid commit -q -m base
  git update-ref refs/remotes/origin/main HEAD
  echo '{}' > "$BATS_TEST_TMPDIR/in.json"
}

# preparado RUTA → añade RUTA al índice.
preparado() { git update-index --add --cacheinfo "100644,$(git hash-object -w --stdin <<<x),$1"; }

@test "PR abierta: directorios que ya están en un origin/main grande no bloquean" {
  repo_con_pr
  preparado packages/aaa/nuevo.txt
  preparado tests/aaa/nuevo.bats
  run hook pre-commit-no-new-features.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"BLOCKED"* ]]
}

@test "PR abierta control: un directorio que no está en origin/main bloquea" {
  repo_con_pr
  preparado packages/nuevo/a.txt
  preparado tests/nuevo/a.bats
  run hook pre-commit-no-new-features.sh
  [ "$status" -eq 1 ]
  [[ "$output" == *"packages/nuevo/"* && "$output" == *"tests/nuevo/"* ]]
}

# ── El changelog no promete más de lo que los hooks inspeccionan ─────────────
@test "changelog: declara la lectura entera, el plazo y que OpenCode no tiene la regla de perfiles" {
  local f t
  f=$(grep -l 'texto corto que con uno largo' "$ROOT"/CHANGELOG.d/*.md "$ROOT/CHANGELOG.md")
  t=$(cat $f)
  run grep -F 'Ahora deciden igual con un texto corto' <<<"$t"
  [ "$status" -ne 0 ]
  grep -qF 'Ahora lo miran entero' <<<"$t"
  grep -qF '4 segundos' <<<"$t"
  grep -qF 'OpenCode no tiene' <<<"$t"
}

# ── Controles: los guards no bloquean por tamaño ─────────────────────────────
teardown() { cd "$ROOT" || return 1; }

@test "control (large, no block): escrituras grandes sin nada prohibido pasan" {
  local h
  grande 'una linea cualquiera' 'relleno inofensivo' | escritura "$WS/scripts/nuevo.sh"
  for h in block-gitignored-references.sh validate-layer-contract.sh responsibility-judge.sh; do
    run hook "$h"
    [ "$status" -eq 0 ]
  done
}

@test "control (large, no block): órdenes grandes inofensivas pasan también en solo lectura" {
  local h
  export SAVIA_PERMISSION_MODE=read-only
  grande 'echo hola' | orden
  for h in agent-git-discipline.sh validate-bash-global.sh permission-mode-gate.sh; do
    run hook "$h"
    [ "$status" -eq 0 ]
  done
}

@test "control (empty, no block): una orden vacía pasa" {
  local h
  export SAVIA_PERMISSION_MODE=read-only
  printf '' | orden
  for h in agent-git-discipline.sh validate-bash-global.sh; do
    run hook "$h"
    [ "$status" -eq 0 ]
  done
  # En solo lectura, una orden vacía no es una consulta de la lista (SE-354).
  run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
}

@test "control (large, no block): respuesta y encargo grandes sin promesas ni aplazamientos pasan" {
  cd "$BATS_TEST_TMPDIR/vacio"
  grande 'una linea cualquiera' 'relleno inofensivo' | respuesta
  local h
  for h in postponement-judge.sh stop-dod-gate.sh; do
    run hook "$h"
    [ "$status" -eq 0 ]
    [[ "$output" != *'"decision"'* ]]
  done
  grande 'una linea cualquiera' 'relleno inofensivo' | agente
  run hook agent-dispatch-validate.sh
  [ "$status" -eq 0 ]
}
