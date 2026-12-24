#!/usr/bin/env bats
# SE-466 S3/S4 (AC5) — la CI de dependencias bloquea de verdad: sin `|| true` ni
# continue-on-error, con el gate OSV y su línea base, acciones por SHA y permisos mínimos.
# Acotado al job dependency-audit de ci.yml y a dependency-audit.yml.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
CI="$ROOT/.github/workflows/ci.yml"
DA="$ROOT/.github/workflows/dependency-audit.yml"
GATE='osv-lockfile-audit.py --fail-on high --baseline docs/security/osv-baseline.json'

# Imprime el bloque del job $2 (clave a 2 espacios bajo jobs:) del workflow $1.
job_block() {
  awk -v job="  $2:" '
    $0 == job { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit }
    on { print }' "$1"
}

@test "AC5: el job dependency-audit de ci.yml existe" {
  run job_block "$CI" dependency-audit
  [ -n "$output" ]
}

@test "AC5: el job dependency-audit de ci.yml no lleva || true ni continue-on-error" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit | grep -nE '\|\|[[:space:]]*true|continue-on-error'"
  [ "$status" -ne 0 ]
}

@test "AC5: dependency-audit.yml no lleva || true ni continue-on-error" {
  run grep -nE '\|\|[[:space:]]*true|continue-on-error' "$DA"
  [ "$status" -ne 0 ]
}

@test "S3: el job dependency-audit de ci.yml ejecuta el gate OSV con la línea base" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"$GATE"* ]]
}

@test "S4: dependency-audit.yml ejecuta el gate OSV con la línea base" {
  run grep -F "$GATE" "$DA"
  [ "$status" -eq 0 ]
}

@test "S4: dependency-audit.yml ya no audita objetivos inexistentes" {
  run grep -nE 'scripts/requirements\.txt|\.opencode/package\.json|pip-audit -r' "$DA"
  [ "$status" -ne 0 ]
}

@test "permisos mínimos: dependency-audit.yml solo lee contenido" {
  run grep -nE '^[[:space:]]*(contents|actions|checks|issues|pull-requests|packages|id-token|security-events|statuses|deployments|pages):[[:space:]]*write' "$DA"
  [ "$status" -ne 0 ]
  run grep -nE '^permissions:[[:space:]]*$' "$DA"
  [ "$status" -eq 0 ]
  run grep -nE '^[[:space:]]+contents:[[:space:]]*read' "$DA"
  [ "$status" -eq 0 ]
}

@test "permisos mínimos: el job de ci.yml declara contents: read y nada de write" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"contents: read"* ]]
  [[ "$output" != *": write"* ]]
}

@test "checkout sin credenciales persistidas en ambos" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"persist-credentials: false"* ]]
  run grep -F "persist-credentials: false" "$DA"
  [ "$status" -eq 0 ]
}

@test "acciones fijadas por SHA de 40 hex en ambos" {
  run bash -c "{ $(declare -f job_block); job_block '$CI' dependency-audit; cat '$DA'; } \
    | grep -E '^[[:space:]]*-?[[:space:]]*uses:' \
    | grep -vE 'uses:[[:space:]]*[^[:space:]#]+@[0-9a-f]{40}([[:space:]]|$)'"
  [ "$status" -ne 0 ]
}

@test "caso negativo: el BATS detecta || true en un job de fixture" {
  tmp="$BATS_TEST_TMPDIR/ci.yml"
  printf 'jobs:\n  dependency-audit:\n    steps:\n      - run: npm audit || true\n  otro:\n    steps: []\n' > "$tmp"
  run bash -c "$(declare -f job_block); job_block '$tmp' dependency-audit | grep -nE '\|\|[[:space:]]*true|continue-on-error'"
  [ "$status" -eq 0 ]
}

# Ejecuta el `run:` real del paso del gate en un repo de juguete: la rama destino trae un gate que sale
# $1 y el árbol de trabajo (la PR) uno que sale $2. $1 = «-»: la rama destino no trae el gate.
run_step_gate() {
  local R="$BATS_TEST_TMPDIR/repo" T="$BATS_TEST_TMPDIR/runner"
  mkdir -p "$R/scripts" "$T"
  python3 -I -c 'import sys,yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["dependency-audit"]["steps"]
print(next(s["run"] for s in steps if s.get("name", "").startswith("Gate OSV")))' "$CI" > "$T/step.sh"
  git -C "$R" init -q
  : > "$R/README"
  [ "$1" = "-" ] || printf 'import sys\nprint("gate-destino"); sys.exit(%s)\n' "$1" > "$R/scripts/osv-lockfile-audit.py"
  git -C "$R" add -A
  git -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m destino
  git -C "$R" fetch -q . HEAD
  mkdir -p "$R/scripts"
  printf 'import sys\nprint("gate-pr"); sys.exit(%s)\n' "$2" > "$R/scripts/osv-lockfile-audit.py"
  (cd "$R" && RUNNER_TEMP="$T" bash -e "$T/step.sh")
}

@test "el gate de la PR es el de la rama destino: la copia de la PR no cambia un bloqueo" {
  run run_step_gate 1 0
  [ "$status" -eq 1 ]
  [[ "$output" == *"gate-destino"* ]]
  [[ "$output" != *"gate-pr"* ]]
}

@test "el gate de la rama destino en verde pasa aunque la copia de la PR falle" {
  run run_step_gate 0 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"gate-destino"* ]]
}

@test "sin gate en la rama destino falla cerrado y no usa el de la PR" {
  run run_step_gate - 0
  [ "$status" -ne 0 ]
  [[ "$output" != *"gate-pr"* ]]
}

@test "la línea base versionada existe y es JSON con lista de excepciones" {
  run python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d["exceptions"], list)' \
    "$ROOT/docs/security/osv-baseline.json"
  [ "$status" -eq 0 ]
}

# --- AC3/AC4 por CLI (solo stdlib: la CI ejecuta BATS, no los .py de pytest) ---
gate_fixture() {
  G="$BATS_TEST_TMPDIR/g"; mkdir -p "$G"
  printf 'pillow==9.0.0\n' > "$G/requirements.txt"
  printf '{"batch":{"results":[{"vulns":[{"id":"%s"}]}]},"vulns":{"%s":{"id":"%s","aliases":[]%s}}}' \
    "$1" "$1" "$1" "$2" > "$G/off.json"
  printf '{"version":1,"exceptions":[%s]}' "$3" > "$G/base.json"
}
run_gate() {
  python3 -I "$ROOT/scripts/osv-lockfile-audit.py" --root "$G" --lockfile requirements.txt \
    --offline "$G/off.json" --fail-on high --baseline "$G/base.json" --today 2026-11-28 "$@"
}
HIGH_SEV=',"severity":[{"type":"CVSS_V3","score":"CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:N/A:N"}]'

@test "AC3 CLI: aviso alto fuera de la línea base sale 1 y lo nombra" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" ""
  run run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOQUEA GHSA-aaaa-bbbb-cccc"* ]]
}

@test "AC3 CLI: el mismo aviso con excepción vigente sale 0" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","ecosystem":"PyPI","package":"pillow","version":"9.0.0","motivo":"no alcanzable: test","caduca":"2027-01-31"}'
  run run_gate
  [ "$status" -eq 0 ]
}

@test "AC3 CLI: aviso sin severidad fuera de la línea base sale 1" {
  gate_fixture RUSTSEC-2024-0001 "" ""
  run run_gate
  [ "$status" -eq 1 ]
}

@test "excepción caducada vuelve a bloquear (CLI)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","ecosystem":"PyPI","package":"pillow","version":"9.0.0","motivo":"no alcanzable: test","caduca":"2026-11-27"}'
  run run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"CADUCADA"* ]]
}

@test "AC4 CLI: excepción sin motivo falla cerrado (2)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","caduca":"2027-01-31"}'
  run run_gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"falla cerrado"* ]]
}

# --- Revisión (HOLD revisora-sonora-depgate): P1-1, P1-2, P2-1 ---

@test "P1-2 CLI: motivo sin prefijo de la spec falla cerrado (2)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","motivo":"x","caduca":"2027-01-31"}'
  run run_gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"motivo"* ]]
}

@test "P1-2 CLI: caducidad en 9999 falla cerrado (2)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","motivo":"no alcanzable: test","caduca":"9999-12-31"}'
  run run_gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"caduca"* ]]
}

@test "P1-2 CLI: el ratchet bloquea una excepción nueva respecto a la base de git y lo dice" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","ecosystem":"PyPI","package":"pillow","version":"9.0.0","motivo":"no alcanzable: test","caduca":"2027-01-31"}'
  git -C "$G" init -q
  git -C "$G" add -A
  git -C "$G" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m base
  printf '{"version":1,"exceptions":[{"id":"GHSA-aaaa-bbbb-cccc","ecosystem":"PyPI","package":"pillow","version":"9.0.0","motivo":"no alcanzable: test","caduca":"2027-01-31"},{"id":"GHSA-zzzz-zzzz-zzzz","ecosystem":"PyPI","package":"pillow","version":"9.0.0","motivo":"no alcanzable: otro","caduca":"2027-01-31"}]}' > "$G/base.json"
  run run_gate --ratchet-base HEAD
  [ "$status" -eq 1 ]
  [[ "$output" == *"EXCEPCIÓN NUEVA GHSA-zzzz-zzzz-zzzz"* ]]
  [[ "$output" == *"requiere revisión humana"* ]]
}

@test "P1-2: el job de ci.yml pasa el ratchet contra main en las PR" {
  run job_block "$CI" dependency-audit
  [[ "$output" == *"--ratchet-base"* ]]
  [[ "$output" == *"git fetch"* ]]
}

# Contrato cambiado el 2026-12-05: el 2026-11-28 había 143 avisos altos; las subidas de versión
# corrigieron 103 y quedan 40 vigentes (medido con el gate OSV). La línea base ya no cubre los 143:
# cada excepción vigente debe ser uno de aquellos 143 (nada inventado) y sin duplicados.
# Comprueba la foto del 2026-11-28 sobre la línea base $1 (por defecto la versionada).
foto_base() {
  python3 -I -c '
import importlib.util, json, sys, tempfile, os
from datetime import date
ids = {l.strip() for l in open(sys.argv[2]) if l.strip() and not l.startswith("#")}
exc = json.load(open(sys.argv[1]))["exceptions"]
lista = [e["id"] for e in exc]
base = set(lista)
# Avisos publicados después del 2026-11-28 (p. ej. orjson, #1810) no pueden estar en la foto:
# se admiten solo con alcance por lockfile (nunca global) y con una caducidad. El formato real lo
# decide el validador del gate (load_baseline: caduca AAAA-MM-DD con tope, lockfiles = lista no
# vacía de rutas canónicas existentes), no un chequeo de «truthy» duplicado aquí.
s = importlib.util.spec_from_file_location("g", sys.argv[3]); g = importlib.util.module_from_spec(s); s.loader.exec_module(g)
ajenas = [e for e in exc if e["id"] not in ids]
ajenos = sorted(e["id"] for e in ajenas if "lockfiles" not in e or "caduca" not in e)
malos = []
for e in ajenas:
    if e["id"] in ajenos:
        continue
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "una.json")
        json.dump({"version": 1, "exceptions": [e]}, open(p, "w"))
        try:
            g.load_baseline(p, today=date(2026, 12, 5), root=sys.argv[4])
        except g.AuditError as exc_:
            malos.append(e["id"])
            print(exc_)
ajenos = sorted(ajenos + malos)
print(len(ids), len(lista), "ajenos:", ajenos[:5])
sys.exit(1 if len(ids) != 143 or ajenos or len(lista) != len(base) or not lista else 0)' \
    "${1:-$ROOT/docs/security/osv-baseline.json}" "$ROOT/tests/fixtures/se466-osv-bloqueantes-20261128.txt" \
    "$ROOT/scripts/osv-lockfile-audit.py" "$ROOT"
}

# Copia la línea base versionada a $BATS_TEST_TMPDIR/mut.json añadiendo una excepción válida ajena
# a la foto (la línea base puede no tener ninguna) y cambiando en ella el campo $1 al valor JSON $2
# (o quitándolo si $2 es «-»). Sin $1, la añade sin mutar.
mutar_ajena() {
  python3 -I -c '
import json, sys
campo, valor, src, fot, dst = sys.argv[1:6]
ids = {l.strip() for l in open(fot) if l.strip() and not l.startswith("#")}
d = json.load(open(src))
e = {"id": "GHSA-aaaa-bbbb-cccc", "motivo": "sin versión corregida: ajena de prueba",
     "caduca": "2026-12-31", "lockfiles": ["projects/savia-sonora/app/uv.lock"],
     "ecosystem": "PyPI", "package": "pillow", "version": "9.0.0"}
assert e["id"] not in ids
d["exceptions"].append(e)
if not campo:
    pass
elif valor == "-":
    e.pop(campo)
else:
    e[campo] = json.loads(valor)
json.dump(d, open(dst, "w"))' "${1:-}" "${2:-}" "$ROOT/docs/security/osv-baseline.json" \
    "$ROOT/tests/fixtures/se466-osv-bloqueantes-20261128.txt" "$BATS_TEST_TMPDIR/mut.json"
}

@test "P1-1: la línea base versionada es un subconjunto sin duplicados de los 143 avisos del 2026-11-28" {
  run foto_base
  [ "$status" -eq 0 ]
}

@test "P1-1 control: una excepción ajena acotada y con caducidad pasa la foto" {
  mutar_ajena
  run foto_base "$BATS_TEST_TMPDIR/mut.json"
  [ "$status" -eq 0 ]
}

@test "P1-1 mutación: una excepción ajena con lockfiles mal formado (\"x\") no pasa la foto" {
  mutar_ajena lockfiles '"x"'
  run foto_base "$BATS_TEST_TMPDIR/mut.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"«lockfiles» debe ser una lista"* ]]
}

@test "P1-1 mutación: una excepción ajena con caduca mal formada (\"x\") no pasa la foto" {
  mutar_ajena caduca '"x"'
  run foto_base "$BATS_TEST_TMPDIR/mut.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"«caduca» debe ser AAAA-MM-DD"* ]]
}

@test "P1-1 mutación: una excepción ajena sin lockfiles (global) no pasa la foto" {
  mutar_ajena lockfiles -
  run foto_base "$BATS_TEST_TMPDIR/mut.json"
  [ "$status" -ne 0 ]
  # Rechazada por el filtro de alcance y caducidad; el validador no tiene nada que objetar.
  [[ "$output" == *"ajenos: ['GHSA-aaaa-bbbb-cccc']"* ]]
  [[ "$output" != *"excepción GHSA-aaaa-bbbb-cccc"* ]]
}

@test "P1-1 mutación: una excepción ajena sin caduca no pasa la foto" {
  mutar_ajena caduca -
  run foto_base "$BATS_TEST_TMPDIR/mut.json"
  [ "$status" -ne 0 ]
  # Rechazada por el filtro de alcance y caducidad; el validador no tiene nada que objetar.
  [[ "$output" == *"ajenos: ['GHSA-aaaa-bbbb-cccc']"* ]]
  [[ "$output" != *"excepción GHSA-aaaa-bbbb-cccc"* ]]
}

@test "P1-1: la línea base versionada pasa la validación estricta del gate" {
  run python3 -I -c '
import importlib.util, sys
from datetime import date
s = importlib.util.spec_from_file_location("g", sys.argv[1]); g = importlib.util.module_from_spec(s); s.loader.exec_module(g)
import json
n = len(json.load(open(sys.argv[2]))["exceptions"])
cargadas = len(g.load_baseline(sys.argv[2], today=date(2026, 12, 5)))
print(cargadas if cargadas == n and n > 0 else -1)' \
    "$ROOT/scripts/osv-lockfile-audit.py" "$ROOT/docs/security/osv-baseline.json"
  [ "$status" -eq 0 ]
  [ "$output" -gt 0 ]
}

@test "P2-1: el CHANGELOG no promete que el check impida fusionar" {
  F="$ROOT/CHANGELOG.d/se466-gate-osv-conectado.md"
  run grep -c "bloquea de verdad" "$F"
  [ "$output" = "0" ]
  grep -q "checks requeridos" "$F"
}
