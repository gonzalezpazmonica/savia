#!/usr/bin/env bats
# Ref: lección L3 (texto externo que acaba como programa de shell), parte TS/JS:
# prohibido `execSync(`/`exec(` con plantilla o concatenación; se usa
# `execFileSync(bin, [args])` o `spawn(bin, [args])` sin shell.
# Ref: scripts/lint-execsync-cadena.sh
# Casos reales: f6e7ff1c8^ (#1683) projects/savia-vaults/src/backup/index.ts y
# .opencode/plugins/guards/block-proposal-as-source.ts.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$REPO_ROOT/scripts/lint-execsync-cadena.sh"
  TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lint-execsync.XXXXXX")"
  FX="$TEST_TMP/repo"
  mkdir -p "$FX/.opencode/plugins" "$FX/scripts/opencode-plugin" "$FX/projects/demo/src"
  export TEST_TMP FX LINT REPO_ROOT
}

teardown() {
  [[ -n "${TEST_TMP:-}" && -d "$TEST_TMP" ]] && rm -rf "$TEST_TMP"
}

write_fx() { printf '%s\n' "$2" > "$FX/$1"; }

# ── Casos positivos (hallazgo → 1) ─────────────────────────────────────

@test "execSync con plantilla interpolada sale 1 y nombra fichero:línea:texto" {
  write_fx .opencode/plugins/g.ts $'const a = 1;\nexecSync(`tar -xzf "${f}"`, { stdio: "pipe" });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *'.opencode/plugins/g.ts:2:execSync(`tar -xzf "${f}"`, { stdio: "pipe" });'* ]]
}

@test "execSync?.(cadena + variable) sale 1 (auditoría Codex 2026-12-11)" {
  write_fx .opencode/plugins/b.ts $'import { execSync } from "node:child_process";\nexecSync?.("echo " + userInput);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/b.ts:2:"* ]]
}

@test "execSync ?. (plantilla) con espacios sale 1" {
  write_fx .opencode/plugins/b.ts $'import { execSync } from "node:child_process";\nexecSync ?. (`echo ${x}`);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
}

@test "execSync?.(literal) no cuenta" {
  write_fx .opencode/plugins/b.ts $'import { execSync } from "node:child_process";\nexecSync?.("git status");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "execSync con concatenación sale 1" {
  write_fx projects/demo/src/c.js 'const out = execSync("git log -- " + file);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/src/c.js:1:"* ]]
}

@test "exec con variable sale 1" {
  write_fx scripts/opencode-plugin/v.mjs 'exec(cmd, (err, out) => {});'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/opencode-plugin/v.mjs:1:"* ]]
}

@test "child_process.execSync con argumento en la línea siguiente sale 1" {
  write_fx .opencode/plugins/m.ts $'const x = child_process.execSync(\n  `git branch --contains ${sha}`,\n  { encoding: "utf8" });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/m.ts:1:"* ]]
}

@test "spawn y spawnSync con shell: true y orden no literal salen 1" {
  write_fx projects/demo/src/s.ts $'spawn(`ls ${dir}`, { shell: true });\nconst r = spawnSync(cmd, [], { shell: true, stdio: "pipe" });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/src/s.ts:1:"* ]]
  [[ "$output" == *"projects/demo/src/s.ts:2:"* ]]
}

# ── Casos negativos (limpio → 0) ───────────────────────────────────────

@test "execFileSync con array y spawn sin shell salen 0" {
  write_fx .opencode/plugins/e.ts $'execFileSync("tar", ["-xzf", f, "-C", dir]);\nspawn("git", ["log", "--", file]);\nspawnSync(bin, args, { stdio: "pipe" });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "exec y execSync con literal sin interpolar salen 0" {
  write_fx .opencode/plugins/l.ts $'execSync("git branch --show-current", { encoding: "utf8" });\nexec(\'git status\');\nexecSync(`git rev-parse HEAD`);\nexecSync("git " + "status");'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "regex.exec(), comentarios, __tests__, node_modules y dist no cuentan" {
  write_fx .opencode/plugins/k.ts $'// execSync(`rm ${x}`);\nwhile ((m = regex.exec(content)) !== null) {}'
  mkdir -p "$FX/.opencode/plugins/__tests__" "$FX/projects/demo/src/node_modules/x" "$FX/projects/demo/dist"
  write_fx .opencode/plugins/__tests__/k.test.ts 'execSync(`rm ${x}`);'
  write_fx projects/demo/src/node_modules/x/i.js 'execSync(cmd)'
  write_fx projects/demo/dist/i.js 'execSync(cmd)'
  write_fx projects/demo/src/i.test.ts 'execSync(cmd)'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "exec( y execSync( dentro de cadenas o plantillas no cuentan (caso block-force-push)" {
  write_fx .opencode/plugins/r.ts $'const rx = String.raw`${S}-exec(?:dir)?${S}` + "execSync(x)";\nconst msg = \'usa exec(cmd) con cuidado\';'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

# ── Casos reales anteriores a #1683 ────────────────────────────────────

@test "código anterior a #1683 de los dos ficheros reales da hallazgos en 31, 111, 86 y 93" {
  mkdir -p "$FX/projects/savia-vaults/src/backup" "$FX/.opencode/plugins/guards"
  git -C "$REPO_ROOT" show 'f6e7ff1c8^:projects/savia-vaults/src/backup/index.ts' \
    > "$FX/projects/savia-vaults/src/backup/index.ts"
  git -C "$REPO_ROOT" show 'f6e7ff1c8^:.opencode/plugins/guards/block-proposal-as-source.ts' \
    > "$FX/.opencode/plugins/guards/block-proposal-as-source.ts"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/savia-vaults/src/backup/index.ts:31:"* ]]
  [[ "$output" == *"projects/savia-vaults/src/backup/index.ts:111:"* ]]
  [[ "$output" == *".opencode/plugins/guards/block-proposal-as-source.ts:86:"* ]]
  [[ "$output" == *".opencode/plugins/guards/block-proposal-as-source.ts:93:"* ]]
  # El literal de la línea 73 («git branch --show-current») no es hallazgo.
  [[ "$output" != *"block-proposal-as-source.ts:73:"* ]]
}

# ── Lista base ─────────────────────────────────────────────────────────

@test "caso en la lista base sale 0; caso nuevo en el mismo fichero sale 1" {
  write_fx .opencode/plugins/b.ts 'execSync(cmd);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\texecSync(cmd);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  printf 'execSync(cmd);\nexecSync(`x ${y}`);\n' > "$FX/.opencode/plugins/b.ts"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *'b.ts:2:execSync(`x ${y}`);'* ]]
}

@test "entrada de la lista base que ya no casa da aviso y sale 0" {
  write_fx .opencode/plugins/b.ts 'const ok = 1;'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\texecSync(viejo);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AVISO"*"execSync(viejo)"* ]]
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

@test "repo real contra la lista base sale 0 y analiza más de 0 ficheros" {
  run bash "$LINT" --root "$REPO_ROOT"
  [ "$status" -eq 0 ]
  n="$(printf '%s\n' "$output" | sed -n 's/.*ficheros analizados: \([0-9][0-9]*\).*/\1/p' | head -1)"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
}

@test "la lista base del repo existe" {
  [ -f "$REPO_ROOT/tests/baselines/lint-execsync-cadena.tsv" ]
}
