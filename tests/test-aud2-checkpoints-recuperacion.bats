#!/usr/bin/env bats
# Auditoría externa 2 (checkpoints/recuperación): rutas fuera de base, stash ajeno,
# éxito anunciado tras fallo y carrera en spill. Todo en directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export HOME="$T/home"; mkdir -p "$HOME"
}
teardown() { cd /; chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"; }

# ── dev-session-discard ──────────────────────────────────────────────────────
@test "discard: ID con .. no borra un .lock fuera de .claude/sessions" {
  P="$T/proj"; mkdir -p "$P/.claude/sessions" "$P/output/dev-sessions"
  echo x > "$P/outside.lock"
  CLAUDE_PROJECT_DIR="$P" run bash "$REPO_ROOT/scripts/dev-session-discard.sh" "../../outside"
  [ "$status" -ne 0 ]
  [ -f "$P/outside.lock" ]
}

@test "discard: ID con .. no mueve un state.json fuera de output/dev-sessions" {
  P="$T/proj"; mkdir -p "$P/.claude/sessions" "$P/output/dev-sessions" "$P/victim"
  echo '{}' > "$P/victim/state.json"
  CLAUDE_PROJECT_DIR="$P" run bash "$REPO_ROOT/scripts/dev-session-discard.sh" "../../victim"
  [ "$status" -ne 0 ]
  [ -f "$P/victim/state.json" ]
  [ ! -f "$P/victim/state.json.discarded" ]
}

@test "discard: ID legítimo sigue funcionando" {
  P="$T/proj"; mkdir -p "$P/.claude/sessions" "$P/output/dev-sessions"
  echo x > "$P/.claude/sessions/abc-1.lock"
  CLAUDE_PROJECT_DIR="$P" run bash "$REPO_ROOT/scripts/dev-session-discard.sh" "abc-1"
  [ "$status" -eq 0 ]
  [ ! -f "$P/.claude/sessions/abc-1.lock" ]
}

# ── config-snapshot restore ──────────────────────────────────────────────────
@test "config-snapshot: restore ../outside no sustituye un destino arbitrario" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"; mkdir -p "$SAVIA_CONFIG_SNAPSHOT_DIR"
  echo evil > "$T/outside"; echo "$T/victim" > "$T/outside.path"; echo orig > "$T/victim"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "../outside" --confirm
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim")" = "orig" ]
}

@test "config-snapshot: restore rechaza destino symlink" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws"; echo '{"v":1}' > "$T/ws/settings.json"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/settings.json")
  echo secret > "$T/victim"; rm "$T/ws/settings.json"; ln -s "$T/victim" "$T/ws/settings.json"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim")" = "secret" ]
}

@test "config-snapshot: restore rechaza snapshot manipulado (hash no coincide)" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws"; echo '{"v":1}' > "$T/ws/settings.json"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/settings.json")
  echo tampered > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -ne 0 ]
  [ "$(cat "$T/ws/settings.json")" = '{"v":1}' ]
}

@test "config-snapshot: restore no anuncia éxito si la copia falla" {
  [ "$(id -u)" -ne 0 ] || skip "root escribe sobre ficheros de solo lectura"
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws/.claude"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo '{"v":2}' > "$T/ws/.claude/settings.json"; chmod 444 "$T/ws/.claude/settings.json"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -ne 0 ]
  [[ "$output" != *"Restaurado"* ]]
  [[ "$output" == *"solo lectura"* ]]
  [ "$(cat "$T/ws/.claude/settings.json")" = '{"v":2}' ]
}

@test "config-snapshot: restore no anuncia éxito si lo escrito no coincide con la copia" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws/.claude" "$T/bin"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo '{"v":2}' > "$T/ws/.claude/settings.json"
  real_cp=$(command -v cp)
  cat > "$T/bin/cp" <<EOS
#!/bin/sh
for last in "\$@"; do :; done
case "\$last" in *.savia-restore.*) echo truncado > "\$last"; exit 0 ;; esac
exec "$real_cp" "\$@"
EOS
  chmod +x "$T/bin/cp"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -ne 0 ]
  [[ "$output" != *"Restaurado"* ]]
  [[ "$output" == *"no coincide"* ]]
}

@test "config-snapshot: restore de la copia más antigua con la retención llena no la borra" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps" SAVIA_CONFIG_SNAPSHOT_KEEP=2
  mkdir -p "$T/ws/.claude"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo '{"v":2}' > "$T/ws/.claude/settings.json"
  bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json" >/dev/null
  echo '{"v":3}' > "$T/ws/.claude/settings.json"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -eq 0 ]
  [ "$(cat "$T/ws/.claude/settings.json")" = '{"v":1}' ]
  [ "$(cat "$SAVIA_CONFIG_SNAPSHOT_DIR/$id")" = '{"v":1}' ]
  [ -f "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path" ]
}

@test "config-snapshot: restore legítimo sigue funcionando" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws/.claude"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo '{"v":2}' > "$T/ws/.claude/settings.json"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -eq 0 ]
  [ "$(cat "$T/ws/.claude/settings.json")" = '{"v":1}' ]
}

@test "config-snapshot: restore no escribe a través de un hardlink hacia fuera (P1 Codex)" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws/.claude"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo secret > "$T/victim"; ln -f "$T/victim" "$T/ws/.claude/settings.json"
  run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -eq 0 ]
  [ "$(cat "$T/victim")" = secret ]
  [ "$(cat "$T/ws/.claude/settings.json")" = '{"v":1}' ]
  [ "$(ls -A "$T/ws/.claude")" = settings.json ]
}

@test "config-snapshot: restore con sustitución fallida conserva el destino y no deja temporales" {
  export SAVIA_CONFIG_SNAPSHOT_DIR="$T/snaps"
  mkdir -p "$T/ws/.claude" "$T/bin"; echo '{"v":1}' > "$T/ws/.claude/settings.json"
  export CLAUDE_PROJECT_DIR="$T/ws"
  id=$(bash "$REPO_ROOT/scripts/config-snapshot.sh" snapshot "$T/ws/.claude/settings.json")
  echo '{"v":2}' > "$T/ws/.claude/settings.json"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/mv"; chmod +x "$T/bin/mv"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/config-snapshot.sh" restore "$id" --confirm
  [ "$status" -ne 0 ]
  [[ "$output" != *"Restaurado"* ]]
  [ "$(cat "$T/ws/.claude/settings.json")" = '{"v":2}' ]
  [ "$(ls -A "$T/ws/.claude")" = settings.json ]
}

# ── checkpoint.sh ────────────────────────────────────────────────────────────
@test "checkpoint: init con .. no escribe fuera de SAVIA_CHECKPOINTS" {
  export SAVIA_CHECKPOINTS="$T/cp/a"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init "../../victim" spec
  [ "$status" -ne 0 ]
  [ ! -e "$T/victim.json" ]
}

@test "checkpoint: update con .. se rechaza" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$SAVIA_CHECKPOINTS"
  echo '{"completed_steps":[],"pending_steps":[],"last_safe_checkpoint":""}' > "$T/victim.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" update "../victim" s done x
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.json")" = '{"completed_steps":[],"pending_steps":[],"last_safe_checkpoint":""}' ]
}

@test "checkpoint: spec con comillas produce JSON válido" {
  export SAVIA_CHECKPOINTS="$T/cp"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 'a"b\c'
  [ "$status" -eq 0 ]
  python3 -c "import json,sys;d=json.load(open(sys.argv[1]));assert d['spec_id']=='a\"b\\\\c'" "$T/cp/run1.json"
}

@test "checkpoint: init falla (exit!=0) si no puede escribir" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"; chmod 555 "$T/cp"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 s
  chmod 755 "$T/cp"
  [ "$status" -ne 0 ]
}

@test "checkpoint: update fallido (JSON roto) propaga fallo" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"; echo '{' > "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" update run1 s done x
  [ "$status" -ne 0 ]
}

@test "checkpoint: status con JSON roto propaga el fallo de jq (antes salía 0)" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"; echo '{' > "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" status run1
  [ "$status" -ne 0 ]
}

@test "checkpoint: init no sigue un symlink hacia fuera (P1 Codex)" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"
  echo ORIGINAL > "$T/victim.txt"; ln -s "$T/victim.txt" "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 spec
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.txt")" = ORIGINAL ]
}

@test "checkpoint: update no sigue un symlink hacia fuera (P1 Codex)" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"
  echo '{"completed_steps":[],"pending_steps":[],"last_safe_checkpoint":""}' > "$T/victim.txt"
  ln -s "$T/victim.txt" "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" update run1 s done x
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.txt")" = '{"completed_steps":[],"pending_steps":[],"last_safe_checkpoint":""}' ]
}

@test "checkpoint: init sobre symlink colgante no crea el destino" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"
  ln -s "$T/nuevo.txt" "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 spec
  [ "$status" -ne 0 ]
  [ ! -e "$T/nuevo.txt" ]
}

@test "checkpoint: init no escribe a través de un hardlink hacia fuera" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"
  echo ORIGINAL > "$T/victim.txt"; ln "$T/victim.txt" "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 spec
  [ "$status" -eq 0 ]
  [ "$(cat "$T/victim.txt")" = ORIGINAL ]
  [ "$(jq -r .spec_id "$T/cp/run1.json")" = spec ]
}

@test "checkpoint: update no escribe a través de un hardlink hacia fuera" {
  export SAVIA_CHECKPOINTS="$T/cp"; mkdir -p "$T/cp"
  orig='{"completed_steps":[],"pending_steps":[],"last_safe_checkpoint":""}'
  echo "$orig" > "$T/victim.txt"; ln "$T/victim.txt" "$T/cp/run1.json"
  run bash "$REPO_ROOT/scripts/checkpoint.sh" update run1 s done x
  [ "$status" -eq 0 ]
  [ "$(cat "$T/victim.txt")" = "$orig" ]
  [ "$(jq -r '.completed_steps[0]' "$T/cp/run1.json")" = s ]
  [ "$(ls -A "$T/cp")" = run1.json ]
}

@test "checkpoint: init/update/status legítimos" {
  export SAVIA_CHECKPOINTS="$T/cp"
  bash "$REPO_ROOT/scripts/checkpoint.sh" init run1 spec
  run bash "$REPO_ROOT/scripts/checkpoint.sh" update run1 s1 done x
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/scripts/checkpoint.sh" status run1
  [[ "$output" == *"done=s1"* ]]
}

# ── restore-checkpoint.sh ────────────────────────────────────────────────────
mkrepo() {
  R="$T/repo"; mkdir -p "$R"; cd "$R"
  git init -q . ; git config user.email a@b.c; git config user.name t
  echo 1 > a; echo 1 > b; git add a b; git commit -qm init
  CP="$REPO_ROOT/scripts/restore-checkpoint.sh"
  # Metadatos del checkpoint en el directorio temporal, nunca en el /tmp global.
  export SAVIA_CHECKPOINT_FILE="$T/savia-checkpoint.json"
}

@test "restore-checkpoint: restore no hace pop de un stash ajeno más reciente" {
  mkrepo
  echo cp > a
  run bash "$CP" save desc
  [ "$status" -eq 0 ]
  echo foreign > b; git stash push -qm "otro trabajo"
  run bash "$CP" restore
  [ "$(cat a)" = "cp" ]
  [ "$(cat b)" = "1" ]
  git stash list | grep -q "otro trabajo"
}

@test "restore-checkpoint: save sin cambios no anuncia éxito ni escribe metadatos" {
  mkrepo
  run bash "$CP" save desc
  [ "$status" -ne 0 ]
  [[ "$output" != *"Checkpoint saved"* ]]
  [ ! -f "$SAVIA_CHECKPOINT_FILE" ]
}

@test "restore-checkpoint: los metadatos van a SAVIA_CHECKPOINT_FILE y no tocan el /tmp global" {
  mkrepo
  glob=/tmp/savia-checkpoint.json
  before=$(stat -c '%Y %s' "$glob" 2>/dev/null || echo none)
  echo cp > a
  run bash "$CP" save desc
  [ "$status" -eq 0 ]
  [ -f "$SAVIA_CHECKPOINT_FILE" ]
  [ "$(stat -c '%Y %s' "$glob" 2>/dev/null || echo none)" = "$before" ]
}

@test "restore-checkpoint: save no sobrescribe el destino de un enlace simbólico" {
  mkrepo
  echo intacto > "$T/victim"
  ln -s "$T/victim" "$SAVIA_CHECKPOINT_FILE"
  echo cp > a
  run bash "$CP" save desc
  [ "$status" -eq 0 ]
  [ "$(cat "$T/victim")" = intacto ]
  [ ! -L "$SAVIA_CHECKPOINT_FILE" ]
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["stash_sha"]' "$SAVIA_CHECKPOINT_FILE"
}

@test "restore-checkpoint: save no crea el destino de un enlace colgante" {
  mkrepo
  ln -s "$T/absent" "$SAVIA_CHECKPOINT_FILE"
  echo cp > a
  run bash "$CP" save desc
  [ "$status" -eq 0 ]
  [ ! -e "$T/absent" ]
  [ ! -L "$SAVIA_CHECKPOINT_FILE" ]
  [ -f "$SAVIA_CHECKPOINT_FILE" ]
}

# El asunto del stash recorta espacios finales y une las líneas: la descripción
# tal cual no sirve para comprobar que se guardó.
assert_saved() {
  [ "$status" -eq 0 ]
  [[ "$output" == *"Checkpoint saved"* ]]
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["stash_sha"])' "$SAVIA_CHECKPOINT_FILE")" = "$(git rev-parse refs/stash)" ]
}

@test "restore-checkpoint: save con espacio final en la descripción registra el stash creado" {
  mkrepo
  echo cp > a
  run bash "$CP" save "desc "
  assert_saved
}

@test "restore-checkpoint: save con descripción de varias líneas registra el stash creado" {
  mkrepo
  echo cp > a
  run bash "$CP" save $'primera\nsegunda'
  assert_saved
  run bash "$CP" restore
  [ "$(cat a)" = cp ]
}

@test "restore-checkpoint: save con salto de línea final registra el stash creado" {
  mkrepo
  echo cp > a
  run bash "$CP" save $'desc\n'
  assert_saved
}

# Codex #1828 P1: sin un registro legible no se adivina qué checkpoint restaurar.
two_checkpoints() {
  mkrepo
  echo uno > a; bash "$CP" save uno >/dev/null
  echo dos > b; bash "$CP" save dos >/dev/null
}
assert_nothing_restored() {
  [ "$status" -eq 1 ]
  [[ "$output" == *"restore-checkpoint.sh list"* ]]
  [ "$(cat a)" = 1 ]
  [ "$(cat b)" = 1 ]
  [ "$(bash "$CP" list | grep -c SAVIA-CHECKPOINT)" -eq 2 ]
}

@test "restore-checkpoint: registro ausente falla sin restaurar" {
  two_checkpoints
  mv "$SAVIA_CHECKPOINT_FILE" "$T/apartado"
  run bash "$CP" restore
  assert_nothing_restored
}

@test "restore-checkpoint: registro malformado falla sin restaurar ni borrarlo" {
  two_checkpoints
  echo '{' > "$SAVIA_CHECKPOINT_FILE"
  run bash "$CP" restore
  assert_nothing_restored
  [ "$(cat "$SAVIA_CHECKPOINT_FILE")" = '{' ]
}

@test "restore-checkpoint: registro sin stash_sha válido falla sin restaurar ni borrarlo" {
  two_checkpoints
  for json in '{"description":"dos"}' '{"stash_sha":""}' '{"stash_sha":"HEAD"}' '{"stash_sha":7}' '[]'; do
    echo "$json" > "$SAVIA_CHECKPOINT_FILE"
    run bash "$CP" restore
    assert_nothing_restored
    [ "$(cat "$SAVIA_CHECKPOINT_FILE")" = "$json" ]
  done
}

# ── spill-save.sh: carrera symlink entre comprobación y apertura ─────────────
@test "spill: directorio de sesión sustituido por symlink tras la comprobación no redirige la escritura" {
  mkdir -p "$T/bin" "$T/outside" "$T/spill"
  real_mkdir=$(command -v mkdir)
  cat > "$T/bin/mkdir" <<EOS
#!/usr/bin/env bash
"$real_mkdir" "\$@" || exit \$?
for a in "\$@"; do
  if [[ "\$a" == "$T/spill/"* ]]; then rmdir "\$a" && ln -s "$T/outside" "\$a"; fi
done
EOS
  chmod +x "$T/bin/mkdir"
  export PATH="$T/bin:$PATH" SPILL_ROOT="$T/spill"
  run bash -c 'echo payload | bash "$1" --session s1 --name x' _ "$REPO_ROOT/scripts/spill-save.sh"
  [ -z "$(ls -A "$T/outside")" ]
}

# Fallar cerrado es deliberado: si no se puede fijar 0700 en un directorio de sesión
# que ya existe, el volcado no escribe nada (antes el chmod era tolerante).
@test "spill: directorio de sesión previo con permisos abiertos queda en 0700" {
  mkdir -p "$T/spill/s2"; chmod 0755 "$T/spill/s2"
  export SPILL_ROOT="$T/spill"
  run bash -c 'echo payload | bash "$1" --session s2 --name x' _ "$REPO_ROOT/scripts/spill-save.sh"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$T/spill/s2")" = "700" ]
}

@test "spill: directorio de sesión ajeno (no se puede fijar 0700) falla cerrado sin escribir" {
  [ "$(id -u)" -ne 0 ] || skip "root puede cambiar permisos de cualquier directorio"
  [ "$(stat -c %u /tmp)" != "$(id -u)" ] || skip "/tmp es del usuario actual"
  before=$(stat -c %a /tmp)
  export SPILL_ROOT="/"
  run bash -c 'echo payload | bash "$1" --session tmp --name x' _ "$REPO_ROOT/scripts/spill-save.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no se pudo escribir"* ]]
  [ "$(stat -c %a /tmp)" = "$before" ]
  [ -z "$(find /tmp -maxdepth 1 -name '*-x' -user "$(id -un)" -newer "$BATS_TEST_FILENAME" 2>/dev/null)" ]
}

# ── Casos de la PR 1837 (tren b) ──

@test "hook config-snapshot: si el snapshot falla avisa por stderr que no hay respaldo y no bloquea" {
  mkdir -p "$T/ws/.claude"; echo '{}' > "$T/ws/.claude/settings.json"
  : > "$T/notadir"
  payload=$(printf '{"tool_input":{"file_path":"%s"}}' "$T/ws/.claude/settings.json")
  SAVIA_CONFIG_SNAPSHOT_DIR="$T/notadir/x" CLAUDE_PROJECT_DIR="$REPO_ROOT" \
    run bash -c 'printf "%s" "$1" | bash "$2" 2>&1 >/dev/null' _ "$payload" "$REPO_ROOT/.claude/hooks/config-snapshot-hook.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SIN RESPALDO"* ]]
}

@test "restore-checkpoint: sin SAVIA_CHECKPOINT_FILE los metadatos van al estado del usuario, no a un directorio compartido" {
  mkrepo
  unset SAVIA_CHECKPOINT_FILE
  export HOME="$T/home"; mkdir -p "$HOME"
  unset XDG_STATE_HOME
  export TMPDIR="$T/tmpdir"; mkdir -p "$TMPDIR"
  echo cp > a
  run bash "$CP" save desc
  [ "$status" -eq 0 ]
  [ -f "$HOME/.local/state/savia/checkpoint.json" ]
  [ -z "$(ls "$TMPDIR")" ]
}
