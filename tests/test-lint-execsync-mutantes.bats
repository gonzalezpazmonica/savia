#!/usr/bin/env bats
# Ref: auditoría de mutación de #1716 (lección L3, parte TS/JS; L8, L15).
# Ref: scripts/lint-execsync-cadena.sh
# Informe: docs/evidence/mutacion/pr1716-lint-execsync.md
# Cada test mata al menos un mutante que la suite base dejaba vivo (Mxx en el
# nombre). LINT_UNDER_TEST permite correr la suite contra una copia mutada.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="${LINT_UNDER_TEST:-$REPO_ROOT/scripts/lint-execsync-cadena.sh}"
  TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lint-execsync-mut.XXXXXX")"
  FX="$TEST_TMP/repo"
  mkdir -p "$FX/.opencode/plugins" "$FX/scripts/opencode-plugin" "$FX/projects/demo/src"
  export TEST_TMP FX LINT REPO_ROOT
}

teardown() {
  [[ -n "${TEST_TMP:-}" && -d "$TEST_TMP" ]] && rm -rf "$TEST_TMP"
}

write_fx() { printf '%s\n' "$2" > "$FX/$1"; }

analizados() {
  printf '%s\n' "$output" | sed -n 's/.*ficheros analizados: \([0-9][0-9]*\).*/\1/p' | head -1
}

git_fx() {
  git -C "$FX" init -q
  git -C "$FX" config user.email t@t
  git -C "$FX" config user.name t
}

# ── Variantes del patrón ───────────────────────────────────────────────

@test "M03: execAsync con plantilla interpolada sale 1" {
  write_fx .opencode/plugins/a.ts 'await execAsync(`git log ${ref}`);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/a.ts:1:"* ]]
}

@test "M06: spawn con shell: \"/bin/bash\" (cadena) cuenta como shell" {
  write_fx .opencode/plugins/s.ts 'spawn(cmd, { shell: "/bin/bash" });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/s.ts:1:"* ]]
}

@test "M08: exec con receptor child_process, childProcess y cp sale 1 en cada línea" {
  write_fx .opencode/plugins/r.ts $'child_process.exec(cmd);\nchildProcess.exec(cmd);\ncp.exec(cmd);\ncp.spawn(cmd, { shell: true });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/r.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/r.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/r.ts:3:"* ]]
  [[ "$output" == *".opencode/plugins/r.ts:4:"* ]]
}

@test "M16: execSync y spawnSync cuentan con cualquier receptor" {
  write_fx .opencode/plugins/u.ts $'utils.execSync(cmd);\nthis.spawnSync(cmd, [], { shell: true });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/u.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/u.ts:2:"* ]]
}

@test "M17: la declaración function exec(cmd) no es hallazgo" {
  write_fx .opencode/plugins/d.ts $'function exec(cmd) { return cmd; }\nasync function spawn(cmd, opts = { shell: true }) {}'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

# ── child_process importado con alias (defecto D1) ─────────────────────

@test "D1: import { execSync as sh } de child_process y sh(plantilla) sale 1" {
  write_fx .opencode/plugins/i.ts $'import { execSync as sh } from "node:child_process";\nsh(`tar -xzf ${f}`);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/i.ts:2:"* ]]
}

@test "D1: import * as proc / import proc de child_process y proc.exec(cmd) sale 1" {
  write_fx .opencode/plugins/n.ts $'import * as proc from "child_process";\nproc.exec(cmd);'
  write_fx .opencode/plugins/m.mjs $'import node_cp from \'node:child_process\';\nnode_cp.spawn(cmd, { shell: true });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/n.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/m.mjs:2:"* ]]
}

@test "D1: require y await import con alias desestructurado salen 1" {
  write_fx projects/demo/src/q.js $'const { exec: run } = require("child_process");\nrun(cmd);\nconst sub = require(\'child_process\');\nsub.exec("x " + y);'
  write_fx .opencode/plugins/w.ts $'const { spawn: sp } = await import("node:child_process");\nsp(cmd, { shell: true });'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/src/q.js:2:"* ]]
  [[ "$output" == *"projects/demo/src/q.js:4:"* ]]
  [[ "$output" == *".opencode/plugins/w.ts:2:"* ]]
}

@test "D1: promisify(exec) con otro nombre sale 1" {
  write_fx .opencode/plugins/p.ts $'import { exec } from "child_process";\nconst run = promisify(exec);\nawait run(`git log ${ref}`);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/p.ts:3:"* ]]
}

@test "D1: alias de otro módulo, alias literal y spawn sin shell salen 0" {
  write_fx .opencode/plugins/o.ts $'import { exec as run } from "./mine";\nrun(cmd);\nimport * as proc from "child_process";\nproc.exec("git status");\nproc.spawn(cmd, ["a"]);\nother.exec(cmd);\nimport { execSync as sh } from "child_process";\nobj.sh(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

# ── execFile con shell (defecto D3) ────────────────────────────────────

@test "D3: execFile y execFileSync con shell: true y orden no literal salen 1; sin shell 0" {
  write_fx .opencode/plugins/f.ts $'execFileSync(`ls ${dir}`, [], { shell: true });\nexecFile(cmd, { shell: true }, cb);\nexecFileSync(bin, ["-x", y]);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/f.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/f.ts:2:"* ]]
  [[ "$output" != *".opencode/plugins/f.ts:3:"* ]]
}

# ── Extensiones (M09, defecto D2: .mts/.cts) ───────────────────────────

@test "M09/D2: se analizan .ts .tsx .js .jsx .mjs .cjs .mts y .cts" {
  for e in ts tsx js jsx mjs cjs mts cts; do
    write_fx "projects/demo/src/f.$e" 'execSync(cmd);'
  done
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  for e in ts tsx js jsx mjs cjs mts cts; do
    [[ "$output" == *"projects/demo/src/f.$e:1:"* ]]
  done
  [ "$(analizados)" -eq 8 ]
}

# ── Nombres raros y modo git (M10) ─────────────────────────────────────

@test "M10: ficheros con espacios y no ASCII en el nombre se analizan (sin .git)" {
  write_fx ".opencode/plugins/con espacio.ts" 'execSync(cmd);'
  write_fx ".opencode/plugins/órdenes.ts" 'execSync(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/con espacio.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/órdenes.ts:1:"* ]]
}

@test "M10/M19: con .git se analizan versionados y nuevos, con espacios y no ASCII" {
  git_fx
  write_fx ".opencode/plugins/con espacio.ts" 'execSync(cmd);'
  write_fx ".opencode/plugins/órdenes.ts" 'execSync(cmd);'
  git -C "$FX" add -A
  git -C "$FX" commit -qm base
  write_fx "projects/demo/src/nuevo fichero.ts" 'execSync(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/con espacio.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/órdenes.ts:1:"* ]]
  [[ "$output" == *"projects/demo/src/nuevo fichero.ts:1:"* ]]
  [ "$(analizados)" -eq 3 ]
}

# ── Conteo de unidades analizadas (M13, L8) ────────────────────────────

@test "M13: «ficheros analizados» es el número exacto de ficheros en alcance" {
  write_fx .opencode/plugins/a.ts 'const a = 1;'
  write_fx scripts/opencode-plugin/b.js 'const b = 1;'
  write_fx projects/demo/src/c.mjs 'const c = 1;'
  write_fx projects/demo/README.md 'execSync(cmd)'
  mkdir -p "$FX/projects/demo/src/node_modules/x"
  write_fx projects/demo/src/node_modules/x/i.js 'const i = 1;'
  write_fx projects/demo/src/c.test.ts 'const t = 1;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  [ "$(analizados)" -eq 3 ]
  git_fx
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
  [ "$(analizados)" -eq 3 ]
}

# ── Lista base (M11, M12, M14) ─────────────────────────────────────────

@test "M11: la lista base casa por texto completo, no por prefijo" {
  write_fx .opencode/plugins/b.ts 'execSync(cmd + extra);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\texecSync(cmd\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/b.ts:1:execSync(cmd + extra);"* ]]
}

@test "M11b: una entrada de la lista base absuelve un solo caso, no todos los iguales" {
  write_fx .opencode/plugins/b.ts $'execSync(cmd);\nexecSync(cmd);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\texecSync(cmd);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/b.ts:2:execSync(cmd);"* ]]
}

@test "M11c: la entrada de la lista base es por fichero" {
  write_fx .opencode/plugins/b.ts 'execSync(cmd);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/a.ts\texecSync(cmd);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/b.ts:1:"* ]]
}

@test "M12: hallazgo nuevo con entradas obsoletas en la lista base sigue saliendo 1" {
  write_fx .opencode/plugins/b.ts 'execSync(cmd);'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/z.ts\texecSync(viejo);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"AVISO"* ]]
  [[ "$output" == *"FAIL"* ]]
}

@test "M14: lista base ilegible sale 2 (no se trata como vacía ni como limpia)" {
  [ "$(id -u)" -ne 0 ] || skip "root lee cualquier fichero"
  write_fx .opencode/plugins/b.ts 'const ok = 1;'
  mkdir -p "$FX/tests/baselines"
  printf '.opencode/plugins/b.ts\texecSync(cmd);\n' > "$FX/tests/baselines/lint-execsync-cadena.tsv"
  chmod 000 "$FX/tests/baselines/lint-execsync-cadena.tsv"
  run bash "$LINT" --root "$FX"
  chmod 644 "$FX/tests/baselines/lint-execsync-cadena.tsv"
  [ "$status" -eq 2 ]
  [[ "$output" == *"lista base"* ]]
}

# ── Literales de regex con comillas (defecto D4, L8/L11) ───────────────

@test "D4: regex con acento grave o comilla no oculta las llamadas siguientes" {
  write_fx .opencode/plugins/x.ts $'const re = /`/g;\nexecSync(`rm ${x}`);'
  write_fx .opencode/plugins/y.ts $'const q = s.replace(/[\'"]/g, "");execSync(cmd);'
  write_fx .opencode/plugins/z.ts $'if (/\\/`/.test(s)) return;\nexec(cmd);'
  write_fx .opencode/plugins/v.ts $'const r = /[/`]/;\nexecSync(cmd);'
  write_fx .opencode/plugins/u.ts $'function f(s) { return /`/.test(s); }\nexecSync(cmd);'
  write_fx .opencode/plugins/t.ts $'const r = a / b; execSync(cmd); const s = c / d;'
  write_fx .opencode/plugins/s.ts $'const r = c++ / 2;\nexecSync(cmd);\nconst s = 1 / 3;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/s.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/v.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/u.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/t.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/x.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/y.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/z.ts:2:"* ]]
}

@test "D4: la división no se toma por regex y exec( dentro de una regex no cuenta" {
  write_fx .opencode/plugins/w.ts $'const r = a / b / c;\nconst t = (x) / 2; const msg = "execSync(cmd)";\nconst rx = /usa execSync (cmd) o exec (y)/i;\nexecFileSync("git", [a / 2, b]);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 0 ]
}

@test "D4b/M31-M32: ++, -- y </ de JSX no abren regex aunque haya otra / en la línea" {
  write_fx .opencode/plugins/t.tsx 'const row = <tr><td>{r.a}</td><td>{execSync(`cat ${f}`)}</td></tr>;'
  write_fx .opencode/plugins/i.tsx 'const html = <div>a</div>; execSync(`ls ${x}`); const w = 1 / 2'
  write_fx .opencode/plugins/j.tsx 'const el = <a href="x">t</a>; execSync(`ls ${x}`); q / 2'
  write_fx .opencode/plugins/a.ts 'let c = 0; c++ / 2; execSync(`ls ${x}`); const z = 1 / 3;'
  write_fx .opencode/plugins/l.ts 'x = y-- / 2; execSync(`ls ${x}`); z / 1'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/t.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/i.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/j.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/a.ts:1:"* ]]
  [[ "$output" == *".opencode/plugins/l.ts:1:"* ]]
}

@test "D4b: control multilínea, los mismos casos con la segunda / en otra línea" {
  write_fx .opencode/plugins/t.tsx $'const row = <tr><td>{r.a}</td>\n<td>{execSync(`cat ${f}`)}</td></tr>;'
  write_fx .opencode/plugins/a.ts $'let c = 0; c++ / 2;\nexecSync(`ls ${x}`); const z = 1 / 3;'
  write_fx .opencode/plugins/l.ts $'x = y-- / 2;\nexecSync(`ls ${x}`); z / 1'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/t.tsx:2:"* ]]
  [[ "$output" == *".opencode/plugins/a.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/l.ts:2:"* ]]
}

@test "D4b: tras un + o - binario la regex con acento grave sigue reconocida" {
  write_fx .opencode/plugins/p.ts $'const s = a + /`/.source;\nexecSync(cmd);'
  write_fx .opencode/plugins/m.ts $'const s = a - /`/.lastIndex;\nexecSync(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/p.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/m.ts:2:"* ]]
}

@test "D4b/M32b: un < con espacio antes de la regex sigue abriendo regex" {
  write_fx .opencode/plugins/c.ts $'if (n < /`/.source.length) n = 0;\nexecSync(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/c.ts:2:"* ]]
}

@test "M30: una / en contexto de regex sin cierre en su línea no se cierra en la siguiente" {
  write_fx .opencode/plugins/n.tsx $'const el = <span>/\n{execSync(`ls ${x}`)}\n</span>;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/n.tsx:2:"* ]]
}

@test "D4c/M33: > que cierra una etiqueta JSX no abre regex aunque el texto empiece por /" {
  write_fx .opencode/plugins/a.tsx 'const a = <td>/{execSync(`du ${d}`)}</td>;'
  write_fx .opencode/plugins/c.tsx 'const c = <a href={u}>/{execSync(`cat ${f}`)}</a>;'
  write_fx .opencode/plugins/e.tsx 'const e = <td>/{execSync(`du ${d}`)}/x</td>;'
  write_fx .opencode/plugins/f.tsx 'const f = <><b>x</b>/{execSync(`ls ${x}`)}</>;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/a.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/c.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/e.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/f.tsx:1:"* ]]
}

@test "D4c/M33b: tras un > de comparación o un => la regex con acento grave sigue reconocida" {
  write_fx .opencode/plugins/h.ts $'if (n > /`/.source.length) n = 0;\nexecSync(cmd);'
  write_fx .opencode/plugins/k.ts $'const f = (s) => /`/.test(s);\nexecSync(cmd);'
  write_fx .opencode/plugins/g.ts $'if (a < b && n > /`/.source.length) n = 0;\nexecSync(cmd);'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/h.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/k.ts:2:"* ]]
  [[ "$output" == *".opencode/plugins/g.ts:2:"* ]]
}

@test "D4c/M33c-M33e: => dentro de una etiqueta abre regex; fragmento <>/ y cierre </b>/ son texto" {
  write_fx .opencode/plugins/o.tsx $'const g = <b onClick={() => /`/.test(s)}>x</b>;\nexecSync(cmd);'
  write_fx .opencode/plugins/q.tsx 'const q = <>/{execSync(`ls ${x}`)}</>;'
  write_fx .opencode/plugins/r.tsx 'const r = <p><b>x</b>/{execSync(`ls ${x}`)}</p>;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/o.tsx:2:"* ]]
  [[ "$output" == *".opencode/plugins/q.tsx:1:"* ]]
  [[ "$output" == *".opencode/plugins/r.tsx:1:"* ]]
}

@test "M30 tras D4c: «ruta: /» sin cierre en su línea no se cierra en el </p> de dos líneas después" {
  write_fx .opencode/plugins/v.tsx $'const el = <p>ruta: /\n{execSync(`ls ${x}`)}\n</p>;'
  run bash "$LINT" --root "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/v.tsx:2:"* ]]
}

@test "Informe: la puntuación de la suite base casa con las filas «muere» de la tabla" {
  doc="$REPO_ROOT/docs/evidence/mutacion/pr1716-lint-execsync.md"
  total=$(grep -cE '^\| M[0-9]+[a-z]? \| .* \| (muere|sobrevive) \| (muere|sobrevive) \|$' "$doc")
  muertos=$(grep -cE '^\| M[0-9]+[a-z]? \| .* \| muere \| muere \|$' "$doc")
  [ "$total" -eq 49 ]
  grep -q "suite base ${muertos}/${total} " "$doc"
}
