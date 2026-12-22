#!/usr/bin/env bats
# Ref: lección L12 (ReDoS y coste superlineal en guards): prohibido
# `new RegExp(` con entrada no escapada.
# Ref: scripts/lint-regexp-dinamico.sh
# Comprueba el lint de RegExp dinámicos en el código TS/JS de guards y
# proyectos, con lista base congelada de los casos de origin/main.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$REPO_ROOT/scripts/lint-regexp-dinamico.sh"
  TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lint-regexp.XXXXXX")"
  FX="$TEST_TMP/repo"
  mkdir -p "$FX/.opencode/plugins" "$FX/scripts/opencode-plugin" "$FX/projects/demo/src"
  export TEST_TMP FX LINT REPO_ROOT
}

teardown() {
  [[ -n "${TEST_TMP:-}" && -d "$TEST_TMP" ]] && rm -rf "$TEST_TMP"
}

write_fx() { printf '%s\n' "$2" > "$FX/$1"; }

# ── Casos positivos (hallazgo → 1) ─────────────────────────────────────

@test "new RegExp(userInput) sale 1 y nombra fichero:línea:texto" {
  write_fx .opencode/plugins/g.ts $'const a = 1;\nconst rx = new RegExp(userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/g.ts:2:const rx = new RegExp(userInput);"* ]]
}

@test "RegExp(x) sin new también cuenta" {
  write_fx projects/demo/src/a.js 'const r = RegExp(x, "g");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/src/a.js:1:"* ]]
}

@test "llamada opcional RegExp?.(x) sale 1 (auditoría Codex 2026-12-11)" {
  write_fx .opencode/plugins/b.ts 'const r = RegExp?.(userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/b.ts:1:"* ]]
}

@test "llamada opcional con globalThis y espacios sale 1" {
  write_fx .opencode/plugins/b.ts 'const r = globalThis.RegExp ?. (userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
}

@test "acceso opcional globalThis?.RegExp(x) sale 1 (revisión r1)" {
  write_fx .opencode/plugins/b.ts 'const r = globalThis?.RegExp(userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
}

@test "acceso opcional window ?. RegExp?.(x) sale 1 (revisión r1)" {
  write_fx .opencode/plugins/b.ts 'const r = window ?. RegExp?.(userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
}

@test "llamada opcional con literal constante no cuenta" {
  write_fx .opencode/plugins/b.ts 'const r = RegExp?.("^abc$");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "plantilla con interpolación sin escapar sale 1 (caso tdd-gate)" {
  write_fx scripts/opencode-plugin/t.ts 'const rx = new RegExp(`\\.${path.ext}$`);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/opencode-plugin/t.ts:1:"* ]]
}

@test "concatenación con variable sale 1" {
  write_fx .opencode/plugins/c.ts 'const rx = new RegExp("^" + name + "$");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
}

@test "argumento en la línea siguiente se analiza igual" {
  write_fx .opencode/plugins/m.ts $'const rx = new RegExp(\n  pattern,\n  "i");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/m.ts:1:"* ]]
}

# ── Casos negativos (limpio → 0) ───────────────────────────────────────

@test "new RegExp(escapeRegExp(x)) sale 0" {
  write_fx .opencode/plugins/e.ts 'const rx = new RegExp(escapeRegExp(x));'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "new RegExp(\"^a+\$\") sale 0" {
  write_fx .opencode/plugins/l.ts 'const rx = new RegExp("^a+$", "i");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "plantilla sin interpolar, String.raw literal y escape en interpolación salen 0" {
  write_fx .opencode/plugins/p.ts $'const a = new RegExp(`^ab$`);\nconst b = new RegExp(String.raw`\\d+`, "g");\nconst c = new RegExp(`^${escapeRegex(s)}$`);\nconst d = new RegExp(\'x\' + escapeRegExp(y));'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "comentarios, tests, node_modules y dist no cuentan" {
  write_fx .opencode/plugins/k.ts '// const rx = new RegExp(userInput);'
  mkdir -p "$FX/projects/demo/src/node_modules/x" "$FX/projects/demo/dist" "$FX/projects/demo/src/tests"
  write_fx projects/demo/src/node_modules/x/i.js 'new RegExp(a)'
  write_fx projects/demo/dist/i.js 'new RegExp(a)'
  write_fx projects/demo/src/tests/i.ts 'new RegExp(a)'
  write_fx projects/demo/src/i.test.ts 'new RegExp(a)'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

# ── Lista base ─────────────────────────────────────────────────────────

@test "caso en la lista base sale 0; caso nuevo en el mismo fichero sale 1" {
  write_fx .opencode/plugins/b.ts 'const rx = new RegExp(userInput);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\tconst rx = new RegExp(userInput);\n' > "$FX/tests/baselines/lint-regexp-dinamico.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  printf 'const rx = new RegExp(userInput);\nconst z = new RegExp(otro);\n' > "$FX/.opencode/plugins/b.ts"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"b.ts:2:const z = new RegExp(otro);"* ]]
}

@test "entrada de la lista base que ya no casa da aviso y sale 0" {
  write_fx .opencode/plugins/b.ts 'const ok = 1;'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\tconst rx = new RegExp(viejo);\n' > "$FX/tests/baselines/lint-regexp-dinamico.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AVISO"*"new RegExp(viejo)"* ]]
}

# ── Errores (2) ────────────────────────────────────────────────────────

@test "fichero ilegible sale 2" {
  [ "$(id -u)" -ne 0 ] || skip "root lee cualquier fichero"
  write_fx .opencode/plugins/x.ts 'const a = 1;'
  chmod 000 "$FX/.opencode/plugins/x.ts"
  run bash "$LINT" --root "$FX"
  chmod 644 "$FX/.opencode/plugins/x.ts"
  [ "$status" -eq 2 ]
}

@test "raíz inexistente sale 2" {
  run bash "$LINT" --root "$TEST_TMP/no-existe"
  [ "$status" -eq 2 ]
}

# ── Repo real ──────────────────────────────────────────────────────────

@test "repo real sale 0 y analiza más de 0 ficheros" {
  run bash "$LINT" --root "$REPO_ROOT"
  [ "$status" -eq 0 ]
  n="$(printf '%s\n' "$output" | sed -n 's/.*ficheros analizados: \([0-9][0-9]*\).*/\1/p' | head -1)"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
}

@test "la lista base del repo no está vacía" {
  [ -s "$REPO_ROOT/tests/baselines/lint-regexp-dinamico.tsv" ]
}
