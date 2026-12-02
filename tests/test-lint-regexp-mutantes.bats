#!/usr/bin/env bats
# Ref: lección L12 (prohibido `new RegExp(` con entrada no escapada) y L15
# (tests que no discriminan). Auditoría de mutación de #1708.
# Ref: scripts/lint-regexp-dinamico.sh · docs/evidence/mutacion/pr1708-1717-lints.md
# Cada test mata al menos un mutante (Rnn) que la suite de #1708 dejaba vivo:
# con el mutante, el lint deja pasar un caso nuevo y dice 0 (L8).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$REPO_ROOT/scripts/lint-regexp-dinamico.sh"
  FX="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FX/.opencode/plugins" "$FX/scripts/opencode-plugin" "$FX/projects/demo/src" "$FX/tests/baselines"
}

write_fx() { printf '%s\n' "$2" > "$FX/$1"; }
base_fx() { printf '%s\n' "$@" > "$FX/tests/baselines/lint-regexp-dinamico.tsv"; }
lint() { run bash "$LINT" --root "$FX"; }

@test "R01: plantilla con \${x} sin escapar junto a una escapada sale 1" {
  write_fx .opencode/plugins/t.ts 'const rx = new RegExp(`^${escapeRegExp(a)}-${b}$`);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/t.ts:1:"* ]]
}

@test "R02: concatenación literal + escapada + variable sale 1" {
  write_fx .opencode/plugins/c.ts 'const rx = new RegExp("^" + escapeRegExp(a) + b);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"nuevos: 1"* ]]
}

@test "R03: una llamada que no es de escape (String(x), f(x)) sale 1" {
  write_fx .opencode/plugins/f.ts $'const a = new RegExp(String(x));\nconst b = new RegExp(trim(x), "g");'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"f.ts:1:"* && "$output" == *"f.ts:2:"* ]]
}

@test "R04: unescapeRegExp(x) no es escapeRegExp: sale 1" {
  write_fx .opencode/plugins/u.ts 'const rx = new RegExp(unescapeRegExp(x));'
  lint
  [ "$status" -eq 1 ]
}

@test "R05: escapeRegExp(a) || b no está escapado entero: sale 1" {
  write_fx .opencode/plugins/o.ts 'const rx = new RegExp(escapeRegExp(a) || b);'
  lint
  [ "$status" -eq 1 ]
}

@test "R07/R08: .mjs, .cjs, .jsx y .tsx se analizan" {
  for ext in mjs cjs jsx tsx; do
    write_fx "projects/demo/src/m.$ext" 'const rx = new RegExp(x);'
  done
  lint
  [ "$status" -eq 1 ]
  for ext in mjs cjs jsx tsx; do
    [[ "$output" == *"projects/demo/src/m.$ext:1:"* ]]
  done
  [[ "$output" == *"ficheros analizados: 4 "* ]]
}

@test "R09: la lista base no casa por prefijo del texto" {
  write_fx .opencode/plugins/b.ts 'const rx = new RegExp(userInput);'
  base_fx $'.opencode/plugins/b.ts\tconst rx = new RegExp(user'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"b.ts:1:const rx = new RegExp(userInput);"* ]]
}

@test "R10: una entrada de la lista base no cubre otro texto del mismo fichero" {
  write_fx .opencode/plugins/b.ts 'const rx = new RegExp(nuevo);'
  base_fx $'.opencode/plugins/b.ts\tconst rx = new RegExp(viejo);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"b.ts:1:const rx = new RegExp(nuevo);"* ]]
}

@test "R11: una entrada de la lista base no cubre el mismo texto en otro fichero" {
  # a.ts ya no tiene el caso; el mismo texto aparece en z.ts: es nuevo.
  write_fx .opencode/plugins/a.ts 'const ok = 1;'
  write_fx .opencode/plugins/z.ts 'const rx = new RegExp(x);'
  base_fx $'.opencode/plugins/a.ts\tconst rx = new RegExp(x);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".opencode/plugins/z.ts:1:"* ]]
  [[ "$output" == *"AVISO"*"a.ts"* ]]
}

@test "R12: una entrada de la lista base cubre una sola aparición" {
  write_fx .opencode/plugins/d.ts $'const rx = new RegExp(x);\nconst rx = new RegExp(x);'
  base_fx $'.opencode/plugins/d.ts\tconst rx = new RegExp(x);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"d.ts:2:const rx = new RegExp(x);"* ]]
  [[ "$output" == *"en lista base: 1, nuevos: 1"* ]]
}

@test "R15: ficheros con test o spec dentro del nombre (latest.ts, inspector.ts) se analizan" {
  write_fx projects/demo/src/latest.ts 'const rx = new RegExp(x);'
  write_fx projects/demo/src/inspector.ts 'const rx = new RegExp(y);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"latest.ts:1:"* && "$output" == *"inspector.ts:1:"* ]]
}

@test "R16: // dentro de una cadena no es un comentario" {
  write_fx .opencode/plugins/h.ts 'const rx = new RegExp("https://" + host);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"h.ts:1:"* ]]
}

@test "R17: espacio entre RegExp y el paréntesis también cuenta" {
  write_fx .opencode/plugins/s.ts $'const a = new RegExp (x);\nconst b = RegExp\t(y);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"s.ts:1:"* && "$output" == *"s.ts:2:"* ]]
}

@test "R18: String.raw con interpolación sin escapar sale 1" {
  write_fx .opencode/plugins/r.ts 'const rx = new RegExp(String.raw`^${x}\d+$`);'
  lint
  [ "$status" -eq 1 ]
}

@test "R19: un literal regex seguido de más expresión no es un literal" {
  write_fx .opencode/plugins/l.ts 'const rx = new RegExp(/a/.source.replace("a", x));'
  lint
  [ "$status" -eq 1 ]
}

@test "R20: new globalThis.RegExp(x) y window.RegExp(x) salen 1" {
  write_fx .opencode/plugins/g.ts $'const a = new globalThis.RegExp(x);\nconst b = window.RegExp(y);\nconst c = obj.escapeRegExp(z);'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"g.ts:1:"* && "$output" == *"g.ts:2:"* ]]
  [[ "$output" != *"g.ts:3:"* ]]
  [[ "$output" == *"RegExp dinámicos: 2 "* ]]
}

@test "negativo: escapadas y literales en todas las formas salen 0" {
  write_fx .opencode/plugins/ok.ts $'const a = new RegExp(`^${escapeRegExp(a)}-${_.escapeRegExp(b)}$`);\nconst b = new RegExp("https://" + escapeRegex(h));\nconst c = new RegExp (/ab/);\nconst d = new globalThis.RegExp("x");'
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"RegExp dinámicos: 0 "* ]]
}
