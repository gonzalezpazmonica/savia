#!/usr/bin/env bats
# Auditoría de mutación de #1665 (8268716ea): carpeta de memoria derivada del repo y fallo
# cerrado de scripts/knowledge-lint.sh. Cada test mata al menos un mutante que
# tests/test-knowledge-lint.bats dejaba vivo. Tabla mutante → test:
# docs/evidence/mutacion/pr1665-knowledge-lint.md
#
# Todo ocurre en carpetas de $BATS_TEST_TMPDIR (las limpia bats). Nunca se toca la memoria
# real: HOME se sustituye por una carpeta temporal en cada test que usa la ruta por defecto.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/knowledge-lint.sh"
  T="$BATS_TEST_TMPDIR"
  SLUG="$(printf '%s' "$REPO_ROOT" | sed 's#[^A-Za-z0-9]#-#g')"
  unset MEMORY_DIR
}

# El único consumidor (context-rotation.sh weekly) descarta el código de salida (`|| true`) y
# guarda la salida combinada: el mensaje es la única señal que llega. Tiene que existir, ir a
# stderr y nombrar la ruta que falta.
@test "carpeta ausente: el error va a stderr con la ruta exacta y stdout no da ningún veredicto (M07, M09-M11)" {
  local falta="$T/no-existe"
  MEMORY_DIR="$falta" run --separate-stderr bash "$SCRIPT"
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"ERROR: no existe la carpeta de memoria: $falta"* ]]
  [[ "$stderr" == *"No se ha revisado nada"* ]]
  [[ "$output" != *"no existe la carpeta"* ]]
  [[ "$output" != *"No se ha revisado nada"* ]]
  [[ "$output" != *"Items checked"* ]]
  [[ "$output" != *"HEALTHY"* ]]
}

@test "MEMORY_DIR que es un fichero y no una carpeta falla cerrado con 3 (M12)" {
  printf -- '- [x](x.md) — y\n' > "$T/fichero"
  MEMORY_DIR="$T/fichero" run --separate-stderr bash "$SCRIPT"
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"no existe la carpeta de memoria: $T/fichero"* ]]
  [[ "$output" != *"HEALTHY"* ]]
}

# MEMORY_DIR exportado pero vacío (p. ej. MEMORY_DIR= en un .env) debe caer a la carpeta derivada,
# no tratarse como la ruta "" .
@test "MEMORY_DIR vacío cae a la carpeta derivada del repo (M16)" {
  mkdir -p "$T/home/.claude/projects/$SLUG/memory"
  MEMORY_DIR="" HOME="$T/home" run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Memory dir: $T/home/.claude/projects/$SLUG/memory"* ]]
  [[ "$output" == *"HEALTHY"* ]]
}

# La carpeta sale de la ruta del repositorio, no del directorio desde el que se lanza: el
# temporizador semanal no arranca en la raíz del repo.
@test "la carpeta por defecto no depende del directorio de trabajo (M18)" {
  mkdir -p "$T/home/.claude/projects/$SLUG/memory" "$T/otro-cwd"
  cd "$T/otro-cwd"
  HOME="$T/home" run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Memory dir: $T/home/.claude/projects/$SLUG/memory"* ]]
}

@test "la carpeta por defecto analiza lo que hay: un huérfano en la memoria derivada da 1 (M01)" {
  local mem="$T/home/.claude/projects/$SLUG/memory"
  mkdir -p "$mem"
  printf -- '- [Fantasma](fantasma.md) — no existe\n' > "$mem/MEMORY.md"
  HOME="$T/home" run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Orphan index entry: fantasma.md"* ]]
  [[ "$output" == *"NEEDS ATTENTION"* ]]
}
