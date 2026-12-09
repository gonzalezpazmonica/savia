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
