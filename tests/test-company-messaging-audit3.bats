#!/usr/bin/env bats
# test-company-messaging-audit3.bats — arreglos de la auditoría externa 3 de
# mensajería cifrada y repo de empresa (hallazgos P1 1-5 y P2 8, 11, 12, 13, 15, 17).
# Todo ocurre contra un remoto bare local creado con mktemp: ningún remoto
# real, ninguna clave real. HOME se aísla por usuario sintético (alice, bob).

SCRIPT="scripts/savia-branch.sh"
CRYPTO="scripts/savia-crypto.sh"
MESSAGING="scripts/savia-messaging.sh"
PRIVACY="scripts/privacy-check-company.sh"
COMPANY="scripts/company-repo.sh"

setup_file() {
  export KEYS_CACHE="$BATS_FILE_TMPDIR/keys"
  local h
  for h in alice bob mallory; do
    mkdir -p "$KEYS_CACHE/$h"
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 \
      -out "$KEYS_CACHE/$h/private.pem" 2>/dev/null
    openssl rsa -in "$KEYS_CACHE/$h/private.pem" -pubout \
      -out "$KEYS_CACHE/$h/public.pem" 2>/dev/null
  done
}

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPDIR_TEST="$(mktemp -d)"
  export HOME="$TMPDIR_TEST/home"
  mkdir -p "$HOME"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.local
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.local
}

teardown() {
  [ -n "${TMPDIR_TEST:-}" ] && rm -rf "$TMPDIR_TEST"
}

company_repo() {
  REMOTE="$TMPDIR_TEST/remote.git"
  git init -q --bare -b main "$REMOTE"
  git clone -q "$REMOTE" "$TMPDIR_TEST/seed" 2>/dev/null
  mkdir -p "$TMPDIR_TEST/seed/pubkeys"
  cat > "$TMPDIR_TEST/seed/directory.md" <<'EOF'
# Team Directory — Synthetic Org

| Handle | Name | Role | Status |
|--------|------|------|--------|
| @alice | Alice | Admin | active |
| @bob | Bob | Member | active |
| @carol | Carol | Member | active |
EOF
  cp "$KEYS_CACHE/bob/public.pem" "$TMPDIR_TEST/seed/pubkeys/bob.pem"
  git -C "$TMPDIR_TEST/seed" add -A
  git -C "$TMPDIR_TEST/seed" commit -q -m init
  git -C "$TMPDIR_TEST/seed" push -q origin main
  local b
  for b in exchange user/alice user/bob; do
    bash "$REPO_ROOT/$SCRIPT" ensure-orphan "$TMPDIR_TEST/seed" "$b" >/dev/null 2>&1
  done
}

member() {
  local h="$1"
  git clone -q "$REMOTE" "$TMPDIR_TEST/clone-$h" 2>/dev/null
  git -C "$TMPDIR_TEST/clone-$h" fetch -q origin
  mkdir -p "$TMPDIR_TEST/home-$h/.pm-workspace/savia-keys"
  printf 'LOCAL_PATH=%s\nUSER_HANDLE=%s\n' "$TMPDIR_TEST/clone-$h" "$h" \
    > "$TMPDIR_TEST/home-$h/.pm-workspace/company-repo"
  if [ -d "$KEYS_CACHE/$h" ]; then
    cp "$KEYS_CACHE/$h/"*.pem "$TMPDIR_TEST/home-$h/.pm-workspace/savia-keys/"
  fi
}

as() {
  local h="$1"; shift
  HOME="$TMPDIR_TEST/home-$h" bash "$REPO_ROOT/$MESSAGING" "$@"
}

asb() {
  local h="$1" body="$2"; shift 2
  printf '%s' "$body" | as "$h" "$@"
}

remote_files() {
  git -C "$REMOTE" ls-tree -r --name-only "$1"
}

# ── P1-1: una opción de prioridad sin valor no se come --encrypt ─────

@test "P1-1 send: --priority sin valor seguido de --encrypt se rechaza y no escribe nada" {
  company_repo
  member alice
  run asb alice "cuerpo secreto" send bob "x" --priority --encrypt
  [ "$status" -ne 0 ]
  run remote_files exchange
  [[ "$output" != *pending/* ]]
}

@test "P1-1 send: --thread y --reply-to sin valor al final se rechazan" {
  company_repo
  member alice
  run asb alice "cuerpo" send bob "x" --thread
  [ "$status" -ne 0 ]
  run asb alice "cuerpo" send bob "x" --reply-to --encrypt
  [ "$status" -ne 0 ]
  run remote_files exchange
  [[ "$output" != *pending/* ]]
}

@test "P1-1 send: --priority high --encrypt sigue cifrando (caso válido)" {
  company_repo
  member alice
  run asb alice "texto confidencial" send bob "x" --priority high --encrypt
  [ "$status" -eq 0 ]
  local f
  f=$(remote_files exchange | grep '^pending/.*\.md$' | head -1)
  run git -C "$REMOTE" show "exchange:$f"
  [[ "$output" == *"encrypted: true"* ]]
  [[ "$output" != *"texto confidencial"* ]]
}

# ── P1-2: la revocación en el remoto manda sobre la copia local ──────

@test "P1-2 send --encrypt: clave retirada del remoto no se recupera de la rama local" {
  company_repo
  member alice
  git -C "$TMPDIR_TEST/seed" rm -q pubkeys/bob.pem
  git -C "$TMPDIR_TEST/seed" commit -q -m "revoca clave de bob"
  git -C "$TMPDIR_TEST/seed" push -q origin main
  # el main local de alice conserva la clave: solo origin/main se actualiza
  git -C "$TMPDIR_TEST/clone-alice" show main:pubkeys/bob.pem >/dev/null
  run asb alice "secreto" send bob "x" --encrypt
  [ "$status" -ne 0 ]
  run remote_files exchange
  [[ "$output" != *pending/* ]]
}

@test "P1-2 send: handle retirado del directorio remoto no se resuelve con la copia local" {
  company_repo
  member alice
  sed -i '/@bob/d' "$TMPDIR_TEST/seed/directory.md"
  git -C "$TMPDIR_TEST/seed" commit -qam "baja de bob"
  git -C "$TMPDIR_TEST/seed" push -q origin main
  run asb alice "hola" send bob "x"
  [ "$status" -ne 0 ]
  run remote_files exchange
  [[ "$output" != *pending/* ]]
}

# ── P1-3: escritura contenida, sin seguir enlaces simbólicos ─────────

@test "P1-3 branch write: un enlace simbólico en la rama no saca la escritura del worktree" {
  company_repo
  mkdir -p "$TMPDIR_TEST/fuera"
  git clone -q -b exchange "$REMOTE" "$TMPDIR_TEST/ex" 2>/dev/null
  ln -s "$TMPDIR_TEST/fuera" "$TMPDIR_TEST/ex/pending"
  git -C "$TMPDIR_TEST/ex" add pending
  git -C "$TMPDIR_TEST/ex" commit -q -m "enlace malicioso"
  git -C "$TMPDIR_TEST/ex" push -q origin exchange
  member alice
  run asb alice "cuerpo" send bob "x"
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$TMPDIR_TEST/fuera")" ]
}

@test "P1-3 branch write: ruta absoluta o con .. se rechaza" {
  company_repo
  member alice
  run bash "$REPO_ROOT/$SCRIPT" write "$TMPDIR_TEST/clone-alice" user/alice "../../escapa.md" "x"
  [ "$status" -ne 0 ]
  run bash "$REPO_ROOT/$SCRIPT" write "$TMPDIR_TEST/clone-alice" user/alice "$TMPDIR_TEST/abs.md" "x"
  [ "$status" -ne 0 ]
  [ ! -e "$TMPDIR_TEST/abs.md" ]
}

# ── P1-4: se publica exactamente lo analizado ────────────────────────

@test "P1-4 sync: un commit local pendiente con secreto fuera de inbox/documents bloquea el push" {
  company_repo
  member alice
  local hdr="-----BEGIN"
  git -C "$TMPDIR_TEST/clone-alice" branch user/alice origin/user/alice 2>/dev/null || true
  local wt="$TMPDIR_TEST/wt-alice"
  git -C "$TMPDIR_TEST/clone-alice" worktree add -q "$wt" user/alice
  mkdir -p "$wt/notas"
  printf '%s RSA PRIVATE KEY-----\n' "$hdr" > "$wt/notas/k.md"
  git -C "$wt" add notas/k.md
  git -C "$wt" commit -q -m "nota local"
  git -C "$TMPDIR_TEST/clone-alice" worktree remove --force "$wt"
  HOME="$TMPDIR_TEST/home-alice" run bash "$REPO_ROOT/$COMPANY" sync
  [ "$status" -ne 0 ]
  run remote_files user/alice
  [[ "$output" != *notas/k.md* ]]
}

@test "P1-6 sync: sin privacy-check-company.sh el gate falla cerrado y no se publica nada" {
  company_repo
  member alice
  local hdr="-----BEGIN"
  git -C "$TMPDIR_TEST/clone-alice" branch user/alice origin/user/alice 2>/dev/null || true
  local wt="$TMPDIR_TEST/wt-alice"
  git -C "$TMPDIR_TEST/clone-alice" worktree add -q "$wt" user/alice
  mkdir -p "$wt/notas"
  printf '%s RSA PRIVATE KEY-----\n' "$hdr" > "$wt/notas/k.md"
  git -C "$wt" add notas/k.md
  git -C "$wt" commit -q -m "nota local"
  git -C "$TMPDIR_TEST/clone-alice" worktree remove --force "$wt"
  cp -r "$REPO_ROOT/scripts" "$TMPDIR_TEST/scripts-sin-checker"
  rm -f "$TMPDIR_TEST/scripts-sin-checker/privacy-check-company.sh"
  HOME="$TMPDIR_TEST/home-alice" run bash "$TMPDIR_TEST/scripts-sin-checker/company-repo.sh" sync
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sync complete"* ]]
  run remote_files user/alice
  [[ "$output" != *notas/k.md* ]]
}

@test "P2-7 sync: sin savia-branch.sh la entrega de mensajes no se omite en silencio" {
  company_repo
  member alice
  cp -r "$REPO_ROOT/scripts" "$TMPDIR_TEST/scripts-sin-branch"
  rm -f "$TMPDIR_TEST/scripts-sin-branch/savia-branch.sh"
  HOME="$TMPDIR_TEST/home-alice" run bash "$TMPDIR_TEST/scripts-sin-branch/company-repo.sh" sync
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sync complete"* ]]
  [[ "$output" == *"savia-branch.sh"* ]]
}

# ── P1-5: un error del motor de detección no es «sin coincidencias» ──

@test "P1-5 privacy --stdin: grep que falla (rc 2) bloquea en vez de pasar" {
  mkdir -p "$TMPDIR_TEST/bin"
  printf '#!/bin/sh\nexit 2\n' > "$TMPDIR_TEST/bin/grep"
  chmod +x "$TMPDIR_TEST/bin/grep"
  PATH="$TMPDIR_TEST/bin:$PATH" run bash -c "printf 'texto limpio' | bash '$REPO_ROOT/$PRIVACY' --stdin"
  [ "$status" -ne 0 ]
}

@test "P1-5 privacy: texto limpio sigue pasando con grep sano" {
  run bash -c "printf 'texto limpio' | bash '$REPO_ROOT/$PRIVACY' --stdin"
  [ "$status" -eq 0 ]
}

@test "P1-5 privacy <repo> <handle>: grep que falla bloquea el escaneo de la rama" {
  company_repo
  member bob
  bash "$REPO_ROOT/$SCRIPT" write "$TMPDIR_TEST/clone-bob" user/bob "inbox/unread/ok.md" "nada sensible"
  mkdir -p "$TMPDIR_TEST/bin"
  printf '#!/bin/sh\nexit 2\n' > "$TMPDIR_TEST/bin/grep"
  chmod +x "$TMPDIR_TEST/bin/grep"
  PATH="$TMPDIR_TEST/bin:$PATH" run bash "$REPO_ROOT/$PRIVACY" "$TMPDIR_TEST/clone-bob" bob
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASSED"* ]]
}

# ── P2-8: el texto claro no se materializa en disco al cifrar ────────

@test "P2-8 crypto encrypt: ningún plain.txt existe cuando openssl cifra el cuerpo" {
  mkdir -p "$TMPDIR_TEST/bin"
  local real; real=$(command -v openssl)
  cat > "$TMPDIR_TEST/bin/openssl" <<EOF
#!/bin/bash
if [ "\$1" = enc ]; then
  for a in "\$@"; do
    case "\$a" in file:*) d=\$(dirname "\${a#file:}"); [ -e "\$d/plain.txt" ] && { echo "plain.txt en disco" >&2; exit 9; } ;; esac
  done
fi
exec "$real" "\$@"
EOF
  chmod +x "$TMPDIR_TEST/bin/openssl"
  run bash -c "printf 'cuerpo' | PATH='$TMPDIR_TEST/bin':\$PATH bash '$REPO_ROOT/$CRYPTO' encrypt '$KEYS_CACHE/bob/public.pem'"
  [ "$status" -eq 0 ]
  [[ "$output" == *":::"* ]]
  run bash -c "PATH='$TMPDIR_TEST/bin':\$PATH bash '$REPO_ROOT/$CRYPTO' encrypt '$KEYS_CACHE/bob/public.pem' 'cuerpo'"
  [ "$status" -eq 0 ]
}

# ── P2-11: frontmatter sin inyección y lector anclado ────────────────

@test "P2-11 portable_yaml_field: solo lee el campo al inicio de línea" {
  printf -- '---\nsubject: "ver priority: high"\npriority: "normal"\n---\n' > "$TMPDIR_TEST/m.md"
  run bash -c "source '$REPO_ROOT/scripts/savia-compat.sh'; portable_yaml_field priority '$TMPDIR_TEST/m.md'"
  [ "$output" = "normal" ]
}

@test "P2-11 send: un asunto con comillas o salto de línea no inyecta campos" {
  company_repo
  member alice
  run asb alice "cuerpo" send bob $'hola\npriority: "high"'
  [ "$status" -ne 0 ]
  run asb alice "cuerpo" send bob 'a", priority: "high'
  [ "$status" -eq 0 ]
  local f
  f=$(remote_files exchange | grep '^pending/.*\.md$' | head -1)
  run git -C "$REMOTE" show "exchange:$f"
  [ "$(printf '%s\n' "$output" | grep -c '^priority:')" -eq 1 ]
  [[ "$output" == *'priority: "normal"'* ]]
}

# ── P2-12: un pendiente inválido no corta la entrega de los demás ────

@test "P2-12 fetch-messages: un pendiente sin to: no impide entregar el siguiente" {
  company_repo
  member bob
  git clone -q -b exchange "$REMOTE" "$TMPDIR_TEST/ex" 2>/dev/null
  mkdir -p "$TMPDIR_TEST/ex/pending"
  printf -- '---\nid: "a"\n---\nsin destinatario\n' > "$TMPDIR_TEST/ex/pending/0-roto.md"
  printf -- '---\nid: "b"\nto: "@bob"\n---\nvalido\n' > "$TMPDIR_TEST/ex/pending/1-ok.md"
  git -C "$TMPDIR_TEST/ex" add -A
  git -C "$TMPDIR_TEST/ex" commit -q -m pendientes
  git -C "$TMPDIR_TEST/ex" push -q origin exchange
  run bash "$REPO_ROOT/$SCRIPT" fetch-messages "$TMPDIR_TEST/clone-bob" bob
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
  run remote_files user/bob
  [[ "$output" == *"inbox/unread/1-ok.md"* ]]
}

# ── P2-13: sync no declara éxito si algo falló ───────────────────────

@test "P2-13 sync: push rechazado por el remoto termina con error y sin 'Sync complete'" {
  company_repo
  member alice
  git -C "$TMPDIR_TEST/clone-alice" branch user/alice origin/user/alice 2>/dev/null || true
  local wt="$TMPDIR_TEST/wt-alice"
  git -C "$TMPDIR_TEST/clone-alice" worktree add -q "$wt" user/alice
  echo "nota" > "$wt/n.md"
  git -C "$wt" add n.md
  git -C "$wt" commit -q -m "nota"
  git -C "$TMPDIR_TEST/clone-alice" worktree remove --force "$wt"
  printf '#!/bin/sh\nexit 1\n' > "$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  HOME="$TMPDIR_TEST/home-alice" run bash "$REPO_ROOT/$COMPANY" sync
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sync complete"* ]]
}

@test "P2-13 sync: remoto inaccesible termina con error" {
  company_repo
  member alice
  git -C "$TMPDIR_TEST/clone-alice" remote set-url origin "$TMPDIR_TEST/no-existe.git"
  HOME="$TMPDIR_TEST/home-alice" run bash "$REPO_ROOT/$COMPANY" sync
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sync complete"* ]]
}

# ── P2-15: se marca leído solo tras descifrar ────────────────────────

@test "P2-15 read: un mensaje cifrado que no se puede descifrar sigue sin leer" {
  company_repo
  member alice
  member bob
  # cifrado para mallory: bob no puede abrirlo
  run asb alice "para mallory" send bob "x"
  [ "$status" -eq 0 ]
  local f id pkg
  f=$(remote_files exchange | grep '^pending/.*\.md$' | head -1)
  id=$(basename "$f" .md)
  pkg=$(printf 'para mallory' | bash "$REPO_ROOT/$CRYPTO" encrypt "$KEYS_CACHE/mallory/public.pem")
  git clone -q -b exchange "$REMOTE" "$TMPDIR_TEST/ex" 2>/dev/null
  printf -- '---\nid: "%s"\nfrom: "@alice"\nto: "@bob"\nsubject: "x"\nencrypted: true\n---\n\n%s\n' "$id" "$pkg" > "$TMPDIR_TEST/ex/$f"
  git -C "$TMPDIR_TEST/ex" commit -qam "cifrado ajeno"
  git -C "$TMPDIR_TEST/ex" push -q origin exchange
  run as bob inbox
  [ "$status" -eq 0 ]
  run as bob read "$id"
  [ "$status" -ne 0 ]
  run remote_files user/bob
  [[ "$output" == *"inbox/unread/$id.md"* ]]
  [[ "$output" != *"inbox/read/$id.md"* ]]
}

# ── P2-17: el par de claves se sustituye de forma transaccional ──────

@test "P2-17 keygen --force: si falla a mitad, el par anterior queda intacto" {
  mkdir -p "$HOME/.pm-workspace/savia-keys"
  cp "$KEYS_CACHE/alice/"*.pem "$HOME/.pm-workspace/savia-keys/"
  mkdir -p "$TMPDIR_TEST/bin"
  local real; real=$(command -v openssl)
  printf '#!/bin/bash\n[ "$1" = rsa ] && exit 1\nexec "%s" "$@"\n' "$real" > "$TMPDIR_TEST/bin/openssl"
  chmod +x "$TMPDIR_TEST/bin/openssl"
  PATH="$TMPDIR_TEST/bin:$PATH" run bash "$REPO_ROOT/$CRYPTO" keygen --force
  [ "$status" -ne 0 ]
  cmp "$KEYS_CACHE/alice/private.pem" "$HOME/.pm-workspace/savia-keys/private.pem"
  cmp "$KEYS_CACHE/alice/public.pem" "$HOME/.pm-workspace/savia-keys/public.pem"
}
