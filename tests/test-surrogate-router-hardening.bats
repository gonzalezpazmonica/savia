#!/usr/bin/env bats
# Ref: auditoría Codex surrogate-router (2026-12-16) — P2 inyección task_type, P2 --telemetry sin confinar.
# No requiere sklearn: la validación ocurre antes de importarlo / ejecutar nada.

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  T="$(mktemp -d)"
  mkdir -p "$T/home/.savia" "$T/ws/output" "$T/ws/scripts/surrogate"
  git -C "$T/ws" init -q
  # router falso que registra si se ejecutó
  printf '#!/usr/bin/env python3\nopen("%s/router-ran","w").write("x")\nprint("{}")\n' "$T" > "$T/ws/scripts/surrogate/llm-router.py"
  # sklearn "disponible": python falso con sklearn/scipy
  mkdir -p "$T/fakepy/sklearn" "$T/fakepy/scipy"
  touch "$T/fakepy/sklearn/__init__.py" "$T/fakepy/scipy/__init__.py"
}

teardown() { rm -rf "$T"; }

_uncert() { # task_type
  env -i PATH="$PATH" HOME="$T/home" SAVIA_WORKSPACE_DIR="$T/ws" PYTHONPATH="$T/fakepy" \
    bash -c "source '$ROOT_DIR/scripts/savia-env.sh'; savia_model_by_uncertainty \"\$1\"" _ "$1"
}

@test "task_type con inyección: salida != 0 y no se ejecuta python" {
  run _uncert "x'+__import__('os').system('touch $T/pwned')+'"
  [ "$status" -ne 0 ]
  [ ! -e "$T/pwned" ]
  [ ! -e "$T/router-ran" ]
}

@test "task_type fuera de la lista: salida != 0" {
  run _uncert "foo"
  [ "$status" -ne 0 ]
}

@test "task_type válido sigue funcionando (exit 0)" {
  run _uncert "audit"
  [ "$status" -eq 0 ]
}

_router() {
  env -i PATH="$PATH" HOME="$T/home" WORKSPACE_DIR="$T/ws" python3 "$ROOT_DIR/scripts/surrogate/llm-router.py" --check "$@"
}

@test "--telemetry fuera de output/: salida != 0 y no escribe" {
  run _router --telemetry "$T/fuera/t.jsonl"
  [ "$status" -ne 0 ]
  [ ! -e "$T/fuera" ]
  [[ "$output" == *"output"* ]]
}

@test "--telemetry con symlink que escapa de output/: rechazado" {
  mkdir -p "$T/escape"; ln -s "$T/escape" "$T/ws/output/link"
  run _router --telemetry "$T/ws/output/link/t.jsonl"
  [ "$status" -ne 0 ]
  [ ! -e "$T/escape/t.jsonl" ]
  [[ "$output" == *"output"* ]]
}

@test "--telemetry con ../ que sale de output/: rechazado" {
  run _router --telemetry "$T/ws/output/../evil.jsonl"
  [ "$status" -ne 0 ]
  [ ! -e "$T/ws/evil.jsonl" ]
  [[ "$output" == *"output"* ]]
}

@test "--telemetry bajo output/ con error de escritura: salida != 0 con mensaje" {
  mkdir -p "$T/ws/output/ro"; chmod 555 "$T/ws/output/ro"
  [ "$(id -u)" -ne 0 ] || skip "root ignora permisos"
  run _router --telemetry "$T/ws/output/ro/sub/t.jsonl"
  chmod 755 "$T/ws/output/ro"
  [ "$status" -ne 0 ]
  [[ "$output" == *"telemetr"* ]]
}
