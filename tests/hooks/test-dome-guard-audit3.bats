#!/usr/bin/env bats
# dome-guard.sh: lectura-escritura <>, enlaces simbólicos con otros operandos y falsos positivos de
# cabeceras `for` y de enlaces que coinciden por subcadena.
# Hallazgos P1-1, P1-2, P2-3 y P2-4 de la auditoría externa dome-guard-adb.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  WS="$(cd "$(mktemp -d)" && pwd -P)"
  mkdir -p "$WS/projects/savia-vaults" "$WS/vaults/gallinero/00-Index" "$WS/vaults/secreta" "$WS/src" "$WS/ext" \
           "$WS/home/runs"
  unset SAVIA_DOME_GUARD SAVIA_GATES_PIN SAVIA_SPACE_DOMES_FILE SAVIA_HOOK_PROFILE
  export SAVIA_DOME_READ_DIR="$WS/.dome-read"
  export HOME="$WS/home"
  printf '{"version":1,"domes":{"gallinero":{"path":"%s/vaults/gallinero","confidentiality":"N2"},"secreta":{"path":"%s/vaults/secreta","confidentiality":"N3"}}}' \
    "$WS" "$WS" > "$WS/projects/savia-vaults/savia-vaults.domes.json"
  printf 'a\nb\nc\n' > "$WS/home/runs/log.txt"
  printf 'x\n' > "$WS/home/runs/a.txt"
}

teardown() {
  [[ -n "${WS:-}" && -d "$WS" ]] && find "$WS" -mindepth 1 -delete 2>/dev/null; rmdir "$WS" 2>/dev/null || true
}

# bash_hook <orden> [directorio de trabajo] [ids adjuntos separados por coma]
bash_hook() {
  local cwd="${2:-$WS}"
  local payload
  payload=$(jq -cn --arg c "$1" --arg cwd "$cwd" --arg att "${3:-}" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},session_id:"s1",cwd:$cwd,
      dome_context:{attached:($att|split(",")|map(select(.!="")))}}')
  run bash -c 'printf "%s" "$1" | CLAUDE_PROJECT_DIR="$2" bash "$3"' _ "$payload" "$WS" "$HOOK"
}

decision() { if [[ -z "$output" ]]; then echo pass; else printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecision'; fi; }
reason() { printf '%s' "$output" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""'; }

# ── P1-1 ────────────────────────────────────────────────────────────────────

@test "la redirección > hacia una cúpula adjunta pregunta (control)" {
  bash_hook ": > $WS/vaults/gallinero/00-Index/nuevo.md" "$WS" gallinero
  [ "$(decision)" = "ask" ]
}

@test "la redirección <> hacia una cúpula adjunta pregunta: puede crear el fichero" {
  bash_hook "cat <> $WS/vaults/gallinero/00-Index/nuevo.md" "$WS" gallinero
  [ "$(decision)" = "ask" ]
}

@test "la redirección 3<> hacia una cúpula adjunta pregunta" {
  bash_hook "cat 3<> $WS/vaults/gallinero/00-Index/nuevo.md" "$WS" gallinero
  [ "$(decision)" = "ask" ]
}

@test "la redirección < desde una cúpula adjunta sigue siendo solo lectura: pasa" {
  printf 'n\n' > "$WS/vaults/gallinero/00-Index/n.md"
  bash_hook "cat < $WS/vaults/gallinero/00-Index/n.md" "$WS" gallinero
  [ "$(decision)" = "pass" ]
}

# ── P1-2 ────────────────────────────────────────────────────────────────────

@test "leer por enlace simbólico una nota N3 se deniega" {
  printf 's\n' > "$WS/vaults/secreta/n.md"
  ln -s "$WS/vaults/secreta/n.md" "$WS/ext/enlace.md"
  bash_hook "cat $WS/ext/enlace.md"
  [ "$(decision)" = "deny" ]
}

@test "leer por enlace simbólico (nombre sin barra) una nota N3 se deniega" {
  printf 's\n' > "$WS/vaults/secreta/n.md"
  ln -s "$WS/vaults/secreta/n.md" "$WS/ext/enlace.md"
  bash_hook "cat enlace.md" "$WS/ext"
  [ "$(decision)" = "deny" ]
}

@test "un enlace a N3 sigue denegado aunque haya otra ruta externa con barra" {
  printf 's\n' > "$WS/vaults/secreta/n.md"
  ln -s "$WS/vaults/secreta/n.md" "$WS/ext/enlace.md"
  printf 'o\n' > "$WS/src/otro.txt"
  bash_hook "cat enlace.md $WS/src/otro.txt" "$WS/ext"
  [ "$(decision)" = "deny" ]
}

# ── P2-3 ────────────────────────────────────────────────────────────────────

@test "una cabecera for con ~ no se trata como programa destructivo" {
  bash_hook 'for f in ~/runs/*.txt; do tail -n 2 "$f"; done'
  [ "$(decision)" = "pass" ]
}

@test "una cabecera for sobre ruta relativa sigue pasando (control)" {
  bash_hook 'for f in runs/*.txt; do tail -n 2 "$f"; done' "$WS/home"
  [ "$(decision)" = "pass" ]
}

@test "un for cuyo cuerpo es destructivo sobre la cúpula pregunta" {
  bash_hook "for f in a b; do rm $WS/vaults/gallinero/00-Index/\$f.md; done"
  [ "$(decision)" = "ask" ]
}

# ── P2-4 ────────────────────────────────────────────────────────────────────

@test "un enlace llamado run no casa con runs/" {
  ln -s "$WS/vaults/gallinero" "$WS/run"
  bash_hook 'cat ~/runs/log.txt; tail -n 2 ~/runs/log.txt'
  [ "$(decision)" = "pass" ]
}

@test "un enlace a una cúpula usado por su nombre completo sigue detectándose" {
  ln -s "$WS/vaults/secreta" "$WS/atajo"
  printf 's\n' > "$WS/vaults/secreta/n.md"
  bash_hook "cat atajo/n.md"
  [ "$(decision)" = "deny" ]
}
