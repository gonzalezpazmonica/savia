#!/usr/bin/env bats
# scripts/dome-grant.sh (SE-436 S5b, enmienda 2026-12-03 «concesión diaria de cúpula», AC30).
# El guion es el único que crea concesiones; las lee dome_guard.py / dome-guard.ts. Todo en un directorio
# temporal: ni ~/.savia ni el registro real.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/dome-grant.sh"
  WS="$(cd "$(mktemp -d)" && pwd -P)"
  mkdir -p "$WS/vaults/g" "$WS/vaults/s"
  cat >"$WS/domes.json" <<EOF
{"version":1,"domes":{"g":{"path":"$WS/vaults/g","confidentiality":"N2"},
 "s":{"path":"$WS/vaults/s","confidentiality":"N3"},
 "u":{"path":"$WS/vaults/u","confidentiality":"N1"}}}
EOF
  export SAVIA_SPACE_DOMES_FILE="$WS/domes.json"
  export SAVIA_DOME_GRANTS_DIR="$WS/grants"
  export SAVIA_DOME_GRANT_NOW="2026-12-03T06:00:00"
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN
}

teardown() {
  [[ -n "${WS:-}" && -d "$WS" ]] && find "$WS" -mindepth 1 -delete 2>/dev/null; rmdir "$WS" 2>/dev/null || true
}

field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$SAVIA_DOME_GRANTS_DIR/g.json" "$1"; }

@test "crea la concesión de una N2 con 16 h por defecto, 0600 en un directorio 0700" {
  run bash "$SCRIPT" g
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$SAVIA_DOME_GRANTS_DIR")" = "700" ]
  [ "$(stat -c %a "$SAVIA_DOME_GRANTS_DIR/g.json")" = "600" ]
  [ "$(field cupula)" = "g" ]
  [ "$(field nivel)" = "N2" ]
  [ "$(field emitida)" = "2026-12-03T06:00:00" ]
  [ "$(field caduca)" = "2026-12-03T22:00:00" ]
  [ -n "$(field emisor)" ]
}

@test "las horas se respetan" {
  run bash "$SCRIPT" g 2
  [ "$status" -eq 0 ]
  [ "$(field caduca)" = "2026-12-03T08:00:00" ]
}

@test "la caducidad se recorta a las 23:59:59 del día de emisión" {
  SAVIA_DOME_GRANT_NOW="2026-12-03T20:30:00" run bash "$SCRIPT" g 10
  [ "$status" -eq 0 ]
  [ "$(field caduca)" = "2026-12-03T23:59:59" ]
}

@test "volver a emitir sustituye la concesión" {
  bash "$SCRIPT" g 2
  SAVIA_DOME_GRANT_NOW="2026-12-03T09:00:00" run bash "$SCRIPT" g 3
  [ "$status" -eq 0 ]
  [ "$(field emitida)" = "2026-12-03T09:00:00" ]
  [ "$(field caduca)" = "2026-12-03T12:00:00" ]
}

@test "horas fuera de 1..16 o no enteras se rechazan sin crear nada" {
  for h in 0 17 -1 1.5 x "" 016x 99999999999999999999; do
    run bash "$SCRIPT" g "$h"
    [ "$status" -ne 0 ]
    [ ! -e "$SAVIA_DOME_GRANTS_DIR/g.json" ]
  done
}

@test "cúpula desconocida, N1, N3, id no simple o sin argumento se rechazan" {
  for c in nada u s "../g" ".g" "g/x" ""; do
    run bash "$SCRIPT" "$c"
    [ "$status" -ne 0 ]
  done
  run bash "$SCRIPT"
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" g 2 extra
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$SAVIA_DOME_GRANTS_DIR" 2>/dev/null)" ]
}

@test "la N3 se rechaza con un mensaje que lo dice" {
  run bash "$SCRIPT" s
  [ "$status" -ne 0 ]
  [[ "$output" == *"N3"* ]]
}

@test "un directorio de concesiones con escritura de grupo no se acepta y no deja fichero" {
  mkdir -p "$SAVIA_DOME_GRANTS_DIR"
  chmod 770 "$SAVIA_DOME_GRANTS_DIR"
  run bash "$SCRIPT" g
  [ "$status" -ne 0 ]
  [ ! -e "$SAVIA_DOME_GRANTS_DIR/g.json" ]
}

@test "un directorio de concesiones que es un enlace no se acepta" {
  mkdir "$WS/real"
  ln -s "$WS/real" "$SAVIA_DOME_GRANTS_DIR"
  run bash "$SCRIPT" g
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$WS/real")" ]
}

@test "un enlace en lugar del fichero no se sigue" {
  mkdir -p "$SAVIA_DOME_GRANTS_DIR"
  chmod 700 "$SAVIA_DOME_GRANTS_DIR"
  echo victima >"$WS/victima"
  ln -s "$WS/victima" "$SAVIA_DOME_GRANTS_DIR/g.json"
  run bash "$SCRIPT" g
  [ "$(cat "$WS/victima")" = "victima" ]
  [ ! -L "$SAVIA_DOME_GRANTS_DIR/g.json" ] || [ "$status" -ne 0 ]
}

@test "lo que escribe lo acepta el guard y la lectura de la N2 pasa" {
  run bash "$SCRIPT" g
  [ "$status" -eq 0 ]
  payload=$(printf '{"tool_name":"read","tool_input":{"filePath":"%s/vaults/g/a.md"},"session_id":"s1","cwd":"%s"}' "$WS" "$WS")
  mkdir -p "$WS/projects/savia-vaults"
  out=$(printf '%s' "$payload" | SAVIA_DOME_READ_DIR="$WS/marks" CLAUDE_PROJECT_DIR="$WS" bash "$REPO_ROOT/.claude/hooks/dome-guard.sh")
  [ -z "$out" ]
}

@test "el día que se atrasa la hora la concesión de 16 h no pasa de 16 h reales (r1 P2-3)" {
  # 2026-11-01 en Nueva York: a las 02:00 el reloj vuelve a la 01:00; desde las 00:30 hay 16 h reales hasta las 15:30.
  TZ=America/New_York SAVIA_DOME_GRANT_NOW="2026-11-01T00:30:00" run bash "$SCRIPT" g
  [ "$status" -eq 0 ]
  [ -f "$SAVIA_DOME_GRANTS_DIR/g.json" ]
  [ "$(field caduca)" = "2026-11-01T15:30:00" ]
}

@test "en la segunda 02:30 del cambio horario la concesión que se escribe es válida para el guard (auditoría P2-11)" {
  # Madrid, 2026-10-25: la 02:30 local se repite. Instante real de la segunda: 01:30 UTC = 1793064600.
  now=$(date -u -d "2026-10-25T01:30:00Z" +%s)
  TZ=Europe/Madrid SAVIA_DOME_GRANT_EPOCH="$now" run bash "$SCRIPT" g
  [ "$status" -eq 0 ]
  run env TZ=Europe/Madrid python3 -I - "$REPO_ROOT" "$SAVIA_DOME_GRANTS_DIR/g.json" "$now" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1] + "/.claude/hooks/lib")
import dome_guard as dg
g = json.load(open(sys.argv[2]))
now = float(sys.argv[3])
sys.exit(0 if dg.grant_valid("g", g, now) else 1)
PY
  [ "$status" -eq 0 ]
}

@test "sin registro y sin poder crear temporal, ejecutar dome-grant.sh sigue preguntando (falla cerrado, Codex r3b)" {
  unset SAVIA_SPACE_DOMES_FILE
  mkdir -p "$WS/proj"
  hook="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  payload='{"tool_name":"Bash","tool_input":{"command":"bash scripts/dome-grant.sh g"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" TMPDIR="$2/no-existe" bash "$3"' _ "$payload" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision": "ask"'* ]]
  # Negativo: una orden normal, sin temporal, pasa sin decisión.
  normal='{"tool_name":"Bash","tool_input":{"command":"ls"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" TMPDIR="$2/no-existe" bash "$3"' _ "$normal" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" != *permissionDecision* ]]
}

@test "sin registro, si falla la copia de la llamada, pregunta en vez de dejar pasar (falla cerrado, Codex r3c)" {
  unset SAVIA_SPACE_DOMES_FILE
  mkdir -p "$WS/proj" "$WS/shim"
  printf '#!/bin/sh\nexit 1\n' >"$WS/shim/cat"
  chmod +x "$WS/shim/cat"
  hook="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  payload='{"tool_name":"Bash","tool_input":{"command":"ls"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | PATH="$4:$PATH" CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS/proj" "$hook" "$WS/shim"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
  # Negativo: con la copia sana, la misma orden pasa sin decisión.
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" != *permissionDecision* ]]
}

@test "sin registro, si no se puede releer el temporal, pregunta (falla cerrado, Codex r3e)" {
  unset SAVIA_SPACE_DOMES_FILE SAVIA_DOME_GRANTS_DIR
  mkdir -p "$WS/proj" "$WS/hk/lib"
  # Copia del hook con la relectura apuntando a un fichero que no existe: simula el fallo de la redirección.
  sed 's#exec < "$PAYLOAD_TMP"#exec < "$PAYLOAD_TMP.no-existe"#' "$REPO_ROOT/.claude/hooks/dome-guard.sh" >"$WS/hk/dome-guard.sh"
  cp "$REPO_ROOT/.claude/hooks/lib/dome_guard.py" "$WS/hk/lib/"
  grep -q 'PAYLOAD_TMP.no-existe' "$WS/hk/dome-guard.sh"
  payload='{"tool_name":"Bash","tool_input":{"command":"bash scripts/dome-grant.sh g"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3" 2>/dev/null' _ "$payload" "$WS/proj" "$WS/hk/dome-guard.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
}

@test "sin registro, un escape JSON en la llamada no salta la pregunta (dome\\u002dgrant.sh, Codex r3i)" {
  unset SAVIA_SPACE_DOMES_FILE SAVIA_DOME_GRANTS_DIR
  mkdir -p "$WS/proj"
  hook="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  # JSON válido: el núcleo decodifica la secuencia de escape (barra, u, 002d) como «-» y ve el guion de la concesión.
  bs=$(printf '\134')
  payload='{"tool_name":"Bash","tool_input":{"command":"bash scripts/dome'"${bs}"'u002dgrant.sh g"},"cwd":"'"$WS/proj"'"}'
  [[ "$payload" == *"${bs}u002d"* ]]
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision": "ask"'* ]]
  # Negativo: una orden normal sin escapes sigue pasando sin decisión.
  normal='{"tool_name":"Bash","tool_input":{"command":"ls"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$normal" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" != *permissionDecision* ]]
}

@test "sin registro, comillas y barras que parten «dome-grant» tampoco saltan la pregunta (r1 3.ª pasada, P2-1)" {
  unset SAVIA_SPACE_DOMES_FILE SAVIA_DOME_GRANTS_DIR
  mkdir -p "$WS/proj"
  hook="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  bs=$(printf '\134')
  q=$(printf '\042')
  cwdj=',"cwd":"'"$WS/proj"'"}'
  cmds=(
    'bash scripts/dome'"${bs}${q}${bs}${q}"'-grant.sh g'
    'bash scripts/dome-gra'"${bs}${q}"'n'"${bs}${q}"'t.sh g'
    "bash scripts/dome-gr''ant.sh g"
    'bash scripts/dome'"${bs}${bs}"'-grant.sh g'
    "echo {} > ~/.savia/dome-gr''ants/g.json"
  )
  for c in "${cmds[@]}"; do
    payload='{"tool_name":"Bash","tool_input":{"command":"'"$c"'"}'"$cwdj"
    run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS/proj" "$hook"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"permissionDecision": "ask"'* ]] || { echo "pasó sin preguntar: $c"; false; }
  done
  normal='{"tool_name":"Bash","tool_input":{"command":"ls"}'"$cwdj"
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$normal" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" != *permissionDecision* ]]
}

@test "sin registro, si grep falla, pregunta en vez de dejar pasar (falla cerrado, Codex r3d)" {
  unset SAVIA_SPACE_DOMES_FILE SAVIA_DOME_GRANTS_DIR
  mkdir -p "$WS/proj" "$WS/shimg"
  printf '#!/bin/sh\nexit 2\n' >"$WS/shimg/grep"
  chmod +x "$WS/shimg/grep"
  hook="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  payload='{"tool_name":"Bash","tool_input":{"command":"bash scripts/dome-grant.sh g"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | PATH="$4:$PATH" CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS/proj" "$hook" "$WS/shimg"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"permissionDecision":"ask"'* ]]
  # Negativo: con grep sano, una orden sin mención a la concesión pasa sin decisión.
  normal='{"tool_name":"Bash","tool_input":{"command":"ls"},"cwd":"'"$WS/proj"'"}'
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$normal" "$WS/proj" "$hook"
  [ "$status" -eq 0 ]
  [[ "$output" != *permissionDecision* ]]
}
