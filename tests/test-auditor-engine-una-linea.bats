#!/usr/bin/env bats
# Motor del auditor de tests: los @test de una sola línea son unidades como las demás.
# Ref: docs/specs/SE-456-test-vacuity-evidence-criteria.spec.md
# Ref: docs/evidence/test-auditor-una-linea.md (lección L8: un detector que oculta los tests que debía analizar)

set -uo pipefail

ENGINE="scripts/test-auditor-engine.py"
# SCRIPT no se usa en los tests: es la declaración de objetivo que lee find_target() del auditor
# (solo reconoce SCRIPT= o HOOK=). Sin ella, el auditor no asocia este fichero al motor.
SCRIPT="scripts/test-auditor-engine.py"

# Ficheros cuyo `grep -cE '^@test '` no es el número real de tests, por razones ajenas al motor.
# Formato: ruta<TAB>motivo. Cualquier otra discrepancia hace fallar el invariante.
EXCLUDED_COUNT=$'tests/structure/test-se404-g13-v2.bats\tun @test generado dentro de un heredoc (cat > … <<\'T\') que grep cuenta y no es un test del fichero'$'\ntests/test-mutation-audit-git.bats\ttres @test de la suite de prueba generada dentro de un heredoc (cat > … <<\'EOF\') que grep cuenta y no son tests del fichero'

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  cd "$REPO_ROOT"
  FX="$(mktemp -d)"
  mkdir -p "$FX/tests"
}

teardown() {
  rm -rf "$FX"
}

# Unidades @test que entrega test_blocks() (sin setup()/setup_file()).
units() {
  python3 - "$REPO_ROOT/$ENGINE" "$1" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("engine", sys.argv[1])
e = importlib.util.module_from_spec(spec); spec.loader.exec_module(e)
c = open(sys.argv[2], encoding="utf-8", errors="replace").read()
print(sum(1 for name, _ in e.test_blocks(c) if name not in ("setup()", "setup_file()")))
PY
}

# Hallazgos de vacuidad como "tipo línea" ordenados.
vac_kinds() {
  python3 "$ENGINE" "$1" "$FX" | python3 -c "import json,sys; print(' '.join(sorted(v['kind'] for v in json.load(sys.stdin)['vacuity'])))"
}

@test "safety: el test declara set -uo pipefail y el motor existe" {
  grep -q '^set -uo pipefail' "$BATS_TEST_FILENAME"
  [ -f "$ENGINE" ]
}

@test "dos @test de una línea y uno normal dan 3 unidades" {
  printf '%s\n' \
    '#!/usr/bin/env bats' \
    '@test "existe" { [[ -f "$F" ]]; }' \
    '@test "sintaxis" { run bash -n "$F"; [ "$status" -eq 0 ]; }' \
    '@test "normal" {' \
    '  run cat "$F"' \
    '  [ "$status" -eq 0 ]' \
    '}' > "$FX/tests/mixto.bats"
  run units "$FX/tests/mixto.bats"
  [ "$status" -eq 0 ]
  [ "$output" -eq 3 ]
}

@test "el informe del motor dice cuántas unidades ha analizado" {
  printf '%s\n' \
    '#!/usr/bin/env bats' \
    '@test "a" { [[ -f "$F" ]]; }' \
    '@test "b" { true; }' \
    '@test "c" {' \
    '  [ -n "$F" ]' \
    '}' > "$FX/tests/mixto.bats"
  run python3 "$ENGINE" "$FX/tests/mixto.bats" "$FX"
  [ "$status" -eq 0 ]
  n=$(printf '%s' "$output" | python3 -c "import json,sys; print(json.load(sys.stdin)['units_analyzed'])")
  [ "$n" -eq 3 ]
}

@test "aserción anulada con || true en una línea se detecta igual que multilínea" {
  printf '@test "x" { [ "$a" = b ] || true; }\n' > "$FX/tests/una.bats"
  printf '@test "x" {\n  [ "$a" = b ] || true\n}\n' > "$FX/tests/multi.bats"
  run vac_kinds "$FX/tests/multi.bats"
  [ "$output" = "V1" ]
  run vac_kinds "$FX/tests/una.bats"
  [ "$output" = "V1" ]
}

@test "run sin comprobar seguido de true en una línea es V2 como en multilínea" {
  printf '@test "x" { run foo; true; }\n' > "$FX/tests/una.bats"
  printf '@test "x" {\n  run foo\n  true\n}\n' > "$FX/tests/multi.bats"
  run vac_kinds "$FX/tests/multi.bats"
  [ "$output" = "V2" ]
  run vac_kinds "$FX/tests/una.bats"
  [ "$output" = "V2" ]
}

@test "edge: tras una sustitución \$(…) el cuerpo se sigue partiendo y run sin comprobar es V2" {
  printf '@test "x" { out=$(echo x); run foo; true; }\n' > "$FX/tests/una.bats"
  printf '@test "x" {\n  out=$(echo x)\n  run foo\n  true\n}\n' > "$FX/tests/multi.bats"
  run vac_kinds "$FX/tests/multi.bats"
  [ "$output" = "V2" ]
  run vac_kinds "$FX/tests/una.bats"
  [ "$output" = "V2" ]
}

@test "aserción anulada seguida de otra en la misma línea se detecta (V1)" {
  printf '@test "x" { [ "$a" = b ] || true; [ -n "$a" ]; }\n' > "$FX/tests/una.bats"
  run vac_kinds "$FX/tests/una.bats"
  [ "$output" = "V1" ]
}

@test "negative: un @test de una línea correcto no da hallazgos" {
  printf '@test "x" { run bash -n "$F"; [ "$status" -eq 0 ]; }\n' > "$FX/tests/ok.bats"
  run vac_kinds "$FX/tests/ok.bats"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "edge: llaves dentro de cadenas no cierran el cuerpo antes de tiempo" {
  printf '%s\n' \
    '@test "a" { [[ "$output" == *"}"* ]] || true; }' \
    '@test "b" { run echo '\''{ }'\''; [ "$status" -eq 0 ]; }' \
    '@test "c" { [[ "${x}" == "}" ]]; }' > "$FX/tests/llaves.bats"
  run units "$FX/tests/llaves.bats"
  [ "$output" -eq 3 ]
  run vac_kinds "$FX/tests/llaves.bats"
  [ "$output" = "V1" ]
}

@test "edge: cuerpo abierto en la línea del @test y cerrado en otra no se come el siguiente test" {
  printf '%s\n' \
    '@test "a" { run foo' \
    '  [ "$status" -eq 0 ]' \
    '}' \
    '@test "b" { [ "$x" = y ] || true; }' > "$FX/tests/abierto.bats"
  run units "$FX/tests/abierto.bats"
  [ "$output" -eq 2 ]
  run vac_kinds "$FX/tests/abierto.bats"
  [ "$output" = "V1" ]
}

@test "edge: nombre con comillas internas (como lo acepta bats) también es una unidad" {
  printf '@test "genera "$F"" {\n  [ "$a" = b ] || true\n}\n' > "$FX/tests/comillas.bats"
  run units "$FX/tests/comillas.bats"
  [ "$output" -eq 1 ]
  run vac_kinds "$FX/tests/comillas.bats"
  [ "$output" = "V1" ]
}

@test "invariante de conteo: unidades del motor == grep -c '^@test ' en cada .bats de tests/" {
  run python3 - "$REPO_ROOT/$ENGINE" "$EXCLUDED_COUNT" <<'PY'
import importlib.util, os, re, sys
spec = importlib.util.spec_from_file_location("engine", sys.argv[1])
e = importlib.util.module_from_spec(spec); spec.loader.exec_module(e)
excluded = {l.split("\t")[0] for l in sys.argv[2].splitlines() if l.strip()}
n_files, bad = 0, []
for d, _, fs in os.walk("tests"):
    for f in sorted(fs):
        rel = os.path.join(d, f)
        if not f.endswith(".bats") or rel in excluded:
            continue
        n_files += 1
        c = open(rel, encoding="utf-8", errors="replace").read()
        want = len(re.findall(r"(?m)^@test ", c))
        got = sum(1 for name, _ in e.test_blocks(c) if name not in ("setup()", "setup_file()"))
        if want != got:
            bad.append(f"{rel} grep={want} motor={got}")
print(f"ficheros={n_files} discrepancias={len(bad)}")
print("\n".join(sorted(bad)))
sys.exit(1 if bad or n_files < 100 else 0)
PY
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" | head -20; false; }
}

@test "evidencia: las cifras de la prosa y del CHANGELOG son la suma de la tabla de ficheros" {
  run python3 - docs/evidence/test-auditor-una-linea.md CHANGELOG.d/auditor-test-una-linea.md <<'PY'
import re, sys
ev = open(sys.argv[1], encoding="utf-8").read()
cl = open(sys.argv[2], encoding="utf-8").read()
rows = re.findall(r"(?m)^\| `tests/[^`]+` \| (\d+) \| (\d+) \|", ev)
a = sum(int(r[0]) for r in rows); b = sum(int(r[1]) for r in rows); n = len(rows)
want = [
    (f"Unidades analizadas: {a} → {b} (+{b - a})", ev),
    (f"fallan **{n} ficheros** ({a} unidades analizadas frente a {b} `@test`)", ev),
    (f"Los {b - a} tests que ahora se ven", ev),
    (f"invisibles {b - a} tests en {n} ficheros", cl),
]
miss = [w for w, txt in want if w not in txt]
print(f"tabla: ficheros={n} antes={a} despues={b}")
print("\n".join(f"falta: {w}" for w in miss))
sys.exit(1 if miss or n == 0 else 0)
PY
  [ "$status" -eq 0 ] || { printf '%s\n' "$output"; false; }
}

@test "invariante: cada exclusión tiene motivo y sigue siendo necesaria" {
  while IFS=$'\t' read -r rel why; do
    [ -n "$why" ]
    [ -f "$rel" ]
    [ "$(grep -cE '^@test ' "$rel")" != "$(units "$rel")" ]
  done <<< "$EXCLUDED_COUNT"
}
