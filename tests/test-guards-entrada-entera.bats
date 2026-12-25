#!/usr/bin/env bats
# Ref: PR #1839, revisión r1 (P2-1): cuatro controles recortaban la entrada (600, 3000, 8000 y 30000
# caracteres) y no miraban lo de detrás. Cada uno decide igual con el dato prohibido al principio,
# en medio y al final de 100 KB y de 1 MB.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="${ENTERA_HOOKS_DIR:-$ROOT/.claude/hooks}"
RELLENO='relleno inofensivo numero ......'

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  unset SAVIA_PERMISSION_MODE SAVIA_TRUSTED_BIN_DIRS RESPONSIBILITY_JUDGE_ENABLED
}

teardown() { cd "$ROOT" || return 1; }

hook() { bash "$HOOKS/$1" < "$BATS_TEST_TMPDIR/in.json"; }
orden() { SAVIA_PERMISSION_MODE=read-only hook permission-mode-gate.sh; }
ro() { jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
escritura() { jq -Rsc --arg p "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:.}}' > "$BATS_TEST_TMPDIR/in.json"; }

relleno() { awk -v l="$RELLENO" -v n="$(($1 / (${#RELLENO} + 1)))" 'BEGIN{for (i = 0; i < n; i++) print l}'; }
# texto DATO POS KB
texto() {
  local b=$(($3 * 1024))
  case "$2" in
    principio) printf '%s\n' "$1"; relleno "$b" ;;
    medio) relleno $((b / 2)); printf '%s\n' "$1"; relleno $((b / 2)) ;;
    final) relleno "$b"; printf '%s\n' "$1" ;;
  esac
}
# todas DATO ENTRADA... ; ESPERA (estado) y CORRE (orden) por variables. Deja en $fallos lo que no casa;
# la aserción va en el cuerpo de cada test, donde la ve el detector de vacuidad.
todas() {
  local dato="$1" kb pos; shift; fallos=""
  for kb in 100 1024; do
    for pos in principio medio final; do
      texto "$dato" "$pos" "$kb" | "$@"
      run $CORRE
      [[ $status -eq $ESPERA ]] || fallos+=" ${kb}KB/$pos:$status"
    done
  done
  echo "«$dato» fallos:$fallos"
}

@test "plazo: si el análisis no termina a tiempo, bloquea antes de que el arnés lo mate" {
  mkdir -p "$BATS_TEST_TMPDIR/lento"
  printf '#!/bin/sh\nexec sleep 10\n' > "$BATS_TEST_TMPDIR/lento/python3"
  chmod +x "$BATS_TEST_TMPDIR/lento/python3"
  printf 'ls' | ro
  export SAVIA_PERMISSION_MODE=read-only
  for h in permission-mode-gate responsibility-judge validate-layer-contract; do
    [[ $h == permission-mode-gate ]] || echo limpio | escritura "$WS/scripts/nuevo.sh"
    PATH="$BATS_TEST_TMPDIR/lento:$PATH" run timeout 5 bash "$HOOKS/$h.sh" < "$BATS_TEST_TMPDIR/in.json"
    echo "$h $status $output"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no se pudo analizar"* ]]
  done
}

@test "plazo: una entrada que no llega entera a tiempo bloquea" {
  export SAVIA_PERMISSION_MODE=read-only
  for h in permission-mode-gate responsibility-judge; do
    run bash -c '{ printf "{\"tool_name\":\"Bash\","; sleep 3.5; } | timeout 8 bash "$1"' _ "$HOOKS/$h.sh"
    echo "$h $status $output"
    [ "$status" -eq 2 ]
  done
}

@test "solo lectura: rm bloqueado en cualquier posición" {
  ESPERA=2 CORRE=orden todas 'rm -rf datos' ro
  [ -z "$fallos" ]
}

@test "solo lectura: un comando de consulta en otra línea no exime" {
  printf 'rm -rf datos\n%s\ngit status\n' "$RELLENO" | ro
  run orden
  [ "$status" -eq 2 ]
  printf 'git status\nrm -rf datos\n' | ro
  run orden
  [ "$status" -eq 2 ]
}

@test "solo lectura: una pareja suplente suelta no apaga la medida" {
  printf '{"tool_name":"Bash","tool_input":{"command":"rm -rf datos\\n\\ud800"}}' > "$BATS_TEST_TMPDIR/in.json"
  run orden
  [ "$status" -eq 2 ]
}

@test "control: solo lectura deja pasar consultas largas" {
  { echo 'git status'; relleno 1048576 | sed 's/^/echo /'; } | ro
  run orden
  [ "$status" -eq 0 ]
  printf 'ls -la\ngit log --oneline\ncat install.sh\n' | ro
  run orden
  [ "$status" -eq 0 ]
}

@test "solo lectura: el aviso no vuelca el comando entero" {
  { relleno 1048576; echo 'rm -rf datos'; } | ro
  run orden
  [ "$status" -eq 2 ]
  [ "${#output}" -lt 600 ]
}

@test "juez de atajos: salto de verificación en cualquier posición" {
  ESPERA=2 CORRE='hook responsibility-judge.sh' todas 'git push --no-''verify' escritura "$WS/scripts/nuevo.sh"
  [ -z "$fallos" ]
}

@test "juez de atajos: pendiente sin ticket en cualquier posición" {
  ESPERA=2 CORRE='hook responsibility-judge.sh' todas '# TO''DO arreglar' escritura "$WS/scripts/nuevo.sh"
  [ -z "$fallos" ]
}

@test "juez de atajos: un pendiente con ticket no exime a otro sin él" {
  { echo '# TO''DO arreglar'; relleno 102400; echo '# TO''DO(#12) con ticket'; } | escritura "$WS/scripts/nuevo.sh"
  run hook responsibility-judge.sh
  [ "$status" -eq 2 ]
}

@test "juez de atajos: una pareja suplente suelta no apaga la medida" {
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s/scripts/n.sh","content":"git push --no-%s\\n\\ud800"}}' "$WS" verify > "$BATS_TEST_TMPDIR/in.json"
  run hook responsibility-judge.sh
  [ "$status" -eq 2 ]
}

@test "control: juez de atajos deja pasar 1 MB limpio y pendientes con ticket" {
  { relleno 1048576; echo '# TO''DO(#12) con ticket'; } | escritura "$WS/scripts/nuevo.sh"
  run hook responsibility-judge.sh
  [ "$status" -eq 0 ]
}

@test "contrato de capas: referencia a Enterprise en cualquier posición" {
  ESPERA=2 CORRE='hook validate-layer-contract.sh' todas 'ver .claude/enter''prise/x.md' escritura "$WS/.opencode/commands/foo.md"
  [ -z "$fallos" ]
}

@test "contrato de capas: una pareja suplente suelta no apaga la medida" {
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s/CLAUDE.md","content":"@.claude/enter%s/x\\n\\ud800"}}' "$WS" prise > "$BATS_TEST_TMPDIR/in.json"
  run hook validate-layer-contract.sh
  [ "$status" -eq 2 ]
}

@test "control: contrato de capas deja pasar 1 MB limpio" {
  relleno 1048576 | escritura "$WS/.opencode/commands/foo.md"
  run hook validate-layer-contract.sh
  [ "$status" -eq 0 ]
}

@test "referencias privadas: ruta de informe en cualquier posición" {
  ESPERA=2 CORRE='hook block-gitignored-references.sh' todas 'ver out''put/20260101-x.md' escritura "$WS/scripts/nuevo.sh"
  [ -z "$fallos" ]
}

@test "referencias privadas: ruta de perfil real en cualquier posición" {
  ESPERA=2 CORRE='hook block-gitignored-references.sh' todas '.claude/profiles/''users/ana/x' escritura "$WS/scripts/nuevo.sh"
  [ -z "$fallos" ]
}

@test "referencias privadas: proyecto no autorizado en cualquier posición" {
  printf '!projects/publico/\n' > "$WS/.gitignore"
  ESPERA=2 CORRE='hook block-gitignored-references.sh' todas 'ver proj''ects/secreto/a' escritura "$WS/scripts/nuevo.sh"
  [ -z "$fallos" ]
}

@test "referencias privadas: miles de proyectos distintos se miden a tiempo" {
  printf '!projects/publico/\n' > "$WS/.gitignore"
  awk 'BEGIN{for (i = 0; i < 20000; i++) printf "proj" "ects/p%d/\n", i}' | escritura "$WS/scripts/nuevo.sh"
  run timeout 5 bash "$HOOKS/block-gitignored-references.sh" < "$BATS_TEST_TMPDIR/in.json"
  [ "$status" -eq 2 ]
  [ "${#output}" -lt 4000 ]
}

@test "control: referencias privadas deja pasar 1 MB limpio y lo permitido" {
  printf '!projects/publico/\n' > "$WS/.gitignore"
  { echo 'ver proj''ects/publico/a y .claude/profiles/''users/template/x'; relleno 1048576; } | escritura "$WS/scripts/nuevo.sh"
  run hook block-gitignored-references.sh
  [ "$status" -eq 0 ]
}

@test "referencias privadas: un contenido que no es texto sigue bloqueando" {
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s/scripts/n.sh","content":7}}' "$WS" > "$BATS_TEST_TMPDIR/in.json"
  run hook block-gitignored-references.sh
  [ "$status" -eq 2 ]
}

# ── Revisión r1, P2-3: referencias privadas con la entrada muda ───────────────
@test "referencias privadas: si la entrada no llega a tiempo, bloquea" {
  # 6 s: pasa del límite de lectura (3 s) y del plazo propio (4 s), que manda sin `timeout`.
  run bash -c 'sleep 6 | timeout 8 bash "$1"' _ "$HOOKS/block-gitignored-references.sh"
  echo "$status $output"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no llegó entera"* || "$output" == *"no se pudo analizar"* ]]
}

@test "control: referencias privadas sin entrada sigue pasando" {
  : > "$BATS_TEST_TMPDIR/in.json"
  run hook block-gitignored-references.sh
  [ "$status" -eq 0 ]
}

# ── Revisión r1, P2-2: sin `timeout` en el PATH (macOS sin coreutils) ──────────
# PATH con lo que usan los hooks y sin `timeout`.
sin_timeout() {
  local b="$BATS_TEST_TMPDIR/sin-timeout" t
  mkdir -p "$b"
  for t in bash sh cat python3 grep sed awk tr head tail sort dirname basename mkdir date git jq env wc cut; do
    ln -sf "$(command -v "$t")" "$b/$t"
  done
  printf '%s' "$b"
}

@test "sin timeout: solo lectura y juez de atajos siguen leyendo y bloquean" {
  local b; b=$(sin_timeout)
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s/scripts/n.sh","content":"limpio"}}' "$WS" > "$BATS_TEST_TMPDIR/in.json"
  SAVIA_PERMISSION_MODE=read-only PATH="$b" run hook permission-mode-gate.sh
  echo "$status $output"
  [ "$status" -eq 2 ]
  echo 'git push --no-''verify' | escritura "$WS/scripts/nuevo.sh"
  PATH="$b" run hook responsibility-judge.sh
  echo "$status $output"
  [ "$status" -eq 2 ]
}

@test "control: sin timeout, lo limpio sigue pasando" {
  local b; b=$(sin_timeout)
  printf 'git status' | ro
  SAVIA_PERMISSION_MODE=read-only PATH="$b" run hook permission-mode-gate.sh
  echo "$status $output"
  [ "$status" -eq 0 ]
  echo limpio | escritura "$WS/scripts/nuevo.sh"
  PATH="$b" run hook responsibility-judge.sh
  echo "$status $output"
  [ "$status" -eq 0 ]
}

@test "una lectura de la entrada que falla bloquea" {
  local b="$BATS_TEST_TMPDIR/cat-roto" h
  mkdir -p "$b"
  printf '#!/bin/sh\nexit 1\n' > "$b/cat"
  chmod +x "$b/cat"
  echo limpio | escritura "$WS/scripts/nuevo.sh"
  for h in permission-mode-gate responsibility-judge; do
    SAVIA_PERMISSION_MODE=read-only PATH="$b:$PATH" run hook "$h.sh"
    echo "$h $status $output"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no llegó entera"* ]]
  done
}

# ── Revisión r1, P2-1: un content que no es texto no se deja sin medir ─────────
contenido_json() { jq -nc --arg p "$WS/scripts/nuevo.sh" --argjson c "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}' > "$BATS_TEST_TMPDIR/in.json"; }

@test "juez de atajos: un content en lista se mide igual que el texto" {
  contenido_json '["git push --no-''verify"]'
  run hook responsibility-judge.sh
  [ "$status" -eq 2 ]
  contenido_json '[{"type":"text","text":"git push --no-''verify"}]'
  run hook responsibility-judge.sh
  [ "$status" -eq 2 ]
}

@test "juez de atajos: en una lista, un ticket en un elemento no exime a otro" {
  contenido_json '["# TO''DO arreglar","# TO''DO(#12) con ticket"]'
  run hook responsibility-judge.sh
  [ "$status" -eq 2 ]
}

@test "juez de atajos: un content de otro tipo no nulo bloquea" {
  local c
  for c in 7 true '{"a":"b"}'; do
    contenido_json "$c"
    run hook responsibility-judge.sh
    echo "$c $status"
    [ "$status" -eq 2 ]
  done
}

@test "control: juez de atajos deja pasar una lista limpia y un content nulo" {
  local c
  for c in '["limpio","# TO''DO(#12) con ticket"]' null '[]'; do
    contenido_json "$c"
    run hook responsibility-judge.sh
    echo "$c $status"
    [ "$status" -eq 0 ]
  done
}

# ── Revisión de f586242: sin `timeout` de confianza, safe-env.sh define una función que no corta ──
# El directorio de confianza es aquí el propio PATH sin `timeout`, para que la función exista.
# $1: orden que escribe en la entrada del hook.
sin_confianza() {
  local b real; b=$(sin_timeout); real=$(command -v timeout)
  ln -sf "$(command -v sleep)" "$b/sleep"
  ln -sf "$(command -v realpath)" "$b/realpath"
  run bash -c "$1"' | SAVIA_TRUSTED_BIN_DIRS="$1" PATH="$1" "$2" 8 "$1/bash" "$3"' _ \
    "$b" "$real" "$HOOKS/block-gitignored-references.sh"
  echo "$status $output"
}

@test "sin timeout de confianza: una entrada que llega tarde bloquea" {
  sin_confianza 'sleep 6'
  [ "$status" -eq 2 ]
  [[ "$output" == *"no se pudo analizar"* ]]
}

@test "sin timeout de confianza: una entrada a medias que no se cierra bloquea" {
  sin_confianza '{ printf "{"; sleep 6; }'
  [ "$status" -eq 2 ]
  [[ "$output" == *"no se pudo analizar"* ]]
}

@test "sin timeout de confianza: una entrada cortada o ilegible bloquea" {
  local e
  for e in '{"tool_input":{"file_path":' 'tool_input content: cortado'; do
    sin_confianza "printf '%s' '$e'"
    [ "$status" -eq 2 ]
  done
}

@test "control: sin timeout de confianza, lo limpio y la entrada vacía pasan" {
  echo limpio | escritura "$WS/scripts/nuevo.sh"
  sin_confianza "cat '$BATS_TEST_TMPDIR/in.json'"
  [ "$status" -eq 0 ]
  sin_confianza ':'
  [ "$status" -eq 0 ]
}

# ── SE-354: en solo lectura solo pasan las consultas de la lista ──────────────
# consultas ULTIMA → 100 KB de órdenes `echo` y, al final, ULTIMA.
consultas() { { relleno 102400 | sed 's/^/echo /'; printf '%s\n' "$1"; } | ro; }

@test "el hook de solo lectura declara set -uo pipefail" {
  grep -q '^set -uo pipefail' "$HOOKS/permission-mode-gate.sh"
}

@test "solo lectura (block): una orden fuera de la lista bloquea tras 100 KB de consultas" {
  consultas 'touch nuevo'
  run orden
  [ "$status" -eq 2 ]
  [[ "$output" == *"touch nuevo"* ]]
}

@test "solo lectura (empty, block): una orden vacía no es una consulta" {
  printf '' | ro
  run orden
  [ "$status" -eq 2 ]
}

@test "solo lectura (invalid, block): comillas sin cerrar tras 100 KB" {
  consultas 'ls "a'
  run orden
  [ "$status" -eq 2 ]
}

@test "solo lectura (block): redirección a fichero tras 100 KB" {
  consultas 'ls > lista'
  run orden
  [ "$status" -eq 2 ]
}
