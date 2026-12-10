#!/usr/bin/env bats
# Auditoría externa de Codex (2026-12-09), P1: safe_rmtree.py resolvía la raíz con
# realpath() en _relative() y otra vez al abrirla. Cambiar un antecesor escribible por un
# enlace entre las dos resoluciones sacaba el borrado de la raíz validada.
# Reproducción del informe: parent/root y evil/root/victim/secret; tras resolver la raíz,
# parent pasa a ser un enlace a evil; safe_remove(parent/root, parent/root/victim) borraba
# evil/root/victim. Debe fallar cerrado: nada fuera de la raíz original se toca.

REPO="${BATS_TEST_DIRNAME}/.."
HELPER="${REPO}/scripts/lib/safe_rmtree.py"
CARRERA="${BATS_TEST_DIRNAME}/helpers/safe_rmtree_carrera.py"
SUSTITUCION="${BATS_TEST_DIRNAME}/helpers/safe_rmtree_sustitucion.py"
SUSTITUCION_REL="${BATS_TEST_DIRNAME}/helpers/safe_rmtree_sustitucion_relative.py"

setup() {
  W="$(mktemp -d)"
  mkdir -p "$W/parent/root/victim" "$W/evil/root/victim"
  : > "$W/evil/root/victim/secret"
  : > "$W/parent/root/victim/propio"
}
teardown() { [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"; }

@test "carrera en antecesor de ROOT: no borra evil/root/victim" {
  run python3 -I "$CARRERA" "$HELPER" "$W"
  [[ -e "$W/evil/root/victim/secret" ]]
}

@test "carrera en antecesor de ROOT: la operación acaba rechazada" {
  run python3 -I "$CARRERA" "$HELPER" "$W"
  [[ "$output" == rechazado:* ]]
}

@test "ROOT con enlace legítimo en un antecesor (sin carrera) sigue borrando" {
  mkdir -p "$W/real/ws/a"
  ln -s "$W/real" "$W/enlace"
  run python3 -I "$HELPER" "$W/enlace/ws" "$W/enlace/ws/a"
  [[ "$status" -eq 0 ]]
  [[ ! -e "$W/real/ws/a" && -d "$W/real/ws" ]]
}

@test "CLI: ruta con .. que apunta fuera de ROOT se rechaza" {
  run python3 -I "$HELPER" "$W/parent/root" "$W/parent/root/../../evil/root/victim"
  [[ "$status" -ne 0 ]]
  [[ -e "$W/evil/root/victim/secret" ]]
}

# Codex 2026-12-09 (3.ª ronda), P1: un antecesor sustituido por un directorio REAL (no un
# enlace) entre resolver y abrir la raíz pasaba la apertura con O_NOFOLLOW. Se compara
# (st_dev, st_ino) de la raíz registrado al resolver con el fstat del descriptor abierto.
@test "sustitución de antecesor por directorio real: no borra en el árbol sustituto" {
  mkdir -p "$W/sustituto/root/victim"
  : > "$W/sustituto/root/victim/secret"
  run python3 -I "$SUSTITUCION" "$HELPER" "$W"
  [[ "$output" == rechazado:* ]]
  [[ -e "$W/parent/root/victim/secret" ]]
}

@test "sustitución de antecesor por directorio real: aborta con error explícito" {
  mkdir -p "$W/sustituto/root/victim"
  : > "$W/sustituto/root/victim/secret"
  run python3 -I "$SUSTITUCION" "$HELPER" "$W"
  [[ "$output" == rechazado:*"la raíz abierta no es la resuelta"* ]]
  [[ -e "$W/parent/root/victim/secret" ]]
  [[ -e "$W/parent.orig/root/victim/propio" ]]
}

# Revisión r1 (P2): la identidad se tomaba tras realpath() y _relative(); una sustitución
# dentro de esa ventana se aceptaba y borraba en el árbol sustituto. La identidad se toma
# con os.stat(root) ANTES de resolver.
@test "sustitución entre realpath y registro de identidad: no borra en el árbol sustituto" {
  mkdir -p "$W/sustituto/root/victim"
  : > "$W/sustituto/root/victim/secret"
  run python3 -I "$SUSTITUCION_REL" "$HELPER" "$W"
  [[ "$output" == rechazado:*"la raíz abierta no es la resuelta"* ]]
  [[ -e "$W/parent/root/victim/secret" ]]
  [[ -e "$W/parent.orig/root/victim/propio" ]]
}
