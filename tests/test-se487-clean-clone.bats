#!/usr/bin/env bats
# SE-487 R1-R3 — clon limpio neutral: los ficheros versionados que se cargan al
# arrancar no llevan datos de ninguna persona; la identidad la inyecta el
# arranque desde el perfil local gitignored.
# Ref: docs/specs/SE-487-clean-clone-neutral-and-windows.spec.md (AC-1, AC-2, AC-3)
#
# SE487_SESSION_INIT permite probar una copia parcheada del hook antes de aplicarla.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$(pwd)"
  GUARD="$REPO/scripts/validate-critical-facts-cap.sh"
  GENERATOR="$REPO/scripts/generate-critical-facts.sh"
  HOOK="${SE487_SESSION_INIT:-$REPO/.claude/hooks/session-init.sh}"
  TMP="$(mktemp -d)"
  export TMPDIR="$TMP"
}

teardown() {
  rm -rf "$TMP"
}

# fixture_tree DIR — árbol de arranque mínimo y limpio con un perfil local «zz-fixture».
fixture_tree() {
  local d="$1"
  mkdir -p "$d/docs" "$d/.claude/profiles/users/template" "$d/.claude/profiles/users/zz-fixture"
  printf '# W\n@docs/critical-facts.md\n@docs/extra.md\n' > "$d/CLAUDE.md"
  cp "$REPO/docs/critical-facts.md" "$d/docs/critical-facts.md"
  echo "Regla sin datos de nadie." > "$d/docs/extra.md"
  printf 'name: "Quetzal Fixturina"\n' > "$d/.claude/profiles/users/zz-fixture/identity.md"
}

# run_hook CWD — ejecuta el arranque desde CWD con HOME aislado; deja OUT y STATUS.
run_hook() {
  mkdir -p "$TMP/home"
  OUT=$(cd "$1" && HOME="$TMP/home" CLAUDE_PROJECT_DIR="$REPO" \
    OLLAMA_URL="http://127.0.0.1:9" SAVIA_SHIELD_PORT=9 SAVIA_SHIELD_PROXY_PORT=9 \
    SAVIA_PROBE_STATE="$TMP/probes.state" bash "$HOOK" </dev/null 2>/dev/null)
  STATUS=$?
}

# ── R3 / AC-3: guardia ───────────────────────────────────────────────────────

@test "AC-3: guard passes on the real versioned tree" {
  run bash "$GUARD" --clean-clone
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS clean-clone"* ]]
}

@test "AC-3: guard passes on a clean fixture with a local profile present" {
  fixture_tree "$TMP/t"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "AC-3 negative: slug of a local profile injected in critical-facts fails" {
  fixture_tree "$TMP/t"
  echo '- **Usuario activo**: zz-fixture' >> "$TMP/t/docs/critical-facts.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/critical-facts.md"* ]]
  # El informe no repite el dato personal en los logs de la CI.
  [[ "$output" != *"zz-fixture"* ]]
}

@test "AC-3 negative: local profile name inside an @import fails" {
  fixture_tree "$TMP/t"
  echo "Hola, Quetzal Fixturina." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/extra.md"* ]]
}

@test "AC-3 negative: /home/<name>/ path in CLAUDE.md fails without local profiles" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo 'ANDROID_HOME=/home/someone/Android/Sdk' >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"CLAUDE.md: ruta personal"* ]]
}

@test "AC-3 negative: C:\\Users\\<name>\\ path in AGENTS.md fails" {
  fixture_tree "$TMP/t"
  printf 'bash en C:\\Users\\someone\\AppData\\git\n' > "$TMP/t/AGENTS.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"AGENTS.md: ruta personal"* ]]
}

@test "AC-3 negative: old generator format fails even without local profiles (CI)" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo '- **Usuario activo**: x · profile slug `x` · activated 2026-07-13T16:35:00+02:00' >> "$TMP/t/docs/critical-facts.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
}

@test "edge: placeholder paths like /home/<usuaria>/ are not personal data" {
  fixture_tree "$TMP/t"
  echo 'Ejemplo: /home/<usuaria>/Android/Sdk' >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "edge: the template profile is never treated as personal data" {
  fixture_tree "$TMP/t"
  echo "Copia el perfil template." >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "AC-3 negative: home path without trailing slash inside backticks fails" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo '`ANDROID_HOME=/home/someone`' >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
}

@test "AC-3 negative: C:/Users/<name> with forward slashes fails" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo 'Git Bash en C:/Users/someone/AppData' >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/extra.md: ruta personal"* ]]
}

@test "AC-3 negative: nested @import (import of an import) is scanned" {
  fixture_tree "$TMP/t"
  echo '@docs/nested.md' >> "$TMP/t/docs/extra.md"
  echo 'Usuario: zz-fixture' > "$TMP/t/docs/nested.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/nested.md"* ]]
}

@test "AC-3 negative: nested @import resolves relative to the importing file" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo '@sub.md' >> "$TMP/t/docs/extra.md"
  echo 'ANDROID_HOME=/home/someone/Android/Sdk' > "$TMP/t/docs/sub.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/sub.md: ruta personal"* ]]
}

@test "AC-3 negative: public snapshot docs/llms-full.txt is scanned" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  echo 'ANDROID_HOME=/home/someone/Android/Sdk' > "$TMP/t/docs/llms-full.txt"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/llms-full.txt"* ]]
}

@test "AC-3 negative: profile name with trailing comment and CRLF is still detected" {
  fixture_tree "$TMP/t"
  printf 'name: "Quetzal Fixturina"  # nombre\r\n' > "$TMP/t/.claude/profiles/users/zz-fixture/identity.md"
  # El slug no aparece: solo el nombre puede disparar la regla.
  echo "Hola, Quetzal Fixturina." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
}

@test "edge: PASS says when slug and name rules could not run (no local profiles)" {
  fixture_tree "$TMP/t"
  rm -rf "$TMP/t/.claude/profiles/users/zz-fixture"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 perfiles locales: reglas de slug y nombre no evaluadas"* ]]
  fixture_tree "$TMP/u"
  run bash "$GUARD" --clean-clone --root "$TMP/u"
  [[ "$output" == *"1 perfiles locales evaluados"* ]]
}

@test "fail-closed: missing CLAUDE.md is an error, not a pass" {
  fixture_tree "$TMP/t"
  rm -f "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 2 ]
}

@test "fail-closed: unknown argument is an error" {
  run bash "$GUARD" --clean-clone --nope
  [ "$status" -eq 2 ]
}

# ── R1: generador ─────────────────────────────────────────────────────────────

@test "R1: generator ignores the local profile and preferences" {
  fixture_tree "$TMP/t"
  printf 'active_slug: "zz-fixture"\nactivated_at: "2031-01-02T03:04:05Z"\n' > "$TMP/t/.claude/profiles/active-user.md"
  mkdir -p "$TMP/home/.savia"
  echo 'frontend: zzfrontend' > "$TMP/home/.savia/preferences.yaml"
  run bash -c "cd '$TMP/t' && HOME='$TMP/home' bash '$GENERATOR'"
  [ "$status" -eq 0 ]
  run grep -E 'zz-fixture|2031-01-02|zzfrontend' "$TMP/t/docs/critical-facts.md"
  [ "$status" -eq 1 ]
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "R2: CLAUDE.md Savia Mobile uses variables and points to CLAUDE.local.md" {
  section="$(sed -n '/^## Savia Mobile/,/^## /p' CLAUDE.md)"
  [[ "$section" == *'$ANDROID_HOME'* ]]
  [[ "$section" == *"CLAUDE.local.md"* ]]
  [[ "$section" != *"/home/"* ]]
}

# ── AC-1 / AC-2: arranque ─────────────────────────────────────────────────────

@test "AC-1: without a local profile the startup says it does not know who you are" {
  mkdir -p "$TMP/clean"
  run_hook "$TMP/clean"
  [ "$STATUS" -eq 0 ]
  [[ "$OUT" == *"Sin perfil: no sé quién eres"* ]]
  [[ "$OUT" == *"/profile-setup"* ]]
  [[ "$OUT" != *"Perfil: "* ]]
}

@test "AC-2: with a fixture profile the startup injects its slug and writes nothing versioned" {
  fixture_tree "$TMP/t"
  printf 'active_slug: "zz-fixture"\n' > "$TMP/t/.claude/profiles/active-user.md"
  before="$(git -C "$REPO" status --porcelain)"
  run_hook "$TMP/t"
  [ "$STATUS" -eq 0 ]
  [[ "$OUT" == *"Perfil: Quetzal Fixturina · slug zz-fixture"* ]]
  [[ "$OUT" != *"Sin perfil"* ]]
  [ "$(git -C "$REPO" status --porcelain)" = "$before" ]
}

@test "AC-2 negative: an unsafe slug is not injected (JSON stays valid)" {
  fixture_tree "$TMP/t"
  # Un directorio «a\x» existe: sin el filtro, «\x» rompería el JSON del contexto.
  mkdir -p "$TMP/t/.claude/profiles/users/a\\x"
  printf 'active_slug: "a\\x"\n' > "$TMP/t/.claude/profiles/active-user.md"
  run_hook "$TMP/t"
  [[ "$OUT" == *"Sin perfil: no sé quién eres"* ]]
  python3 -c 'import json,sys; json.loads(sys.argv[1])' "$OUT"
}

@test "AC-2 negative: backslashes and control chars in the profile name keep the JSON valid" {
  fixture_tree "$TMP/t"
  printf 'active_slug: "zz-fixture"\n' > "$TMP/t/.claude/profiles/active-user.md"
  printf 'name: Que\\tzal\\x Fix\tturina\n' > "$TMP/t/.claude/profiles/users/zz-fixture/identity.md"
  run_hook "$TMP/t"
  python3 -c 'import json,sys; json.loads(sys.argv[1])' "$OUT"
  [[ "$OUT" == *"slug zz-fixture"* ]]
}

# ── S03r: guardia clean-clone, casos que la suite no discriminaba ────────────
# Cada test se escribió contra un mutante concreto del guard que antes sobrevivía.

@test "safety: guard script uses set -uo pipefail" {
  grep -q '^set -uo pipefail' "$GUARD"
}

@test "boundary: a 3-char slug is checked, a 2-char slug is skipped" {
  fixture_tree "$TMP/t"
  mkdir -p "$TMP/t/.claude/profiles/users/abc" "$TMP/t/.claude/profiles/users/ab"
  echo "Equipo ab y nada más." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
  [[ "$output" == *"3 perfiles locales evaluados"* ]]
  echo "Hola abc." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/extra.md: contiene un dato de un perfil local"* ]]
}

@test "boundary: a 3-char profile name is checked" {
  fixture_tree "$TMP/t"
  printf 'name: Ana\n' > "$TMP/t/.claude/profiles/users/zz-fixture/identity.md"
  echo "Pregunta a Ana." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
}

@test "AC-3 negative: slug match ignores case" {
  fixture_tree "$TMP/t"
  echo "Usuario: ZZ-FIXTURE" >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
}

@test "edge: slug inside a longer word is not a match" {
  fixture_tree "$TMP/t"
  echo "Nombre zz-fixtures2 y prezz-fixture." >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "boundary: nested imports are followed to depth 5, not beyond" {
  fixture_tree "$TMP/t"
  echo '@l2.md' >> "$TMP/t/docs/extra.md"
  echo '@l3.md' > "$TMP/t/docs/l2.md"
  echo '@l4.md' > "$TMP/t/docs/l3.md"
  echo '@l5.md' > "$TMP/t/docs/l4.md"
  echo '@l6.md' > "$TMP/t/docs/l5.md"
  echo 'ruta /home/someone/x' > "$TMP/t/docs/l6.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
  echo 'ruta /home/someone/x' >> "$TMP/t/docs/l5.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/l5.md: ruta personal"* ]]
  [[ "$output" != *"docs/l6.md"* ]]
}

@test "edge: absolute and home imports are local by design and skipped" {
  fixture_tree "$TMP/t"
  echo 'ruta /home/someone/x' > "$TMP/abs.md"
  printf '@%s\n@~/.savia/x.md\n' "$TMP/abs.md" >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
}

@test "edge: gitignored import is skipped in a git tree, versioned one is scanned" {
  fixture_tree "$TMP/t"
  git -C "$TMP/t" init -q
  printf 'docs/local.md\n' > "$TMP/t/.gitignore"
  echo '@docs/local.md' >> "$TMP/t/CLAUDE.md"
  echo 'ruta /home/someone/x' > "$TMP/t/docs/local.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
  : > "$TMP/t/.gitignore"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/local.md: ruta personal"* ]]
}

@test "edge: a file imported twice is reported once" {
  fixture_tree "$TMP/t"
  echo '@docs/extra.md' >> "$TMP/t/CLAUDE.md"
  echo 'ruta /home/someone/x' >> "$TMP/t/docs/extra.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"clean-clone: 1 hallazgo(s)"* ]]
}

@test "AC-3 negative: .opencode/CLAUDE.md is scanned" {
  fixture_tree "$TMP/t"
  mkdir -p "$TMP/t/.opencode"
  echo 'zz-fixture' > "$TMP/t/.opencode/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/CLAUDE.md"* ]]
}

@test "AC-3 negative: macOS /Users/<name>/ path fails" {
  fixture_tree "$TMP/t"
  echo 'export JAVA_HOME=/Users/someone/jdk' >> "$TMP/t/CLAUDE.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"CLAUDE.md: ruta personal en la línea 4"* ]]
}

@test "AC-3 negative: old generator 'profile slug' format alone fails" {
  fixture_tree "$TMP/t"
  echo '- profile slug `nadie`' >> "$TMP/t/docs/critical-facts.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"formato del generador antiguo"* ]]
}

@test "fail-closed: --root that is not a directory is an error" {
  run bash "$GUARD" --clean-clone --root "$TMP/nonexistent"
  [ "$status" -eq 2 ]
  [[ "$output" == *"--root no es un directorio"* ]]
}

@test "fail-closed: missing docs/critical-facts.md is an error" {
  fixture_tree "$TMP/t"
  mv "$TMP/t/docs/critical-facts.md" "$TMP/moved-cf.md"
  run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 2 ]
  [[ "$output" == *"falta el fichero de arranque docs/critical-facts.md"* ]]
}

# ── gawk bajo locale UTF-8 (CI ubuntu) ───────────────────────────────────────
# gawk, a diferencia de mawk, rechaza el rango [\200-\377] en un locale UTF-8
# («Invalid collation character»). El guard debe extraer @imports con LC_ALL=C.UTF-8.

# gawk_as_awk DIR — pone un «awk» que es gawk en DIR; salta si no hay gawk.
# GAWK_BIN permite apuntar a un gawk no instalado en el sistema.
gawk_as_awk() {
  local g="${GAWK_BIN:-$(command -v gawk || true)}"
  [[ -n "$g" && -x "$g" ]] || skip "gawk no disponible"
  mkdir -p "$1"
  ln -sf "$g" "$1/awk"
}

@test "gawk: clean-clone pasa bajo LC_ALL=C.UTF-8 con @imports de rutas con acentos" {
  gawk_as_awk "$TMP/bin"
  fixture_tree "$TMP/t"
  printf '# W\n@docs/critical-facts.md\n@docs/extra.md\n@docs/caf\xc3\xa9.md\n' > "$TMP/t/CLAUDE.md"
  echo "Sin datos." > "$TMP/t/docs/café.md"
  LC_ALL=C.UTF-8 PATH="$TMP/bin:$PATH" run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS clean-clone"* ]]
}

@test "gawk: el import con acento se examina (dato personal en él da FAIL)" {
  gawk_as_awk "$TMP/bin"
  fixture_tree "$TMP/t"
  printf '# W\n@docs/critical-facts.md\n@docs/caf\xc3\xa9.md\n' > "$TMP/t/CLAUDE.md"
  echo "ruta /home/zz/x" > "$TMP/t/docs/café.md"
  LC_ALL=C.UTF-8 PATH="$TMP/bin:$PATH" run bash "$GUARD" --clean-clone --root "$TMP/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"café.md"* ]]
}
