#!/usr/bin/env bats
# Ref: PR #1839, revisión de seguridad (Codex, P2). Una entrada que no se puede leer salía con código 0
# sin haber mirado el contenido. Criterio: no vacía y que no es JSON, o JSON o tool_input que no son un
# objeto, bloquea; JSON válido sin ruta y entrada vacía siguen igual.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="${ENTERA_HOOKS_DIR:-$ROOT/.claude/hooks}"

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  export SAVIA_PERMISSION_MODE=read-only
  unset SAVIA_TRUSTED_BIN_DIRS RESPONSIBILITY_JUDGE_ENABLED
}

teardown() { cd "$ROOT" || return 1; }

hook() { bash "$HOOKS/$1.sh" < "$BATS_TEST_TMPDIR/in.json"; }

# todos ESPERA ENTRADA... : cada entrada da ESPERA en el hook $H; si bloquea, el mensaje lleva $AVISO.
# Deja en $fallos lo que no casa; la aserción va en el cuerpo de cada test, donde la ve el detector de vacuidad.
todos() {
  local espera="$1" e; shift; fallos=""
  for e in "$@"; do
    printf '%s' "$e" > "$BATS_TEST_TMPDIR/in.json"
    run hook "$H"
    [[ $status -eq $espera ]] || fallos+=" «$e»:$status"
    [[ $espera -ne 2 || "$output" == *"$AVISO"* ]] || fallos+=" «$e»:sin-aviso"
  done
  echo "$H fallos:$fallos"
}

CORTADO='{"tool_name":"Write","tool_input":{"file_path":"a.sh","content":"echo sin cerrar'
SUELTO='esto no es json'
LISTA='[{"tool_input":{"file_path":"a.sh","content":"echo limpio"}}]'
TEXTO='{"tool_name":"Write","tool_input":"echo limpio"}'
OTROS=('null' '"texto"' '7' '   ' '{"tool_input":null}' '{"tool_input":[]}' '{} basura' '{}{}')
SIN_RUTA=('{}' '{"tool_name":"Read","tool_input":{}}' '{"tool_name":"Read","tool_input":{"content":"echo limpio"}}')
EDICION='{"tool_name":"Edit","tool_input":{"file_path":"a.sh","new_string":"echo limpio"}}'

ilegibles() { todos 2 "$CORTADO" "$SUELTO" "$LISTA" "$TEXTO"; }

@test "juez de atajos: JSON cortado, texto suelto, lista y tool_input texto bloquean" {
  H=responsibility-judge AVISO='no se pudo leer' ilegibles
  [ -z "$fallos" ]
}

@test "juez de atajos: otras raíces y tool_input que no son objeto bloquean" {
  H=responsibility-judge AVISO='no se pudo leer' todos 2 "${OTROS[@]}"
  [ -z "$fallos" ]
}

@test "juez de atajos: sin ruta, entrada vacía y edición normal pasan" {
  H=responsibility-judge todos 0 "${SIN_RUTA[@]}" '' "$EDICION"
  [ -z "$fallos" ]
}

@test "solo lectura: JSON cortado, texto suelto, lista y tool_input texto bloquean" {
  H=permission-mode-gate AVISO='no se pudo leer' ilegibles
  [ -z "$fallos" ]
}

@test "solo lectura: otras raíces y tool_input que no son objeto bloquean" {
  H=permission-mode-gate AVISO='no se pudo leer' todos 2 "${OTROS[@]}"
  [ -z "$fallos" ]
}

@test "solo lectura: sin ruta, entrada vacía y consulta normal pasan" {
  H=permission-mode-gate todos 0 "${SIN_RUTA[@]}" '' \
    '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
  [ -z "$fallos" ]
}

@test "solo lectura: en modo full no cambia nada" {
  SAVIA_PERMISSION_MODE=full H=permission-mode-gate todos 0 "$CORTADO" "$SUELTO" "$LISTA" "$TEXTO"
  [ -z "$fallos" ]
}

@test "referencias privadas: JSON cortado, texto suelto, lista y tool_input texto bloquean" {
  H=block-gitignored-references AVISO='no se puede evaluar' ilegibles
  [ -z "$fallos" ]
}

@test "referencias privadas: otras raíces y tool_input que no son objeto bloquean" {
  H=block-gitignored-references AVISO='no se puede evaluar' todos 2 "${OTROS[@]}"
  [ -z "$fallos" ]
}

@test "referencias privadas: sin ruta, entrada vacía y edición normal pasan" {
  H=block-gitignored-references todos 0 "${SIN_RUTA[@]}" '' "$EDICION"
  [ -z "$fallos" ]
}

@test "memoria: JSON cortado, texto suelto, lista y tool_input texto bloquean" {
  H=mind-virus-write-gate AVISO='no se pudo leer la entrada' ilegibles
  [ -z "$fallos" ]
}

@test "memoria: otras raíces y tool_input que no son objeto bloquean" {
  H=mind-virus-write-gate AVISO='no se pudo leer la entrada' todos 2 "${OTROS[@]}"
  [ -z "$fallos" ]
}

@test "memoria: sin ruta, entrada vacía, edición normal y orden de consola pasan" {
  H=mind-virus-write-gate todos 0 "${SIN_RUTA[@]}" '' "$EDICION" \
    '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
  [ -z "$fallos" ]
}

@test "contrato de capas: las cuatro entradas ilegibles ya bloqueaban" {
  H=validate-layer-contract AVISO='SE-001' ilegibles
  [ -z "$fallos" ]
}
