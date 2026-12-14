#!/usr/bin/env bats
# Auditoría externa AUD3 (2026-12-14): aislamiento entre proyectos y guard de rutas PAT.
# Cada caso usa la entrada exacta del bypass. Todo en un directorio temporal: sin red, sin ~/.savia.

ISO="$BATS_TEST_DIRNAME/../.claude/hooks/project-isolation-gate.sh"
PAT="$BATS_TEST_DIRNAME/../.claude/hooks/block-pat-file-write.sh"
WL="$BATS_TEST_DIRNAME/../.claude/hooks/lib/gitignore-whitelist-delta.py"

setup() {
  WS="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/ws"
  mkdir -p "$WS/projects/proj-a" "$WS/projects/proj-b" "$WS/.savia" "$WS/output" "$WS/docs" "$WS/tests" "$WS/secrets"
  echo "proj-a" > "$WS/.savia/active-project"
  echo "dato" > "$WS/projects/proj-b/x.md"
  git -C "$WS" init -q
  printf 'output/\n.savia/\nsecrets/\n' > "$WS/.gitignore"
  export SAVIA_WORKSPACE_DIR="$WS"
  unset SAVIA_ACTIVE_PROJECT SAVIA_ALLOW_CROSS_PROJECT SAVIA_PAT_BLOCK
}

iso() { # $1 = JSON, $2 = cwd
  (cd "$2" && printf '%s' "$1" | bash "$ISO")
}

pat() { # $1 = JSON, cwd = $WS
  (cd "$WS" && printf '%s' "$1" | bash "$PAT")
}

# ── project-isolation-gate ──────────────────────────────────────────────────

@test "iso: ruta relativa con .. desde el proyecto activo → bloquea" {
  run iso '{"tool_name":"Read","tool_input":{"file_path":"../proj-b/x.md"}}' "$WS/projects/proj-a"
  [ "$status" -eq 2 ]
}

@test "iso: componente padre dentro de projects/ → bloquea" {
  run iso '{"tool_name":"Read","tool_input":{"file_path":"projects/proj-a/../proj-b/x.md"}}' "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: enlace simbólico del proyecto activo al ajeno → bloquea" {
  ln -s ../proj-b "$WS/projects/proj-a/enlace"
  run iso '{"tool_name":"Edit","tool_input":{"file_path":"projects/proj-a/enlace/x.md"}}' "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: ruta absoluta con .. → bloquea" {
  run iso "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/projects/proj-a/../proj-b/n.md\"}}" "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: relativa resuelta con el cwd del JSON → bloquea" {
  run iso "{\"tool_name\":\"Read\",\"cwd\":\"$WS/projects/proj-a\",\"tool_input\":{\"file_path\":\"../proj-b/x.md\"}}" "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: ruta relativa legítima dentro del proyecto activo → permite" {
  run iso '{"tool_name":"Read","tool_input":{"file_path":"../proj-a/ok.md"}}' "$WS/projects/proj-a"
  [ "$status" -eq 0 ]
}

@test "iso: JSON no analizable → deniega (fail-closed)" {
  run iso '{no es json' "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: Read sin ruta evaluable → deniega" {
  run iso '{"tool_name":"Read","tool_input":{}}' "$WS"
  [ "$status" -eq 2 ]
}

@test "iso: excepción autorizada sin poder registrar la auditoría → bloquea" {
  rm -rf "$WS/output"; : > "$WS/output"   # output es un fichero: el log no se puede escribir
  export SAVIA_ALLOW_CROSS_PROJECT=1
  run iso '{"tool_name":"Read","tool_input":{"file_path":"projects/proj-b/x.md"}}' "$WS"
  [ "$status" -eq 2 ]
}

# ── block-pat-file-write ────────────────────────────────────────────────────

@test "pat: tests/../devops-pat no hereda la excepción de tests/" {
  run pat '{"tool_input":{"file_path":"tests/../devops-pat"}}'
  [ "$status" -eq 2 ]
}

@test "pat: docs/../devops-pat no hereda la excepción de docs/" {
  run pat '{"tool_input":{"file_path":"docs/../devops-pat"}}'
  [ "$status" -eq 2 ]
}

@test "pat: secrets/../devops-pat (ignorado solo en apariencia) → bloquea" {
  run pat "{\"tool_input\":{\"file_path\":\"$WS/secrets/../devops-pat\"}}"
  [ "$status" -eq 2 ]
}

@test "pat: .savia/../devops-pat → bloquea" {
  run pat "{\"tool_input\":{\"file_path\":\"$WS/.savia/../devops-pat\"}}"
  [ "$status" -eq 2 ]
}

@test "pat: enlace docs/enlace → raíz del repo, fichero sensible → bloquea" {
  ln -s .. "$WS/docs/enlace"
  run pat '{"tool_input":{"file_path":"docs/enlace/devops-pat"}}'
  [ "$status" -eq 2 ]
}

@test "pat: directorio con 'tests/' como subcadena no es excepción (attests/)" {
  mkdir -p "$WS/attests"
  run pat '{"tool_input":{"file_path":"attests/devops-pat"}}'
  [ "$status" -eq 2 ]
}

@test "pat: destino en otro repo cuyo .gitignore lo ignora → permite" {
  OTRO="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/otro"; mkdir -p "$OTRO/priv"; git -C "$OTRO" init -q
  echo 'priv/' > "$OTRO/.gitignore"
  run pat "{\"tool_input\":{\"file_path\":\"$OTRO/priv/devops-pat\"}}"
  [ "$status" -eq 0 ]
}

@test "pat: destino en otro repo sin ignorar y directorio inexistente → bloquea" {
  OTRO="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/otro2"; mkdir -p "$OTRO"; git -C "$OTRO" init -q
  run pat "{\"tool_input\":{\"file_path\":\"$OTRO/nuevo/devops-pat\"}}"
  [ "$status" -eq 2 ]
}

@test "pat: valor inesperado de SAVIA_PAT_BLOCK no desactiva la protección" {
  for v in 0 no false OFF disabled ""; do
    SAVIA_PAT_BLOCK="$v" run pat '{"tool_input":{"file_path":"scripts/devops-pat"}}'
    [ "$status" -eq 2 ] || { echo "desactivado con '$v'"; return 1; }
  done
}

@test "pat: SAVIA_PAT_BLOCK=off sigue siendo la desactivación explícita" {
  SAVIA_PAT_BLOCK=off run pat '{"tool_input":{"file_path":"scripts/devops-pat"}}'
  [ "$status" -eq 0 ]
}

@test "pat: JSON no analizable por stdin → deniega" {
  run pat '{esto no es json'
  [ "$status" -eq 2 ]
}

# ── gitignore-whitelist-delta ───────────────────────────────────────────────

wl() { # $1 = JSON
  printf '%s' "$1" | CLAUDE_PROJECT_DIR="$WS" python3 "$WL"
}

@test "wl: enlace con otro nombre hacia .gitignore que añade whitelist → 1" {
  ln -s .gitignore "$WS/enlace-inocente"
  run wl "{\"tool_input\":{\"file_path\":\"$WS/enlace-inocente\",\"content\":\"!projects/secreto/\\n\"}}"
  [ "$status" -eq 1 ]
}

@test "wl: Write sin ruta evaluable → 2" {
  run wl '{"tool_name":"Write","tool_input":{"content":"!projects/x/\n"}}'
  [ "$status" -eq 2 ]
}

@test "wl: edición de otro fichero sigue sin bloquear → 0" {
  run wl "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$WS/README.md\",\"content\":\"hola\"}}"
  [ "$status" -eq 0 ]
}

# ── Ronda 1 de revisión (r1) ────────────────────────────────────────────────

@test "iso r1: Read de projects/README.md (fichero suelto versionado) → permite" {
  run iso '{"tool_name":"Read","tool_input":{"file_path":"projects/README.md"}}' "$WS"
  [ "$status" -eq 0 ]
}

@test "iso r1: Read absoluto de projects/PROJECT_TEMPLATE.md → permite" {
  run iso "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$WS/projects/PROJECT_TEMPLATE.md\"}}" "$WS"
  [ "$status" -eq 0 ]
}

@test "iso r1: Write en un proyecto que aún no existe → permite (decisión explícita: sin directorio no hay zona que proteger)" {
  run iso '{"tool_name":"Write","tool_input":{"file_path":"projects/nuevo/CLAUDE.md","content":"x"}}' "$WS"
  [ "$status" -eq 0 ]
}

@test "iso r1: proyecto cuyo directorio es un enlace fuera de projects/ → bloquea por su ruta real" {
  FUERA="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/fuera"; mkdir -p "$FUERA/proj-c"; echo d > "$FUERA/proj-c/x.md"
  ln -s "$FUERA/proj-c" "$WS/projects/proj-c"
  run iso "{\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":\"$FUERA/proj-c/x.md\"}}" "$WS"
  [ "$status" -eq 2 ]
}

@test "pat r1: Write sin ruta evaluable → deniega" {
  run pat '{"tool_name":"Write","tool_input":{}}'
  [ "$status" -eq 2 ]
}

@test "pat r1: Edit y MultiEdit sin ruta evaluable → deniegan" {
  run pat '{"tool_name":"Edit","tool_input":{"old_string":"a","new_string":"b"}}'
  [ "$status" -eq 2 ]
  run pat '{"tool_name":"MultiEdit","tool_input":{"edits":[]}}'
  [ "$status" -eq 2 ]
}

@test "pat r1: entrada sin tool_name ni ruta sigue permitida (sin cambios)" {
  run pat '{"tool_input":{}}'
  [ "$status" -eq 0 ]
}

@test "pat r1: un ancestro llamado docs fuera de la raíz del repo no exime el fichero" {
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/docs/repo"; mkdir -p "$R"; git -C "$R" init -q
  run pat "{\"tool_input\":{\"file_path\":\"$R/devops-pat\"}}"
  [ "$status" -eq 2 ]
}

@test "pat r1: docs/ dentro de la raíz del repo sigue siendo excepción" {
  R="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/docs/repo2"; mkdir -p "$R/docs"; git -C "$R" init -q
  run pat "{\"tool_input\":{\"file_path\":\"$R/docs/devops-pat\"}}"
  [ "$status" -eq 0 ]
}

@test "wl r1: JSON que no es objeto → 2" {
  run wl '[1]'
  [ "$status" -eq 2 ]
}

@test "wl r1: tool_input que no es objeto → 2" {
  run wl '{"tool_input":"x"}'
  [ "$status" -eq 2 ]
}
