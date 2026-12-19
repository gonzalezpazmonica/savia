#!/usr/bin/env bats
# tests/test-standards-gate-escaner-base.bats — lección L7: el Standards Compliance Gate juzga la
# confidencialidad con el escáner de la BASE, no con el del checkout de la PR (como el job
# «Confidentiality scan (PR)» de confidentiality-gate.yml). Una PR que rebaja el escáner a `exit 0`
# no puede poner en verde el gate que la juzga.
#
# Fixture: repo git con refs/remotes/origin/main = base y HEAD = rama de la PR. El gate se copia a
# scripts/ del fixture, para que $SCRIPT_DIR/confidentiality-scan.sh sea el escáner de la rama (así
# corre en la CI). GATE_SRC permite ejecutar la misma suite contra otra versión del gate (p. ej. la
# de origin/main, para enseñar el rojo).

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GATE="${GATE_SRC:-$REPO_ROOT/scripts/standards-compliance-gate.sh}"
  FX="$BATS_TEST_TMPDIR/fx"
  mkdir -p "$FX/scripts"
  git -C "$FX" init -q -b main
  git -C "$FX" config user.email t@example.invalid
  git -C "$FX" config user.name t
  git -C "$FX" config commit.gpgsign false
}

# Escáner que bloquea: emite findings y sale 1 en cualquier modo, también en --pr-base).
blocking_scanner() {
  cat > "$FX/scripts/confidentiality-scan.sh" <<'EOF'
#!/usr/bin/env bash
# modos: --pr) --pr-base) — fixture que siempre encuentra un dato vetado
echo 'gate-result: {"result":"findings"}'
exit 1
EOF
  chmod +x "$FX/scripts/confidentiality-scan.sh"
}

# Escáner rebajado por la PR: aprueba todo.
lowered_scanner() {
  printf '#!/usr/bin/env bash\n# --pr-base)\nexit 0\n' > "$FX/scripts/confidentiality-scan.sh"
  chmod +x "$FX/scripts/confidentiality-scan.sh"
}

commit_all() {
  git -C "$FX" add -A
  git -C "$FX" commit -q -m "$1"
}

# Base = commit actual; la rama de la PR parte de aquí.
mark_base() {
  git -C "$FX" update-ref refs/remotes/origin/main HEAD
  git -C "$FX" checkout -q -b pr
}

# El gate y su dependencia scripts/lib/path-contain.sh (contención del temporal, L13), como en el repo.
copy_gate() {  # copy_gate <raíz del fixture>
  cp "$GATE" "$1/scripts/standards-compliance-gate.sh"
  mkdir -p "$1/scripts/lib"
  cp "$REPO_ROOT/scripts/lib/path-contain.sh" "$REPO_ROOT/scripts/lib/safe_rmtree.py" "$1/scripts/lib/"
}

run_gate() {
  copy_gate "$FX"
  cd "$FX"
  run env -u SLDC_GATE_ROOT bash "$FX/scripts/standards-compliance-gate.sh" --check confid
}

@test "L7: la PR rebaja el escáner a exit 0 y el gate sigue bloqueando con el de la base" {
  blocking_scanner; echo base > "$FX/a.txt"; commit_all base
  mark_base
  lowered_scanner; echo cambio > "$FX/b.txt"; commit_all "rebaja el escáner"
  run_gate
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
}

@test "L7: la base no tiene escáner → falla cerrado, sin volver al del checkout" {
  echo base > "$FX/a.txt"; commit_all base
  mark_base
  lowered_scanner; commit_all "añade un escáner que aprueba todo"
  run_gate
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
  [[ "$output" == *"base"* ]]
}

@test "L7: el escáner de la base sin modo --pr-base → falla cerrado" {
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FX/scripts/confidentiality-scan.sh"; commit_all base
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  run_gate
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
  [[ "$output" == *"--pr-base"* ]]
}

@test "L7: escáner igual en base y rama, que bloquea → FAIL como hoy" {
  blocking_scanner; commit_all base
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  run_gate
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
}

@test "L7: escáner igual en base y rama, que aprueba → PASS como hoy" {
  lowered_scanner; commit_all base
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  run_gate
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"confid: PASS"* ]]
}

@test "L7: --base explícito manda sobre origin/main" {
  blocking_scanner; commit_all base
  local bloqueante; bloqueante=$(git -C "$FX" rev-parse HEAD)
  lowered_scanner; commit_all "rebaja"
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  copy_gate "$FX"
  cd "$FX"
  run env -u SLDC_GATE_ROOT bash "$FX/scripts/standards-compliance-gate.sh" --check confid --base "$bloqueante"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
}

@test "L7: --base que no existe → falla cerrado" {
  lowered_scanner; commit_all base
  mark_base
  copy_gate "$FX"
  cd "$FX"
  run env -u SLDC_GATE_ROOT bash "$FX/scripts/standards-compliance-gate.sh" --check confid --base no-existe-esta-ref
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"confid: FAIL"* ]]
}

@test "L7: fuera de un repo git usa el escáner del árbol de trabajo y lo dice" {
  local nogit="$BATS_TEST_TMPDIR/nogit"
  mkdir -p "$nogit/scripts"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$nogit/scripts/confidentiality-scan.sh"
  chmod +x "$nogit/scripts/confidentiality-scan.sh"
  copy_gate "$nogit"
  cd "$nogit"
  GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" run env -u SLDC_GATE_ROOT bash "$nogit/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"confid: PASS"* ]]
  [[ "$output" == *"escáner del árbol de trabajo, no de la base"* ]]
}

@test "L7: sin lib/path-contain.sh falla cerrado y no deja el temporal del escáner huérfano" {
  blocking_scanner; commit_all base
  mark_base
  echo cambio > "$FX/b.txt"; commit_all cambio
  cp "$GATE" "$FX/scripts/standards-compliance-gate.sh"   # sin scripts/lib/
  local cache="$BATS_TEST_TMPDIR/cache"; mkdir -p "$cache"
  cd "$FX"
  run env -u SLDC_GATE_ROOT -u RUNNER_TEMP XDG_CACHE_HOME="$cache" \
    bash "$FX/scripts/standards-compliance-gate.sh" --check confid
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"falta"*"path-contain.sh"* ]]
  run find "$cache" -mindepth 2 -name 'confid.*'
  echo "huérfanos: $output"
  [ -z "$output" ]
}
