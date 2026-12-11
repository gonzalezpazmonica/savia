#!/usr/bin/env bats
# Seguridad de company-repo: inyección por ROLE, symlinks y gate de privacidad.
# Todo en un directorio temporal; sin red ni ~/.savia.

REPO_ROOT="$BATS_TEST_DIRNAME/../.."
CR="$REPO_ROOT/scripts/company-repo.sh"
TPL="$REPO_ROOT/scripts/company-repo-templates.sh"
BR="$REPO_ROOT/scripts/savia-branch.sh"
PRIV="$REPO_ROOT/scripts/privacy-check-company.sh"

setup() {
  T=$(mktemp -d)
  export ORIG_HOME="$HOME"
  export HOME="$T/home"
  mkdir -p "$HOME/.pm-workspace" "$T/outside"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  # IP privada armada en runtime para no dejar el literal en el repo
  PRIVIP="10.9.8.""7"
}

teardown() {
  export HOME="$ORIG_HOME"
  rm -rf "$T"
}

# bare con un commit en main; $1 = nombre, el resto lo rellena el test
mk_source() {
  git init -q --bare "$T/$1.git"
  git clone -q "$T/$1.git" "$T/$1-seed" 2>/dev/null
  git -C "$T/$1-seed" checkout -q -b main
}
push_source() {
  git -C "$T/$1-seed" add -A
  git -C "$T/$1-seed" commit -q -m seed
  git -C "$T/$1-seed" push -q origin main
  git -C "$T/$1.git" symbolic-ref HEAD refs/heads/main
}

# ── P1 ROLE ──

@test "connect: un role con salto de línea y orden e de sed no se ejecuta" {
  mk_source r; echo x > "$T/r-seed/f"; push_source r
  printf 'ROLE=old\n' > "$HOME/.pm-workspace/company-repo"
  run bash "$CR" connect "$T/r.git" bob "Bob" $'x|\ne touch '"$T/pwned"$'\ns|a|b'
  [ ! -e "$T/pwned" ]
  [ "$status" -ne 0 ]
}

@test "connect: un role fuera de la lista permitida se rechaza sin tocar la config" {
  mk_source r; echo x > "$T/r-seed/f"; push_source r
  run bash "$CR" connect "$T/r.git" bob "Bob" "Root;rm"
  [ "$status" -ne 0 ]
  [ ! -d "$HOME/.pm-workspace/company-savia" ]
}

@test "connect: role válido (Member) sigue funcionando y se guarda" {
  mk_source r; echo x > "$T/r-seed/f"; push_source r
  run bash "$CR" connect "$T/r.git" bob "Bob" Member
  [ "$status" -eq 0 ]
  grep -qx 'ROLE=Member' "$HOME/.pm-workspace/company-repo"
}

@test "write_config: un valor con barra, & y | se guarda literal" {
  mk_source r; echo x > "$T/r-seed/f"; push_source r
  printf 'REPO_URL=old\n' > "$HOME/.pm-workspace/company-repo"
  run bash "$CR" connect "$T/r.git" bob 'A&B|C\D' Member
  [ "$status" -eq 0 ]
  grep -qxF "REPO_URL=$T/r.git" "$HOME/.pm-workspace/company-repo"
}

# ── P1 symlinks ──

@test "create: README.md symlink en el repo clonado no escribe fuera del checkout" {
  mk_source s; echo orig > "$T/outside/target"
  ln -s "$T/outside/target" "$T/s-seed/README.md"; push_source s
  run bash "$CR" create "$T/s.git" Org admin
  [ "$(cat "$T/outside/target")" = "orig" ]
  [ "$status" -ne 0 ]
}

@test "create: directorio company/ symlink hacia fuera no escribe fuera" {
  mk_source s; ln -s "$T/outside" "$T/s-seed/company"; push_source s
  run bash "$CR" create "$T/s.git" Org admin
  [ ! -e "$T/outside/identity.md" ]
  [ "$status" -ne 0 ]
}

@test "savia-branch write: fichero symlink en la rama no escribe fuera" {
  git init -q "$T/w"; git -C "$T/w" checkout -q -b main
  echo orig > "$T/outside/target"
  git -C "$T/w" checkout -q --orphan user/a
  ln -s "$T/outside/target" "$T/w/profile.md"
  git -C "$T/w" add -A; git -C "$T/w" commit -q -m s; git -C "$T/w" checkout -q -b other
  run bash "$BR" write "$T/w" user/a profile.md "pwned"
  [ "$(cat "$T/outside/target")" = "orig" ]
  [ "$status" -ne 0 ]
}

@test "savia-branch write: directorio symlink en la rama no escribe fuera" {
  git init -q "$T/w"
  git -C "$T/w" checkout -q --orphan user/a
  ln -s "$T/outside" "$T/w/documents"
  git -C "$T/w" add -A; git -C "$T/w" commit -q -m s; git -C "$T/w" checkout -q --orphan other
  run bash "$BR" write "$T/w" user/a documents/x.md "pwned"
  [ ! -e "$T/outside/x.md" ]
  [ "$status" -ne 0 ]
}

@test "savia-branch write: ruta con .. se rechaza" {
  git init -q "$T/w"
  git -C "$T/w" checkout -q --orphan user/a
  echo a > "$T/w/a"; git -C "$T/w" add -A; git -C "$T/w" commit -q -m s
  git -C "$T/w" checkout -q --orphan other
  run bash "$BR" write "$T/w" user/a "../../escape.md" "pwned"
  [ "$status" -ne 0 ]
  [ ! -e "$T/escape.md" ]
}

# ── P1 gate de privacidad ──

mk_connected() {
  # clone con rama local user/bob y remota limpia; config apuntando al clone
  mk_source p; echo x > "$T/p-seed/f"; push_source p
  bash "$CR" connect "$T/p.git" bob Bob Member >/dev/null 2>&1
  CL="$HOME/.pm-workspace/company-savia"
}

@test "privacy: contenido sensible en private/ bloquea" {
  mk_connected
  bash "$BR" write "$CL" user/bob private/n.md "ip $PRIVIP" >/dev/null 2>&1
  run bash "$PRIV" "$CL" bob
  [ "$status" -ne 0 ]
}

@test "privacy: contenido sensible en outbox, flow e inbox/read bloquea" {
  mk_connected
  for p in outbox/a.md flow/assigned/a.md inbox/read/a.md; do
    bash "$BR" write "$CL" user/bob "$p" "ip $PRIVIP" >/dev/null 2>&1
    run bash "$PRIV" "$CL" bob
    [ "$status" -ne 0 ]
    git -C "$CL" push -q -f origin user/bob 2>/dev/null || true
    bash "$BR" write "$CL" user/bob "$p" "limpio" >/dev/null 2>&1
  done
}

@test "privacy: rama local adelantada con contenido sensible bloquea aunque origin esté limpia" {
  mk_connected
  git -C "$CL" fetch -q origin
  # commit local en user/bob sin publicar
  wt="$T/wt"; git -C "$CL" worktree add -q "$wt" user/bob
  echo "ip $PRIVIP" > "$wt/documents/d.md"; git -C "$wt" add -A; git -C "$wt" commit -q -m local
  git -C "$CL" worktree remove --force "$wt"
  run bash "$PRIV" "$CL" bob
  [ "$status" -ne 0 ]
}

@test "sync: no publica una rama local con contenido sensible" {
  mk_connected
  wt="$T/wt"; git -C "$CL" worktree add -q "$wt" user/bob
  echo "ip $PRIVIP" > "$wt/documents/d.md"; git -C "$wt" add -A; git -C "$wt" commit -q -m local
  git -C "$CL" worktree remove --force "$wt"
  run bash "$CR" sync
  [ "$status" -ne 0 ]
  ! git -C "$T/p.git" show user/bob:documents/d.md >/dev/null 2>&1
}

@test "privacy: sin la rama (ni local ni remota) falla cerrado" {
  mk_connected
  run bash "$PRIV" "$CL" nobody
  [ "$status" -ne 0 ]
}

@test "privacy: rama limpia pasa" {
  mk_connected
  run bash "$PRIV" "$CL" bob
  [ "$status" -eq 0 ]
}

@test "sync: rama limpia se publica" {
  mk_connected
  bash "$BR" write "$CL" user/bob documents/ok.md "hola" >/dev/null 2>&1
  run bash "$CR" sync
  [ "$status" -eq 0 ]
  git -C "$T/p.git" show user/bob:documents/ok.md >/dev/null
}
