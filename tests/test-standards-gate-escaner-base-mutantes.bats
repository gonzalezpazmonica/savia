#!/usr/bin/env bats
# tests/test-standards-gate-escaner-base-mutantes.bats — auditoría de mutación de #1711 (L7).
# Completa tests/test-standards-gate-escaner-base.bats con los casos que dejaban vivos mutantes de
# check_confid: argumentos con los que se llama al escáner de la base, código 2, falta de origin/main,
# temporal no creable, limpieza del temporal, ruta «fuera de git» que bloquea, mensajes de cada
# fallo cerrado, base que no es un commit. Informe: docs/evidence/mutacion/pr1711-standards-gate.md.
#
# Mismo fixture que la suite base: repo git con refs/remotes/origin/main = base y HEAD = rama de la
# PR; el gate se copia a scripts/ del fixture. GATE_SRC ejecuta la suite contra otra versión del gate
# (un mutante). RUNNER_TEMP se fija dentro de $BATS_TEST_TMPDIR: así se ve qué deja el gate en disco.

# El gate y su dependencia scripts/lib/path-contain.sh (contención del temporal, L13), como en el repo.
copy_gate() {  # copy_gate <raíz del fixture>
  cp "$GATE" "$1/scripts/standards-compliance-gate.sh"
  mkdir -p "$1/scripts/lib"
  cp "$REPO_ROOT/scripts/lib/path-contain.sh" "$REPO_ROOT/scripts/lib/safe_rmtree.py" "$1/scripts/lib/"
}

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GATE="${GATE_SRC:-$REPO_ROOT/scripts/standards-compliance-gate.sh}"
  FX="$BATS_TEST_TMPDIR/fx"
  RT="$BATS_TEST_TMPDIR/rt"
  LOG="$BATS_TEST_TMPDIR/escaner.log"
  mkdir -p "$FX/scripts"
  git -C "$FX" init -q -b main
  git -C "$FX" config user.email t@example.invalid
  git -C "$FX" config user.name t
  git -C "$FX" config commit.gpgsign false
}

# Escáner con modo --pr-base que aprueba y anota sus argumentos y su TMPDIR en $LOG.
recording_scanner() {
  cat > "$FX/scripts/confidentiality-scan.sh" <<EOF
#!/usr/bin/env bash
# modos: --pr) --pr-base)
printf '%s\n' "\$@" > "$LOG"
printf 'TMPDIR=%s\n' "\${TMPDIR:-}" >> "$LOG"
exit 0
EOF
  chmod +x "$FX/scripts/confidentiality-scan.sh"
}

# Escáner con modo --pr-base que sale con el código $1.
exit_scanner() {
  printf '#!/usr/bin/env bash\n# --pr-base)\nexit %s\n' "$1" > "$FX/scripts/confidentiality-scan.sh"
  chmod +x "$FX/scripts/confidentiality-scan.sh"
}

commit_all() {
  git -C "$FX" add -A
  git -C "$FX" commit -q -m "$1"
}

mark_base() {
  git -C "$FX" update-ref refs/remotes/origin/main HEAD
  git -C "$FX" checkout -q -b pr
}

# run_gate [args…] — ejecuta el gate (solo confid) desde el fixture, con RUNNER_TEMP=$RT.
run_gate() {
  copy_gate "$FX"
  cd "$FX"
  run env -u SLDC_GATE_ROOT RUNNER_TEMP="$RT" bash "$FX/scripts/standards-compliance-gate.sh" --check confid "$@"
  echo "$output"
}

# una_sola_linea — la salida del gate tiene una sola línea de resultado («confid: …»): una rama de
# fallo que no corte con return añade una segunda línea («PASS …» o «FAIL: …») tras la primera.
# Se cuentan solo esas líneas; el stderr de mkdir o git que recoge `run` no cuenta.
una_sola_linea() {
  [ "$(printf '%s\n' "$output" | grep -cE '^(confid: |PASS|FAIL)')" -eq 1 ]
}

@test "mut: el escáner de la base recibe --pr-base <sha de la base> --repo <raíz> y TMPDIR propio" {
  recording_scanner; commit_all base
  local base; base=$(git -C "$FX" rev-parse HEAD)
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  run_gate
  [ "$status" -eq 0 ]
  [[ "$output" == *"confid: PASS (escáner de la base ${base:0:12})"* ]]
  cat "$LOG"
  [ "$(sed -n 1p "$LOG")" = "--pr-base" ]
  [ "$(sed -n 2p "$LOG")" = "$base" ]
  [ "$(sed -n 3p "$LOG")" = "--repo" ]
  [ "$(cd "$(sed -n 4p "$LOG")" && pwd -P)" = "$(cd "$FX" && pwd -P)" ]
  [[ "$(sed -n 5p "$LOG")" == "TMPDIR=$RT/confid."* ]]
}

@test "mut: el escáner de la base sale con 2 (error) → FAIL" {
  exit_scanner 2; commit_all base
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: scan de confidencialidad (escáner de la base"* ]]
}

@test "mut: sin origin/main ni --base → FAIL cerrado, sin caer al índice ni al checkout" {
  exit_scanner 0; commit_all base
  git -C "$FX" checkout -q -b pr
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: no se pudo resolver la base de merge con origin/main"* ]]
  una_sola_linea
}

@test "mut: no se puede crear el temporal → FAIL cerrado" {
  exit_scanner 0; commit_all base
  mark_base
  : > "$BATS_TEST_TMPDIR/fichero"
  RT="$BATS_TEST_TMPDIR/fichero/sub"
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: no se pudo crear el directorio temporal"* ]]
  una_sola_linea
}

@test "mut: el temporal se borra tras ejecutar el escáner de la base" {
  exit_scanner 0; commit_all base
  mark_base
  run_gate
  [ "$status" -eq 0 ]
  [ -d "$RT" ]
  [ -z "$(ls -A "$RT")" ]
}

@test "mut: el temporal se borra si la base no tiene escáner, y el mensaje lo dice" {
  echo base > "$FX/a.txt"; commit_all base
  mark_base
  exit_scanner 0; commit_all "añade escáner"
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"no tiene scripts/confidentiality-scan.sh"* ]]
  una_sola_linea
  [ -d "$RT" ]
  [ -z "$(ls -A "$RT")" ]
}

@test "mut: el temporal se borra si el escáner de la base no tiene --pr-base" {
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FX/scripts/confidentiality-scan.sh"; commit_all base
  mark_base
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"no tiene el modo --pr-base"* ]]
  [ -d "$RT" ]
  una_sola_linea
  [ -z "$(ls -A "$RT")" ]
}

@test "mut: «--pr-base» citado sin el modo «--pr-base)» no cuenta como modo" {
  printf '#!/usr/bin/env bash\n# TODO: añadir --pr-base algún día\nexit 0\n' > "$FX/scripts/confidentiality-scan.sh"
  commit_all base
  mark_base
  run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"no tiene el modo --pr-base"* ]]
}

@test "mut: --base que no es un commit (un árbol) → FAIL cerrado" {
  exit_scanner 0; commit_all base
  mark_base
  run_gate --base "$(git -C "$FX" rev-parse 'HEAD^{tree}')"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: base desconocida"* ]]
}

@test "mut: --base desconocida → el mensaje dice «base desconocida»" {
  exit_scanner 0; commit_all base
  mark_base
  run_gate --base no-existe-esta-ref
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: base desconocida: no-existe-esta-ref"* ]]
  una_sola_linea
}

@test "mut: fuera de git, el escáner del árbol que bloquea → FAIL, sin pasar a la ruta de la base" {
  local nogit="$BATS_TEST_TMPDIR/nogit"
  mkdir -p "$nogit/scripts"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$nogit/scripts/confidentiality-scan.sh"
  chmod +x "$nogit/scripts/confidentiality-scan.sh"
  copy_gate "$nogit"
  cd "$nogit"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" run env -u SLDC_GATE_ROOT RUNNER_TEMP="$RT" \
    bash "$nogit/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL: scan de confidencialidad (escáner del árbol de trabajo"* ]]
}

@test "mut: fuera de git y en verde, el gate no intenta además la ruta de la base" {
  local nogit="$BATS_TEST_TMPDIR/nogit"
  mkdir -p "$nogit/scripts"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$nogit/scripts/confidentiality-scan.sh"
  chmod +x "$nogit/scripts/confidentiality-scan.sh"
  copy_gate "$nogit"
  cd "$nogit"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" run env -u SLDC_GATE_ROOT RUNNER_TEMP="$RT" \
    bash "$nogit/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"origin/main"* ]]
  [[ "$output" != *"FAIL"* ]]
  [ ! -e "$RT" ]
}

@test "mut: con SLDC_GATE_ROOT y el gate fuera del repo, escanea ROOT con el escáner de la base" {
  recording_scanner; commit_all base
  local base; base=$(git -C "$FX" rev-parse HEAD)
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  local g="$BATS_TEST_TMPDIR/g"
  mkdir -p "$g/scripts"
  copy_gate "$g"
  # Escáner del árbol junto al gate: aprueba siempre. Si el gate lo usa, el mensaje lo delata.
  printf '#!/usr/bin/env bash\nexit 0\n' > "$g/scripts/confidentiality-scan.sh"
  chmod +x "$g/scripts/confidentiality-scan.sh"
  cd "$g"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" run env SLDC_GATE_ROOT="$FX" RUNNER_TEMP="$RT" \
    bash "$g/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"confid: PASS (escáner de la base ${base:0:12})"* ]]
  [[ "$output" != *"árbol de trabajo"* ]]
  [ "$(sed -n 3p "$LOG")" = "--repo" ]
  [ "$(cd "$(sed -n 4p "$LOG")" && pwd -P)" = "$(cd "$FX" && pwd -P)" ]
}

@test "mut: fuera de git, el escáner del árbol recibe solo --pr" {
  local nogit="$BATS_TEST_TMPDIR/nogit"
  mkdir -p "$nogit/scripts"
  cat > "$nogit/scripts/confidentiality-scan.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$LOG"
exit 0
EOF
  chmod +x "$nogit/scripts/confidentiality-scan.sh"
  copy_gate "$nogit"
  cd "$nogit"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" run env -u SLDC_GATE_ROOT RUNNER_TEMP="$RT" \
    bash "$nogit/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  cat "$LOG"
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "--pr" ]
}

@test "mut: main avanzó tras la bifurcación → escáner del punto de bifurcación, no de la punta" {
  recording_scanner; commit_all base
  local fork; fork=$(git -C "$FX" rev-parse HEAD)
  git -C "$FX" checkout -q -b pr
  echo cambio > "$FX/b.txt"; commit_all cambio
  # main avanza y su escáner bloquea: si el gate usara la punta de origin/main, daría FAIL con su SHA.
  git -C "$FX" checkout -q main
  exit_scanner 1; commit_all "main avanza"
  local tip; tip=$(git -C "$FX" rev-parse HEAD)
  git -C "$FX" update-ref refs/remotes/origin/main HEAD
  git -C "$FX" checkout -q pr
  run_gate
  [ "$status" -eq 0 ]
  [[ "$output" == *"confid: PASS (escáner de la base ${fork:0:12})"* ]]
  [[ "$output" != *"${tip:0:12}"* ]]
  [ "$(sed -n 2p "$LOG")" = "$fork" ]
}
