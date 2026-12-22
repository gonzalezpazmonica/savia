#!/usr/bin/env bats
# vault-restore (scripts/vault-ops.sh do_restore): validar y preparar el
# reemplazo ANTES de sustituir perfil e instincts. Si falla, el original queda.
# Hallazgo P1 de la auditoría externa sobre main bc04e00.

setup() {
  REPO="$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d -t vrestore.XXXXXX)"
  WS="$T/ws"
  mkdir -p "$WS/scripts" "$WS/.claude/profiles/users/alice" "$WS/.claude/instincts"
  cp "$REPO/scripts/vault.sh" "$REPO/scripts/vault-ops.sh" "$WS/scripts/"
  mkdir -p "$WS/scripts/lib"
  cp "$REPO/scripts/lib/path-contain.sh" "$REPO/scripts/lib/safe_rmtree.py" "$WS/scripts/lib/"
  printf 'active_slug: alice\n' > "$WS/.claude/profiles/active-user.md"
  echo "perfil-local" > "$WS/.claude/profiles/users/alice/profile.md"
  echo "instinto-local" > "$WS/.claude/instincts/i.md"
  export VAULT_PATH="$T/vault"
  export HOME="$T/home"; mkdir -p "$HOME"
}

teardown() { [[ -n "${T:-}" ]] && rm -rf "$T"; }

# remoto git local; $1 = "completo" | "sin-instincts"
make_remote() {
  local r="$T/remote"
  mkdir -p "$r/profile"
  echo "perfil-remoto" > "$r/profile/profile.md"
  if [[ "$1" == "completo" ]]; then mkdir -p "$r/instincts"; echo "i-remoto" > "$r/instincts/i.md"; fi
  git -C "$r" init -q
  git -C "$r" config user.email t@local
  git -C "$r" config user.name t
  git -C "$r" add -A
  git -C "$r" commit -qm seed
  echo "$r"
}

@test "restore con remoto sin instincts/ deja perfil e instincts locales intactos" {
  r="$(make_remote sin-instincts)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ -f "$WS/.claude/profiles/users/alice/profile.md" ]
  [ ! -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -L "$WS/.claude/instincts" ]
}

@test "restore con ln fallando deja los originales intactos" {
  r="$(make_remote completo)"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/ln"; chmod +x "$T/bin/ln"
  PATH="$T/bin:$PATH" run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ "$(cat "$WS/.claude/profiles/users/alice/profile.md")" = "perfil-local" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
}

@test "restore correcto enlaza y conserva copia de lo sustituido" {
  r="$(make_remote completo)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -eq 0 ]
  [ -L "$WS/.claude/instincts" ]
  [ -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "i-remoto" ]
  # Copias FUERA del repo (junto al vault): nunca dentro de $WS (riesgo N3 si alguien sube todo el arbol).
  run bash -c "cat $VAULT_PATH.restore-bak.*/instincts/i.md"
  [ "$output" = "instinto-local" ]
  run bash -c "cat $VAULT_PATH.restore-bak.*/profile/profile.md"
  [ "$output" = "perfil-local" ]
  [ -z "$(find "$WS" -name '*.restore-bak.*' -print -quit)" ]
}

@test "restore con remoto sin instincts/ no deja el clon bloqueando el reintento" {
  r="$(make_remote sin-instincts)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ ! -e "$VAULT_PATH" ]
  rm -rf "$r"; r="$(make_remote completo)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -eq 0 ]
}

# ln falso: la primera llamada funciona (enlace real), las siguientes fallan.
fake_ln_second_fails() {
  mkdir -p "$T/bin"
  local real; real="$(command -v ln)"
  cat > "$T/bin/ln" <<EOF
#!/bin/sh
n=\$(cat "$T/ln-count" 2>/dev/null || echo 0)
echo \$((n+1)) > "$T/ln-count"
[ "\$n" -eq 0 ] && exec "$real" "\$@"
exit 1
EOF
  chmod +x "$T/bin/ln"
}

@test "fallo parcial (instincts) deshace tambien el perfil ya enlazado" {
  r="$(make_remote completo)"
  fake_ln_second_fails
  PATH="$T/bin:$PATH" run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ ! -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/profiles/users/alice/profile.md")" = "perfil-local" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -e "$VAULT_PATH" ]
}

@test "un enlace previo en destino no se borra si el nuevo enlace falla" {
  r="$(make_remote completo)"
  mkdir -p "$T/previo"; echo previo > "$T/previo/x.md"
  mv "$WS/.claude/instincts" "$T/instincts-orig"
  ln -s "$T/previo" "$WS/.claude/instincts"
  fake_ln_second_fails
  PATH="$T/bin:$PATH" run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ -L "$WS/.claude/instincts" ]
  [ "$(readlink "$WS/.claude/instincts")" = "$T/previo" ]
}

# remoto cuyo $1 (profile|instincts) es un symlink a un directorio externo
make_remote_symlink() {
  local r="$T/remote" ext="$T/externo"
  mkdir -p "$ext"; echo secreto > "$ext/x.md"
  mkdir -p "$r"
  if [[ "$1" == "profile" ]]; then
    ln -s "$ext" "$r/profile"; mkdir -p "$r/instincts"; echo i > "$r/instincts/i.md"
  else
    mkdir -p "$r/profile"; echo p > "$r/profile/profile.md"; ln -s "$ext" "$r/instincts"
  fi
  git -C "$r" init -q
  git -C "$r" config user.email t@local
  git -C "$r" config user.name t
  git -C "$r" add -A
  git -C "$r" commit -qm seed
  echo "$r"
}

@test "remoto con profile/ symlink se rechaza y deja el local intacto" {
  r="$(make_remote_symlink profile)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ ! -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/profiles/users/alice/profile.md")" = "perfil-local" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -e "$VAULT_PATH" ]
}

@test "restore: si falla apartar un enlace existente, el enlace original sobrevive" {
  r="$(make_remote completo)"
  mkdir -p "$T/externo"; echo "ext" > "$T/externo/i.md"
  mv "$WS/.claude/instincts/i.md" "$T/externo/old.md"; rmdir "$WS/.claude/instincts"
  ln -s "$T/externo" "$WS/.claude/instincts"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nfor a; do last="$a"; done\ncase "$last" in *restore-bak*/instincts) exit 1;; esac\nexec /bin/mv "$@"\n' > "$T/bin/mv"; chmod +x "$T/bin/mv"
  PATH="$T/bin:$PATH" run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ -L "$WS/.claude/instincts" ]
  [ "$(readlink "$WS/.claude/instincts")" = "$T/externo" ]
}

@test "remoto con instincts/ symlink se rechaza y deja el local intacto" {
  r="$(make_remote_symlink instincts)"
  run bash -c "printf 'si\\n' | bash \"$WS/scripts/vault.sh\" restore \"$r\""
  [ "$status" -ne 0 ]
  [ ! -L "$WS/.claude/instincts" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -e "$VAULT_PATH" ]
}

# remoto con profile/ e instincts/ directorios normales; $1 (profile|instincts)
# lleva dentro un symlink a un fichero externo
make_remote_inner_symlink() {
  local r="$T/remote" ext="$T/externo"
  mkdir -p "$ext" "$r/profile" "$r/instincts"
  echo secreto > "$ext/prefs.md"
  echo p > "$r/profile/profile.md"; echo i > "$r/instincts/i.md"
  ln -s "$ext/prefs.md" "$r/$1/prefs.md"
  git -C "$r" init -q
  git -C "$r" config user.email t@local
  git -C "$r" config user.name t
  git -C "$r" add -A
  git -C "$r" commit -qm seed
  echo "$r"
}

@test "remoto con symlink dentro de profile/ se rechaza y no mueve nada" {
  r="$(make_remote_inner_symlink profile)"
  run bash "$WS/scripts/vault.sh" restore "$r"
  [ "$status" -ne 0 ]
  [ ! -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/profiles/users/alice/profile.md")" = "perfil-local" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -e "$VAULT_PATH" ]
}

@test "remoto con symlink dentro de instincts/ se rechaza y no mueve nada" {
  r="$(make_remote_inner_symlink instincts)"
  run bash "$WS/scripts/vault.sh" restore "$r"
  [ "$status" -ne 0 ]
  [ ! -L "$WS/.claude/instincts" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -e "$VAULT_PATH" ]
}
