#!/usr/bin/env bats
# tests/bats/test-se255-gate-audit.bats — SE-255
# Ref: auditoría externa 2026-12 del hook gate-post-receive (3 P1 + 2 P2).
# Ejercita los hooks de verdad (refs reales), no solo su existencia.
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT_DIR="$REPO_ROOT/scripts"
  GATE_HOOK="$SCRIPT_DIR/gate-post-receive.sh"
  PRE_HOOK="$SCRIPT_DIR/gate-pre-receive.sh"

  TMPDIR="$(mktemp -d)"
  export HOME="$TMPDIR/home"; mkdir -p "$HOME/.savia"
  cd "$TMPDIR"
  git init --quiet -b main work
  cd work
  git config user.email "test@example.com"
  git config user.name "Test Runner"
  mkdir -p scripts
  echo "test" > README.md
  git add -A && git commit -m initial --quiet

  FAKE_UPSTREAM="$TMPDIR/upstream.git"
  git init --bare --quiet "$FAKE_UPSTREAM"
  git remote add origin "$FAKE_UPSTREAM"
  git push --quiet origin main 2>/dev/null || true

  for f in gate-init.sh gate-teardown.sh gate-post-receive.sh gate-pre-receive.sh; do
    cp "$SCRIPT_DIR/$f" scripts/ 2>/dev/null || true
  done
  GATE_DIR="$TMPDIR/gate.git"
  export SAVIA_GATE_DIR="$GATE_DIR"
}

teardown() { rm -rf "$TMPDIR"; }

_gate_with_pre() {
  git init --bare --quiet "$GATE_DIR"
  cp "$PRE_HOOK" "$GATE_DIR/hooks/pre-receive" 2>/dev/null || true
  chmod +x "$GATE_DIR/hooks/pre-receive" 2>/dev/null || true
}

@test "AC-7.1: gate-init instala hook pre-receive ejecutable" {
  run bash scripts/gate-init.sh
  [ "$status" -eq 0 ]
  [ -x "$GATE_DIR/hooks/pre-receive" ]
}

@test "AC-7.2: pre-receive rechaza el borrado de una rama" {
  _gate_with_pre
  git push --quiet "$GATE_DIR" HEAD:refs/heads/rama 2>/dev/null
  run git push "$GATE_DIR" --delete rama
  [ "$status" -ne 0 ]
  git --git-dir="$GATE_DIR" rev-parse --verify --quiet refs/heads/rama
}

@test "AC-7.3: pre-receive rechaza actualizaciones no fast-forward" {
  _gate_with_pre
  echo x > x.txt && git add x.txt && git commit -m x --quiet
  git push --quiet "$GATE_DIR" HEAD:refs/heads/rama 2>/dev/null
  before=$(git --git-dir="$GATE_DIR" rev-parse refs/heads/rama)
  git reset --hard HEAD~1 --quiet
  echo y > y.txt && git add y.txt && git commit -m y --quiet
  run git push --force "$GATE_DIR" HEAD:refs/heads/rama
  [ "$status" -ne 0 ]
  [ "$(git --git-dir="$GATE_DIR" rev-parse refs/heads/rama)" = "$before" ]
}

# Ejecuta el hook post-receive a mano con un pr-plan simulado.
# $1 = código de salida del pr-plan simulado
_run_post_receive() {
  git init --bare --quiet "$GATE_DIR"
  git --git-dir="$GATE_DIR" remote add upstream "$FAKE_UPSTREAM"
  printf '#!/usr/bin/env bash\nexit %s\n' "$1" > scripts/pr-plan.sh
  git add -A && git commit -m stub --quiet
  git push --quiet "$GATE_DIR" HEAD:refs/heads/rama 2>/dev/null
  new=$(git rev-parse HEAD)
  cd "$GATE_DIR"
  echo "1111111111111111111111111111111111111111 $new refs/heads/rama" | GIT_DIR=. bash "$GATE_HOOK"
}

# Mide el código de salida del SCRIPT invocado a mano. Git ignora el código de
# salida de post-receive: el cliente de `git push` ve éxito y la ref queda en el
# gate aunque pr-plan falle (límite conocido, ver docs SE-255). Sirve para logs y
# para quien invoque el hook directamente; no es una garantía de rechazo del envío.
@test "AC-7.4: el script post-receive sale distinto de 0 si pr-plan falla (git no lo propaga al cliente)" {
  run _run_post_receive 1
  [ "$status" -ne 0 ]
  [[ "$output" == *"GATE BLOCKED"* ]]
}

@test "AC-7.5: post-receive no pisa upstream si el rebase falla" {
  echo base > a.txt && git add a.txt && git commit -m base --quiet
  git push --quiet "$FAKE_UPSTREAM" HEAD:refs/heads/rama 2>/dev/null
  base=$(git rev-parse HEAD)
  echo up > a.txt && git commit -am up --quiet
  git push --quiet "$FAKE_UPSTREAM" HEAD:refs/heads/rama 2>/dev/null
  up_sha=$(git rev-parse HEAD)
  git reset --hard "$base" --quiet
  echo gate > a.txt && git commit -am gate --quiet
  run _run_post_receive 0
  [ "$status" -ne 0 ]
  [ "$(git --git-dir="$FAKE_UPSTREAM" rev-parse refs/heads/rama)" = "$up_sha" ]
}

@test "AC-7.6: post-receive no usa reenvío forzado" {
  ! grep -qE -- '--force|force-with-lease|\+refs' "$GATE_HOOK"
}

@test "AC-7.7: post-receive ignora borrados sin intentar reenviar" {
  git init --bare --quiet "$TMPDIR/g2.git"
  cd "$TMPDIR/g2.git"
  run bash -c "echo '1111111111111111111111111111111111111111 0000000000000000000000000000000000000000 refs/heads/rama' | GIT_DIR=. bash '$GATE_HOOK'"
  [[ "$output" != *"GATE ERROR"* ]]
}

# Revisión r1 (P1-A): el remoto origin-upstream no puede ser una vía de envío que se salte el gate.
@test "AC-7.9: tras gate-init, enviar a origin-upstream falla y no llega al upstream" {
  bash scripts/gate-init.sh
  run git push origin-upstream HEAD:refs/heads/salto
  [ "$status" -ne 0 ]
  run git --git-dir="$FAKE_UPSTREAM" rev-parse --verify --quiet refs/heads/salto
  [ "$status" -ne 0 ]
  # La lectura sigue funcionando (AC-5.1).
  run git fetch origin-upstream
  [ "$status" -eq 0 ]
}

@test "AC-7.10: teardown restaura el envío directo (sin pushurl residual)" {
  bash scripts/gate-init.sh
  bash scripts/gate-teardown.sh
  run git config --get-all remote.origin.pushurl
  [ "$status" -ne 0 ]
  run git push origin HEAD:refs/heads/directo
  [ "$status" -eq 0 ]
  git --git-dir="$FAKE_UPSTREAM" rev-parse --verify --quiet refs/heads/directo
}

# Revisión r1 (P2): coherencia de modos con los hermanos gate-*.sh.
@test "AC-7.11: gate-pre-receive.sh se versiona ejecutable (100755)" {
  run git -C "$REPO_ROOT" ls-files -s scripts/gate-pre-receive.sh
  [[ "$output" == 100755* ]]
}

# Revisión r2 (P1): el modo se mide sobre lo commiteado (HEAD), no sobre el índice.
@test "AC-7.14: gate-pre-receive.sh es 100755 en el árbol commiteado (HEAD)" {
  run git -C "$REPO_ROOT" ls-tree HEAD scripts/gate-pre-receive.sh
  [[ "$output" == 100755* ]]
}

# Revisión r2 (P2): varios pushurl previos no deben abortar init a medias.
@test "AC-7.12: gate-init con varios pushurl previos termina bien y deja origin operativo" {
  git init --bare --quiet "$TMPDIR/otro.git"
  git config --add remote.origin.pushurl "$FAKE_UPSTREAM"
  git config --add remote.origin.pushurl "$TMPDIR/otro.git"
  run bash scripts/gate-init.sh
  [ "$status" -eq 0 ]
  run git remote get-url origin
  [ "$output" == "$GATE_DIR" ]
  run git config --get savia.gate.enabled
  [ "$status" -eq 0 ]
}

# Revisión r2 (P2): init/teardown no pierden la configuración de envío del usuario.
@test "AC-7.13: teardown restaura los pushurl que el usuario tenía antes de init" {
  git init --bare --quiet "$TMPDIR/otro.git"
  git config --add remote.origin.pushurl "$FAKE_UPSTREAM"
  git config --add remote.origin.pushurl "$TMPDIR/otro.git"
  bash scripts/gate-init.sh
  run bash scripts/gate-teardown.sh
  [ "$status" -eq 0 ]
  run git config --get-all remote.origin.pushurl
  [ "$status" -eq 0 ]
  [ "${lines[0]}" == "$FAKE_UPSTREAM" ]
  [ "${lines[1]}" == "$TMPDIR/otro.git" ]
  [ "${#lines[@]}" -eq 2 ]
  run git config --get-all savia.gate.pushurl
  [ "$status" -ne 0 ]
}

@test "AC-7.8: teardown elimina savia.gate.* aunque haya valores duplicados" {
  bash scripts/gate-init.sh
  git config --add savia.gate.enabled true
  run bash scripts/gate-teardown.sh
  [ "$status" -eq 0 ]
  run git config --get-all savia.gate.enabled
  [ "$status" -ne 0 ]
}

# Auditoría Codex gate-pre-receive (2026-12-17, P2 bloqueante): refs fuera de
# refs/heads/ no se validaban y salían con éxito.
@test "AC-7.15: pre-receive rechaza refs fuera de refs/heads (tags, notes, refs ad hoc)" {
  _gate_with_pre
  for ref in refs/tags/release refs/notes/commits refs/pull/1/head refs/custom/x; do
    run git push "$GATE_DIR" "HEAD:$ref"
    [ "$status" -ne 0 ]
    run git --git-dir="$GATE_DIR" rev-parse --verify --quiet "$ref"
    [ "$status" -ne 0 ]
  done
}

@test "AC-7.16: pre-receive rechaza un tag directo y una ref mixta aborta todo el envío" {
  _gate_with_pre
  run bash -c "printf '%s\n' '1111111111111111111111111111111111111111 2222222222222222222222222222222222222222 refs/tags/release' | bash '$PRE_HOOK'"
  [ "$status" -ne 0 ]
  [[ "$output" == *"GATE REJECTED"* ]]
  head=$(git rev-parse HEAD)
  run bash -c "printf '%s\n' '0000000000000000000000000000000000000000 $head refs/heads/ok' '0000000000000000000000000000000000000000 $head refs/tags/t' | bash '$PRE_HOOK'"
  [ "$status" -ne 0 ]
}

@test "AC-7.17: pre-receive sigue aceptando una rama nueva" {
  _gate_with_pre
  run git push "$GATE_DIR" HEAD:refs/heads/nueva
  [ "$status" -eq 0 ]
}

# Auditoría Codex gate-pre-receive (P2): init no puede declarar SKIP con un gate roto.
@test "AC-7.18: gate-init repara el hook pre-receive retirado en vez de declarar SKIP" {
  bash scripts/gate-init.sh
  rm "$GATE_DIR/hooks/pre-receive"
  run bash scripts/gate-init.sh
  [ "$status" -eq 0 ]
  [ -x "$GATE_DIR/hooks/pre-receive" ]
  [ -x "$GATE_DIR/hooks/post-receive" ]
}

@test "AC-7.19: gate-init repara un hook no ejecutable o alterado" {
  bash scripts/gate-init.sh
  chmod -x "$GATE_DIR/hooks/post-receive"
  echo 'exit 0' > "$GATE_DIR/hooks/pre-receive"
  run bash scripts/gate-init.sh
  [ "$status" -eq 0 ]
  [ -x "$GATE_DIR/hooks/post-receive" ]
  cmp "$GATE_DIR/hooks/pre-receive" scripts/gate-pre-receive.sh
}

@test "AC-7.20: gate-init falla cerrado si origin ya no apunta al gate" {
  bash scripts/gate-init.sh
  git remote set-url origin "$FAKE_UPSTREAM"
  run bash scripts/gate-init.sh
  [ "$status" -ne 0 ]
  [[ "$output" != *"SKIP"* ]]
}

@test "AC-7.21: gate-init falla cerrado si el bare repo perdió el remoto upstream" {
  bash scripts/gate-init.sh
  git --git-dir="$GATE_DIR" remote remove upstream
  run bash scripts/gate-init.sh
  [ "$status" -ne 0 ]
}

@test "AC-7.22: gate-init con el gate sano sigue reportando SKIP" {
  bash scripts/gate-init.sh
  run bash scripts/gate-init.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"SKIP"* ]]
}

# Revisión Codex (HOLD, P2 bloqueante): upstream debe apuntar al remoto original.
@test "AC-7.23: gate-init falla cerrado si la URL upstream del gate fue alterada" {
  bash scripts/gate-init.sh
  git --git-dir="$GATE_DIR" remote set-url upstream /tmp/destino-equivocado.git
  run bash scripts/gate-init.sh
  [ "$status" -ne 0 ]
  [[ "$output" != *"SKIP"* ]]
}
