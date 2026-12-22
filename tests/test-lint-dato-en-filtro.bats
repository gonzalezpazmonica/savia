#!/usr/bin/env bats
# Ref: lecciones de seguridad de la semana, L4 (sed/awk/jq con el dato en el programa),
# L5 (JSON montado con printf/echo y comillas) y L8 (el detector cuenta lo que analiza).
# Lint: scripts/lint-dato-en-filtro.sh · lista base: scripts/lint-dato-en-filtro.baseline

LINT="$BATS_TEST_DIRNAME/../scripts/lint-dato-en-filtro.sh"
REPO="$BATS_TEST_DIRNAME/.."

setup() {
  T="$BATS_TEST_TMPDIR/root"
  mkdir -p "$T/scripts" "$T/.claude/hooks" "$T/projects/p/scripts"
  : > "$T/base"
}

# Escribe un script de shell con una sola línea de cuerpo, leída sin interpretar.
mk() { # mk <ruta relativa>  (cuerpo por stdin)
  { printf '#!/usr/bin/env bash\n'; cat; } > "$T/$1"
}

run_lint() { run bash "$LINT" --root "$T" --baseline "$T/base" "$@"; }

# ── positivos por clase ──────────────────────────────────────────────
@test "L4 sed: dato interpolado en s/…/ marca y sale 1" {
  mk scripts/a.sh <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L4-sed:"* ]]
}

@test "L4 sed: separador | o # también marca" {
  mk scripts/a.sh <<'EOF'
sed -e "s|x|${VAL}|g" f
sed "s#a#$b#" f
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L4-sed:"* ]]
  [[ "$output" == *"scripts/a.sh:3:L4-sed:"* ]]
}

@test "L4 awk: dato en el programa marca" {
  mk .claude/hooks/h.sh <<'EOF'
awk "/^$TAG/ {print}" f
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/h.sh:2:L4-awk:"* ]]
}

@test "L4 jq: dato en el filtro marca (comillas escapadas incluidas)" {
  mk projects/p/scripts/j.sh <<'EOF'
jq ".x = \"$v\"" f
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/p/scripts/j.sh:2:L4-jq:"* ]]
}

@test "L4 jq: con opciones delante también marca" {
  mk scripts/j.sh <<'EOF'
jq -r ".items[] | select(.id == $ID)" f
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/j.sh:2:L4-jq:"* ]]
}

@test "L5 printf: JSON con %s marca" {
  mk scripts/p.sh <<'EOF'
printf '{"verdict":"%s","reviewer":"%s"}\n' "$v" "$r"
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/p.sh:2:L5-printf:"* ]]
}

@test "L5 echo: JSON con \$ marca" {
  mk scripts/e.sh <<'EOF'
echo "{\"branch\":\"$BRANCH\"}"
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/e.sh:2:L5-echo:"* ]]
}

# ── negativos por clase ──────────────────────────────────────────────
@test "negativos: formas correctas y literales no marcan" {
  mk scripts/ok.sh <<'EOF'
sed -i 's/^a$/b/' f
sed "s/x$/y/" f
sed -n "${start},${end}p" f
awk -v t="$TAG" '$0 ~ t {print}' f
awk "/^x$/" f
jq --arg v "$x" '.x = $v' f
jq "\$ENV.HOME" f
jq -n --arg v "$x" '{v:$v}'
printf '%s\n' "$x"
printf '{"ok":true}\n'
echo '{"ok":true}'
# sed -i "s/a/$b/" en un comentario no se ejecuta
EOF
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" != *"L4-"* ]]
  [[ "$output" != *"L5-"* ]]
}

@test "no shell: un .py o un .md no se analizan" {
  printf 'x = "jq \\".x = $v\\""\n' > "$T/scripts/a.py"
  printf 'jq ".x = \\"$v\\"" f\n' > "$T/scripts/notas.md"
  mk scripts/ok.sh <<<'echo hola'
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"ficheros analizados: 1"* ]]
}

# ── lista base ───────────────────────────────────────────────────────
@test "lista base: hallazgo congelado no falla; uno nuevo sí, y lo nombra" {
  mk scripts/a.sh <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  run bash "$LINT" --root "$T" --baseline "$T/base" --write-baseline
  [ "$status" -eq 0 ]
  run_lint
  [ "$status" -eq 0 ]
  printf 'jq ".x = \\"$v\\"" f\n' >> "$T/scripts/a.sh"
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:L4-jq:"* ]]
  [[ "$output" != *"scripts/a.sh:2:"* ]]
}

@test "lista base: una copia idéntica de una línea congelada cuenta como nueva" {
  mk scripts/a.sh <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  bash "$LINT" --root "$T" --baseline "$T/base" --write-baseline
  printf '%s\n' 'sed -i "s/^owner:.*/owner: $OWNER/" f.yaml' >> "$T/scripts/a.sh"
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:L4-sed:"* ]]
}

@test "lista base: entrada que ya no casa avisa pero no falla" {
  mk scripts/a.sh <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  bash "$LINT" --root "$T" --baseline "$T/base" --write-baseline
  mk scripts/a.sh <<'EOF'
echo arreglado
EOF
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"AVISO"* ]]
}

# ── conteo y errores (L8) ────────────────────────────────────────────
@test "conteo: informa de los ficheros analizados" {
  mk scripts/a.sh <<<'echo hola'
  mk .claude/hooks/b.sh <<<'echo hola'
  printf 'echo sin extension\n' | mk scripts/sinext
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"ficheros analizados: 3"* ]]
}

@test "sin ficheros que analizar sale 2" {
  run_lint
  [ "$status" -eq 2 ]
}

@test "fichero ilegible sale 2 y lo nombra" {
  [ "$(id -u)" -ne 0 ] || skip "root lee cualquier fichero"
  mk scripts/a.sh <<<'echo hola'
  mk scripts/b.sh <<<'echo hola'
  chmod 000 "$T/scripts/b.sh"
  run_lint
  chmod 644 "$T/scripts/b.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *"scripts/b.sh"* ]]
}

@test "si falla el resumen contra la lista base sale 2, no 0" {
  mk scripts/a.sh <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  # awk de pega: el del detector funciona; el del resumen (lleva LINT_BFILE) falla sin salida
  real_awk="$(command -v awk)"
  mkdir -p "$BATS_TEST_TMPDIR/fakebin"
  printf '#!/usr/bin/env bash\n[ -n "${LINT_BFILE:-}" ] && exit 3\nexec %q "$@"\n' "$real_awk" \
    > "$BATS_TEST_TMPDIR/fakebin/awk"
  chmod +x "$BATS_TEST_TMPDIR/fakebin/awk"
  PATH="$BATS_TEST_TMPDIR/fakebin:$PATH" run_lint
  [ "$status" -eq 2 ]
}

@test "raíz con git: solo analiza lo versionado (lo no versionado no entra ni en la lista base)" {
  git -C "$T" init -q
  mk scripts/a.sh <<<'echo hola'
  git -C "$T" add scripts/a.sh
  mk scripts/b.sh <<'EOF'
sed -i "s/x/$Y/" f
EOF
  mkdir -p "$T/projects/privado/scripts"
  mk projects/privado/scripts/c.sh <<'EOF'
jq ".x = \"$v\"" f
EOF
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"ficheros analizados: 1 "* ]]
  run bash "$LINT" --root "$T" --baseline "$T/base" --write-baseline
  [ "$status" -eq 0 ]
  ! grep -q 'privado\|scripts/b.sh' "$T/base"
}

@test "raíz con git: un versionado borrado sin commitear no hace salir 2; uno ilegible sí" {
  git -C "$T" init -q
  mk scripts/a.sh <<<'echo hola'
  mk scripts/borrado.sh <<<'echo adios'
  git -C "$T" add scripts/a.sh scripts/borrado.sh
  unlink "$T/scripts/borrado.sh"
  run_lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"ficheros analizados: 1 "* ]]
  [[ "$output" != *"no puedo leer"* ]]
  if [[ $(id -u) -ne 0 ]]; then
    chmod 000 "$T/scripts/a.sh"
    run_lint
    chmod 644 "$T/scripts/a.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no puedo leer scripts/a.sh"* ]]
  fi
}

@test "ruta con barra invertida: se informa tal cual, sin interpretar escapes (ni en la lista base)" {
  mk 'scripts/a\tb.sh' <<'EOF'
sed -i "s/^owner:.*/owner: $OWNER/" f.yaml
EOF
  run_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *'scripts/a\tb.sh:2:L4-sed:'* ]]
  run bash "$LINT" --root "$T" --baseline "$T/base" --write-baseline
  [ "$status" -eq 0 ]
  grep -qF "$(printf 'L4-sed\tscripts/a\\tb.sh\t')" "$T/base"
}

@test "una señal mientras lista lo versionado no deja temporales huérfanos" {
  git -C "$T" init -q
  mk scripts/a.sh <<<'echo hola'
  git -C "$T" add scripts/a.sh
  real_git="$(command -v git)"
  mkdir -p "$BATS_TEST_TMPDIR/fakebin" "$BATS_TEST_TMPDIR/tmp"
  # git de pega: en `ls-files -d` manda TERM al lint (padre del subshell que lo lanza)
  cat > "$BATS_TEST_TMPDIR/fakebin/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
  if [[ "\$a" == "-d" ]]; then kill -TERM "\$(ps -o ppid= -p "\$PPID" | tr -d ' ')"; sleep 1; exit 0; fi
done
exec $(printf %q "$real_git") "\$@"
EOF
  chmod +x "$BATS_TEST_TMPDIR/fakebin/git"
  TMPDIR="$BATS_TEST_TMPDIR/tmp" PATH="$BATS_TEST_TMPDIR/fakebin:$PATH" run_lint
  [ "$status" -ne 0 ]
  run find "$BATS_TEST_TMPDIR/tmp" -mindepth 1
  [ -z "$output" ]
}

@test "la ayuda documenta los huecos de detección" {
  run bash "$LINT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Límites"* ]]
  [[ "$output" == *"--arg"* ]]
  [[ "$output" == *"gawk"* ]]
  [[ "$output" == *"varias líneas"* ]]
}

@test "lista base ilegible o ausente sale 2" {
  mk scripts/a.sh <<<'echo hola'
  run bash "$LINT" --root "$T" --baseline "$T/no-existe"
  [ "$status" -eq 2 ]
}

# ── repo real ────────────────────────────────────────────────────────
@test "repo real contra la lista base: 0, con ficheros > 0 y merge-sprint.sh:341 congelado" {
  run bash "$LINT"
  [ "$status" -eq 0 ]
  n="$(printf '%s\n' "$output" | sed -n 's/.*ficheros analizados: \([0-9][0-9]*\).*/\1/p')"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
  grep -q $'^L5-printf\tscripts/merge-sprint.sh\t' "$REPO/scripts/lint-dato-en-filtro.baseline"
}

@test "repo real: la lista base no arrastra entradas que ya no casan" {
  run bash "$LINT"
  [[ "$output" == *"obsoletos: 0 "* ]]
}

@test "repo real: una copia de un script con jq interpolado sale 1 y la nombra" {
  mkdir -p "$T/scripts" "$T/.claude" "$T/projects"
  cp -r "$REPO/scripts/." "$T/scripts/"
  cp -r "$REPO/.claude/hooks" "$T/.claude/"
  printf 'jq ".x = \\"$v\\"" f\n' >> "$T/scripts/lint-copia.sh"
  run bash "$LINT" --root "$T" --baseline "$REPO/scripts/lint-dato-en-filtro.baseline"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/lint-copia.sh:1:L4-jq:"* ]]
}
