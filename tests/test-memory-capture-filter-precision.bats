#!/usr/bin/env bats
# Revisión r1 de aud13-memoria-captura: el filtro de confidencialidad no puede rechazar en
# silencio la captura legítima (P1), debe dejar rastro cuando descarta algo y el directorio
# de memoria debe ser de la usuaria y no escribible por otros (P2).
# Las cadenas con forma de secreto se montan por trozos para no activar los guards del repo.

setup_file() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export REPO_ROOT
}

setup() {
  T="$BATS_TEST_TMPDIR/w"
  mkdir -p "$T"
  export HOME="$T/home"
  mkdir -p "$HOME/.savia" "$HOME/.pm-workspace"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/.claude/hooks/lib/memory-confidentiality.sh"
}

# ── P1: controles negativos (texto legítimo que debe pasar) ──────────────────

@test "P1 mkdir -p con comillas no es un secreto" {
  run memory_text_is_safe 'Decision: el instalador ejecuta mkdir -p "$DIR" antes de copiar los ficheros de configuracion'
  [ "$status" -eq 0 ]
}

@test "P1 ruta del repo sin extension no es un secreto" {
  run memory_text_is_safe 'Decisions: we decided to keep docs/rules/domain/layer-assignment-matrix as the source for the whole team'
  [ "$status" -eq 0 ]
}

@test "P1 ruta del repo con extension larga no es un secreto" {
  run memory_text_is_safe 'Decisions: we decided to move the policy to docs/rules/domain/knowledge-discovery-priority.md for the whole team'
  [ "$status" -eq 0 ]
}

@test "P1 separador markdown no es un secreto" {
  run memory_text_is_safe "$(printf 'Titulo de la seccion\n%s\nContenido normal de la seccion' '----------------------------------------------------')"
  [ "$status" -eq 0 ]
}

@test "P1 nombre de variable largo en mayusculas no es un secreto" {
  run memory_text_is_safe 'Config: se fija CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=65 para compactar antes en sesiones largas'
  [ "$status" -eq 0 ]
}

@test "P1 SHA de git en una decision no es un secreto" {
  run memory_text_is_safe 'Decision: fijamos la dependencia al commit e1d14a6c3207d778e9d47de713961990aee0b688 hasta la proxima release'
  [ "$status" -eq 0 ]
}

# ── P1: controles positivos (el filtro sigue bloqueando lo inequívoco) ───────

@test "P1 control: clave con prefijo sk- sigue bloqueada" {
  run memory_text_is_safe "Decision: usar la clave sk-""$(printf 'a1B2c3D4%.0s' 1 2 3 4 5) para el despliegue de produccion"
  [ "$status" -eq 1 ]
}

@test "P1 control: token alfanumerico largo mezclado sigue bloqueado" {
  run memory_text_is_safe "Decision: el acceso se hace con $(printf 'aB3dE6gH9jK2mN5pQ8sT1vW4yZ7cF0hJ%.0s' 1) en la consola"
  [ "$status" -eq 1 ]
}

@test "P1 control: password con valor en linea de ordenes sigue bloqueado" {
  run memory_text_is_safe 'Decision: lanzar mysql --pass''word hunter2value contra la base de datos de produccion ahora'
  [ "$status" -eq 1 ]
}

# ── P1: telemetría cuando el filtro descarta ─────────────────────────────────

@test "P1 el rechazo deja una linea en el registro sin el texto" {
  export MEMORY_FILTER_LOG="$T/filtro.log"
  run memory_text_is_safe "Decision: guardar tok""en=secret123 en el servidor de pruebas para la demo"
  [ "$status" -eq 1 ]
  [ -s "$MEMORY_FILTER_LOG" ]
  grep -q "secret" "$MEMORY_FILTER_LOG"
  ! grep -q "secret123" "$MEMORY_FILTER_LOG"
}

@test "P1 un texto aceptado no escribe en el registro" {
  export MEMORY_FILTER_LOG="$T/filtro.log"
  run memory_text_is_safe "Decision: mantener la cadencia de PR diaria acordada en la reunion de equipo"
  [ "$status" -eq 0 ]
  [ ! -s "$MEMORY_FILTER_LOG" ]
}

# ── P1: nivel de hook ────────────────────────────────────────────────────────

@test "P1 hook: fichero con mkdir -p y rutas del repo sí se guarda" {
  export CLAUDE_PROJECT_DIR="$T/ws"
  mkdir -p "$CLAUDE_PROJECT_DIR/scripts"
  cat > "$CLAUDE_PROJECT_DIR/scripts/memory-store.sh" <<'EOF'
#!/bin/bash
echo "SAVE_CALLED: $*" >> "$HOME/memory-calls.log"
EOF
  chmod +x "$CLAUDE_PROJECT_DIR/scripts/memory-store.sh"
  printf '#!/bin/bash\nmkdir -p "$DIR"\n# ver docs/rules/domain/layer-assignment-matrix\n' > "$CLAUDE_PROJECT_DIR/scripts/setup.sh"
  TOOL_NAME=Edit EDITED_FILE="$CLAUDE_PROJECT_DIR/scripts/setup.sh" run bash "$REPO_ROOT/.claude/hooks/memory-auto-capture.sh"
  [ "$status" -eq 0 ]
  grep -q "SAVE_CALLED" "$HOME/memory-calls.log"
}

# ── P2: el directorio de memoria debe ser privado ────────────────────────────

@test "P2 save_memory_file rechaza un directorio escribible por el grupo u otros" {
  source "$REPO_ROOT/.claude/hooks/lib/memory-extract-lib.sh"
  d="$T/mem"
  mkdir -p "$d"
  chmod 777 "$d"
  ITEMS_SAVED=0
  run save_memory_file "$d" "$d/MEMORY.md" "session_x.md" "x" "descripcion" "project" "contenido"
  [ "$status" -ne 0 ]
  [ ! -e "$d/session_x.md" ]
}

@test "P2 control: directorio con umask 002 y grupo propio (775) sí guarda" {
  source "$REPO_ROOT/.claude/hooks/lib/memory-extract-lib.sh"
  d="$T/mem"
  mkdir -p "$d"
  chmod 775 "$d"
  ITEMS_SAVED=0
  save_memory_file "$d" "$d/MEMORY.md" "session_x.md" "x" "descripcion" "project" "contenido"
  [ -f "$d/session_x.md" ]
}

@test "P2 control: directorio privado de la usuaria sí guarda" {
  source "$REPO_ROOT/.claude/hooks/lib/memory-extract-lib.sh"
  d="$T/mem"
  mkdir -p "$d"
  chmod 700 "$d"
  ITEMS_SAVED=0
  save_memory_file "$d" "$d/MEMORY.md" "session_x.md" "x" "descripcion" "project" "contenido"
  [ -f "$d/session_x.md" ]
}
