#!/usr/bin/env bats
# check-staged-sensitive.sh no puede aprobar un commit cuyo stage no ha podido leer.
# Todo ocurre en un repo temporal; los fallos se provocan con un shim en PATH o
# apartando el objeto del árbol de HEAD (repo dañado).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  CHECKER="$ROOT/scripts/check-staged-sensitive.sh"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/config"
  git -C "$R" init -q -b agent/t
  git -C "$R" config user.email t@example.com
  git -C "$R" config user.name t
  git -C "$R" config commit.gpgsign false
  git -C "$R" config core.hooksPath /dev/null
  cp "$ROOT/config/sensitive-paths.yaml" "$R/config/"
  git -C "$R" add -A
  git -C "$R" commit -q -m base
}

poner() { mkdir -p "$R/$(dirname "$1")"; echo x > "$R/$1"; git -C "$R" add -f "$1"; }

@test "stage sano con ruta ordinaria: pasa" {
  poner src/ok.py
  run bash "$CHECKER" "$R"
  [ "$status" -eq 0 ]
}

@test "git diff --cached falla: bloquea y dice que no pudo leer el stage" {
  poner src/ok.py
  SHIM="$BATS_TEST_TMPDIR/shim"; mkdir -p "$SHIM"
  REALGIT="$(command -v git)"
  cat > "$SHIM/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" = "--cached" ] && { echo "fatal: simulado" >&2; exit 128; }; done
exec "$REALGIT" "\$@"
SH
  chmod +x "$SHIM/git"
  PATH="$SHIM:$PATH" run bash "$CHECKER" "$R"
  [ "$status" -ne 0 ]
  [[ "$output" == *"git diff --cached falló"* ]]
}

@test "arbol de HEAD ilegible con ruta N4 en stage: bloquea" {
  poner data/relacion/pareja.md
  tree="$(git -C "$R" rev-parse 'HEAD^{tree}')"
  mv "$R/.git/objects/${tree:0:2}/${tree:2}" "$BATS_TEST_TMPDIR/arbol-apartado"
  run git -C "$R" diff --cached --name-only
  [ "$status" -ne 0 ]
  run bash "$CHECKER" "$R"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no se pudo leer el stage"* ]]
}

@test "sin fichero temporal: bloquea y lo dice" {
  poner src/ok.py
  SHIM="$BATS_TEST_TMPDIR/shim"; mkdir -p "$SHIM"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$SHIM/mktemp"
  chmod +x "$SHIM/mktemp"
  PATH="$SHIM:$PATH" run bash "$CHECKER" "$R"
  [ "$status" -ne 0 ]
  [[ "$output" == *"mktemp"* ]]
}
