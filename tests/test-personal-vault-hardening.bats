#!/usr/bin/env bats
# tests/test-personal-vault-hardening.bats — auditoría externa aud2 personal-vault
# scripts/vault.sh + vault-ops.sh (N3) y savia-travel.sh sync.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export HOME="$T/home" VAULT_PATH="$T/vault"
  export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --file "$GIT_CONFIG_GLOBAL" user.email t@t.t
  git config --file "$GIT_CONFIG_GLOBAL" user.name t
  git config --file "$GIT_CONFIG_GLOBAL" protocol.file.allow always
  mkdir -p "$HOME" "$T/ws/scripts" "$T/ws/.claude/profiles/users" "$T/ws/.claude/instincts"
  cp "$REPO/scripts/vault.sh" "$REPO/scripts/vault-ops.sh" "$T/ws/scripts/"
  VS="$T/ws/scripts/vault.sh"
}

teardown() { [[ -n "${T:-}" && -d "$T" ]] && rm -r "$T"; return 0; }

mkvault() { git init -q -b main "$VAULT_PATH"; echo a > "$VAULT_PATH/a.txt"; }

@test "sync rechaza un remote no aprobado y no empuja" {
  mkvault
  git init -q --bare "$T/remote.git"
  git -C "$VAULT_PATH" remote add origin "$T/remote.git"
  run bash "$VS" sync
  [ "$status" -ne 0 ]
  [ -z "$(git -C "$T/remote.git" branch --list)" ]
}

@test "sync empuja a un remote aprobado" {
  mkvault
  git init -q --bare "$T/remote.git"
  git -C "$VAULT_PATH" remote add origin "$T/remote.git"
  VAULT_APPROVED_REMOTE="$T/remote.git" run bash "$VS" sync
  [ "$status" -eq 0 ]
  [ -n "$(git -C "$T/remote.git" branch --list)" ]
}

@test "init rechaza perfil enlazado fuera del arbol" {
  mkdir -p "$T/ext"; echo CANARY > "$T/ext/secret.md"
  ln -s "$T/ext" "$T/ws/.claude/profiles/users/bob"
  echo "active_slug: bob" > "$T/ws/.claude/profiles/active-user.md"
  run bash "$VS" init
  ! grep -rq CANARY "$VAULT_PATH"
}

@test "init no copia registry.json enlazado" {
  echo CANARY > "$T/ext.json"
  ln -s "$T/ext.json" "$T/ws/.claude/instincts/registry.json"
  run bash "$VS" init
  ! grep -rq CANARY "$VAULT_PATH"
}

@test "init con active_slug traversal no copia ni borra el directorio ajeno" {
  mkdir -p "$T/victim"; echo CANARY > "$T/victim/v.md"
  echo "active_slug: ../../../../victim" > "$T/ws/.claude/profiles/active-user.md"
  run bash "$VS" init
  [ -f "$T/victim/v.md" ]
  ! grep -rq CANARY "$VAULT_PATH"
}

@test "restore con active_slug traversal no borra el directorio ajeno" {
  mkdir -p "$T/victim"; echo CANARY > "$T/victim/v.md"
  git init -q -b main "$T/src"; mkdir "$T/src/profile" "$T/src/instincts"
  echo x > "$T/src/profile/x"; echo x > "$T/src/instincts/x"
  git -C "$T/src" add -A; git -C "$T/src" commit -qm i
  echo "active_slug: ../../../../victim" > "$T/ws/.claude/profiles/active-user.md"
  run bash "$VS" restore "$T/src"
  [ -f "$T/victim/v.md" ]
}

@test "export devuelve error y no deja salida si openssl falla" {
  mkvault; mkdir -p "$T/bin"
  printf '#!/bin/sh\ncat >/dev/null\nexit 9\n' > "$T/bin/openssl"; chmod +x "$T/bin/openssl"
  PATH="$T/bin:$PATH" run bash "$VS" export "$T/out.enc" <<< "pw"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Exported"* ]]
  [ ! -e "$T/out.enc" ]
}

@test "export no pasa la passphrase por argv" {
  mkvault; mkdir -p "$T/bin"
  cat > "$T/bin/openssl" <<'SH'
#!/bin/sh
echo "$@" > "$ARGV_LOG"
cat > /dev/null
: > "$OUT"
SH
  chmod +x "$T/bin/openssl"
  ARGV_LOG="$T/argv" OUT="$T/out.enc" PATH="$T/bin:$PATH" run bash "$VS" export "$T/out.enc" <<< "s3cretpw"
  [ -f "$T/argv" ]
  ! grep -q s3cretpw "$T/argv"
}

@test "sync falla si git commit falla y no informa Committed" {
  mkvault
  git -C "$VAULT_PATH" add -A; git -C "$VAULT_PATH" commit -qm base
  echo b > "$VAULT_PATH/b.txt"
  printf '#!/bin/sh\nexit 1\n' > "$VAULT_PATH/.git/hooks/pre-commit"; chmod +x "$VAULT_PATH/.git/hooks/pre-commit"
  run bash "$VS" sync
  [ "$status" -ne 0 ]
  [[ "$output" != *"Committed"* ]]
  [ ! -s "$VAULT_PATH/history/sync-log.jsonl" ]
}

@test "travel sync no escribe el vault en claro en /tmp" {
  mkvault
  mkdir -p "$T/bin" "$T/usb"
  printf '#!/bin/sh\nout=""\nwhile [ $# -gt 0 ]; do [ "$1" = -out ] && out="$2"; shift; done\ncat >/dev/null 2>&1 </dev/null\n[ -n "$out" ] && : > "$out"\nexit 0\n' > "$T/bin/openssl"; chmod +x "$T/bin/openssl"
  # tar falso que registra si se le pide escribir un fichero en /tmp
  cat > "$T/bin/tar" <<'SH'
#!/bin/sh
for a in "$@"; do case "$a" in /tmp/savia-vault*) echo "$a" >> "$TARLOG";; esac; done
exec /usr/bin/tar "$@"
SH
  chmod +x "$T/bin/tar"
  # ROOT_DIR sintético: travel_pack empaqueta $T/ws, no el checkout real.
  cp "$REPO/scripts/savia-travel.sh" "$T/ws/scripts/"
  local pre=0; [ -e /tmp/savia-vault.tar.gz ] && pre=1
  TARLOG="$T/tarlog" PATH="$T/bin:$PATH" run bash "$T/ws/scripts/savia-travel.sh" sync "$T/usb" pw
  [ ! -e "$T/tarlog" ]
  # el estado global de /tmp previo al test no cuenta como fallo
  [ "$pre" -eq 1 ] || [ ! -e /tmp/savia-vault.tar.gz ]
}

@test "sync rechaza si pushurl apunta a un destino no aprobado" {
  mkvault
  git init -q --bare "$T/ok.git"; git init -q --bare "$T/public.git"
  git -C "$VAULT_PATH" remote add origin "$T/ok.git"
  git -C "$VAULT_PATH" remote set-url --push origin "$T/public.git"
  VAULT_APPROVED_REMOTE="$T/ok.git" run bash "$VS" sync
  [ "$status" -ne 0 ]
  [ -z "$(git -C "$T/public.git" branch --list)" ]
  [ -z "$(git -C "$T/ok.git" branch --list)" ]
}

@test "sync rechaza si pushInsteadOf reescribe el destino aprobado" {
  mkvault
  git init -q --bare "$T/ok.git"; git init -q --bare "$T/public2.git"
  git -C "$VAULT_PATH" remote add origin "$T/ok.git"
  printf '[url "%s"]\n\tpushInsteadOf = %s\n' "$T/public2.git" "$T/ok.git" >> "$VAULT_PATH/.git/config"
  VAULT_APPROVED_REMOTE="$T/ok.git" run bash "$VS" sync
  [ "$status" -ne 0 ]
  [ -z "$(git -C "$T/public2.git" branch --list)" ]
}

@test "init no borra el perfil de origen si la copia falla" {
  mkdir -p "$T/ws/.claude/profiles/users/ana"
  echo keep > "$T/ws/.claude/profiles/users/ana/identity.md"
  chmod 000 "$T/ws/.claude/profiles/users/ana/identity.md"
  echo "active_slug: ana" > "$T/ws/.claude/profiles/active-user.md"
  run bash "$VS" init
  chmod 644 "$T/ws/.claude/profiles/users/ana/identity.md"
  [ ! -L "$T/ws/.claude/profiles/users/ana" ]
  [ -f "$T/ws/.claude/profiles/users/ana/identity.md" ]
}

# ── Codex fusion49 P2: el escaneo de enlaces es fail-closed ─────────────────

@test "tree_has_no_links falla si find falla sin imprimir enlaces" {
  mkdir -p "$T/src" "$T/bin"
  echo x > "$T/src/f"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/find"
  chmod +x "$T/bin/find"
  run bash -c 'WORKSPACE_ROOT="$1"; . "$2"; PATH="$3:$PATH"; tree_has_no_links "$4"' _ "$T/ws" "$REPO/scripts/vault-ops.sh" "$T/bin" "$T/src"
  [ "$status" -ne 0 ]
}

@test "tree_has_no_links acepta un árbol sin enlaces y rechaza uno con enlace" {
  mkdir -p "$T/src" "$T/src2"
  echo x > "$T/src/f"; echo y > "$T/src2/f"; ln -s f "$T/src2/l"
  run bash -c '. "$1"; tree_has_no_links "$2"' _ "$REPO/scripts/vault-ops.sh" "$T/src"
  [ "$status" -eq 0 ]
  run bash -c '. "$1"; tree_has_no_links "$2"' _ "$REPO/scripts/vault-ops.sh" "$T/src2"
  [ "$status" -ne 0 ]
}
