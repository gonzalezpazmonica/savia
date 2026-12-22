#!/usr/bin/env bats
# Ref: Labs L23 — apertura de cúpulas N1 por dominio (SaviaDomains)
# Catálogo: docs/domains/savia-domains-catalog.md

SCRIPT="scripts/savia-domains-cupulas.py"

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  GEN="$ROOT_DIR/scripts/savia-domains-cupulas.py"
  CATALOG="$ROOT_DIR/docs/domains/savia-domains-catalog.md"
  VAULT="$ROOT_DIR/vaults/SaviaDomains"
  TMPD="$(mktemp -d)"
}

# El vault real está gitignored: donde no existe (CI, clon limpio) se genera uno temporal.
vault_bajo_prueba() {
  if [[ ! -d "$VAULT" ]]; then
    VAULT="$TMPD/vault-generado"
    "$GEN" --catalog "$CATALOG" --vault "$VAULT" >/dev/null
  fi
}

teardown() {
  rm -rf "$TMPD" 2>/dev/null || true
}

@test "L23: el registro de ejemplo declara una cúpula N1 de dominios con ruta relativa" {
  # El registro real (savia-vaults.domes.json) es local y gitignored: el test usa el ejemplo.
  python3 -c "
import json, os
d=json.load(open('$ROOT_DIR/projects/savia-vaults/savia-vaults.domes.example.json'))
n1=[x for x in d['domes'].values() if x['confidentiality']=='N1']
assert n1, 'sin cúpula N1 en el ejemplo'
assert all(not os.path.isabs(x['path']) for x in d['domes'].values()), d
"
}

@test "L23: el registro real de cúpulas no está versionado (gitignored)" {
  cd "$ROOT_DIR"
  run git ls-files --error-unmatch projects/savia-vaults/savia-vaults.domes.json
  [ "$status" -ne 0 ]
  git check-ignore -q projects/savia-vaults/savia-vaults.domes.json
}

@test "L23: generador existe y crea cúpulas para los 34 dominios del catálogo" {
  # en un vault temporal, sin tocar el real
  mkdir -p "$TMPD/vault"
  "$GEN" --catalog "$CATALOG" --vault "$TMPD/vault" >/dev/null
  n=$(find "$TMPD/vault" -mindepth 2 -name INDEX.md | wc -l)
  [ "$n" -eq 34 ]
}

@test "L23: el generador crea cada cúpula con lifecycle cupula-creada y N1" {
  mkdir -p "$TMPD/vault"
  "$GEN" --catalog "$CATALOG" --vault "$TMPD/vault" >/dev/null
  for f in "$TMPD/vault"/*/*/INDEX.md; do
    grep -q '^lifecycle: cupula-creada$' "$f"
    grep -q '^confidentiality: N1$' "$f"
  done
}

@test "L23: cada cúpula del vault (real o generado) tiene lifecycle válido y N1" {
  vault_bajo_prueba
  # Una cúpula nace cupula-creada y pasa a digerida al procesar su dominio
  # (ej. RBT, docs/domains/savia-domains-catalog.md).
  for f in "$VAULT"/*/*/INDEX.md; do
    grep -qE '^lifecycle: (cupula-creada|digerida)$' "$f"
    grep -q '^confidentiality: N1$' "$f"
  done
}

@test "L23: --check sobre el vault (real o generado) → OK (34 presentes)" {
  # vaults/ está gitignored: solo existe en el checkout local de la operadora.
  vault_bajo_prueba
  "$GEN" --check --catalog "$CATALOG" --vault "$VAULT"
}

@test "L23: CRIT-001 — generador sin red" {
  ! grep -rniE 'http://|https://|requests\.|urllib|boto3|openai|anthropic' "$GEN"
}

@test "L23: missing catalog → exit 2 con error claro, sin traceback" {
  run python3 "$GEN" --catalog "$TMPD/no-existe.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [[ "$output" == *"catálogo no encontrado"* ]]
  [[ "$output" != *"Traceback"* ]]
}

@test "L23: empty catalog (sin dominios) → exit 2" {
  : > "$TMPD/vacio.md"
  run python3 "$GEN" --catalog "$TMPD/vacio.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no se extrajeron dominios"* ]]
}

@test "L23: --check sobre un vault vacío falla (STALE, exit 1)" {
  mkdir -p "$TMPD/empty"
  run python3 "$GEN" --check --catalog "$CATALOG" --vault "$TMPD/empty"
  [ "$status" -eq 1 ]
  [[ "$output" == *"STALE: 34"* ]]
}

@test "L23: idempotente — la segunda generación no crea nada (zero)" {
  python3 "$GEN" --catalog "$CATALOG" --vault "$TMPD/vault" >/dev/null
  run python3 "$GEN" --catalog "$CATALOG" --vault "$TMPD/vault"
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 cúpulas creadas"* ]]
}

@test "L23: invalid argument rejected (exit 2)" {
  run python3 "$GEN" --bogus
  [ "$status" -eq 2 ]
}

# Unit tests over the generator's functions (module has a dash: load by path).
load_gen() {
  python3 -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('gen', '$GEN')
gen = importlib.util.module_from_spec(spec); spec.loader.exec_module(gen)
$1
"
}

@test "L23: parse_catalog extrae 34 dominios con id de 2-3 mayúsculas" {
  run load_gen "
rows = gen.parse_catalog('$CATALOG')
assert len(rows) == 34, len(rows)
assert all(2 <= len(r['id']) <= 3 and r['id'].isupper() for r in rows)
assert {'id', 'category', 'name', 'topics', 'capacity'} <= set(rows[0])
print('ok')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok"* ]]
}

@test "L23: parse_catalog ignora cabecera, separador y filas con id inválido" {
  printf '| ID | Cat | Nombre | Temas |\n|---|---|---|---|\n| abc | X | Y | Z |\n| QQ | Cat | Nombre | Temas |\n' > "$TMPD/mini.md"
  run load_gen "
rows = gen.parse_catalog('$TMPD/mini.md')
assert [r['id'] for r in rows] == ['QQ'], rows
print('ok')"
  [ "$status" -eq 0 ]
}

@test "L23: index_content emite frontmatter N1 cupula-creada y '—' con temas vacíos" {
  run load_gen "
txt = gen.index_content({'id': 'QQ', 'category': 'Cat', 'name': 'Nombre', 'topics': '', 'capacity': ''})
assert 'lifecycle: cupula-creada' in txt and 'confidentiality: N1' in txt
assert 'id: cupula-qq' in txt and '\n—\n' in txt
assert 'T' in gen.iso_now() and gen.iso_now().endswith('Z')
print('ok')"
  [ "$status" -eq 0 ]
}

@test "L23: nonexistent vault path anidado se crea al generar" {
  run python3 "$GEN" --catalog "$CATALOG" --vault "$TMPD/a/b/vault"
  [ "$status" -eq 0 ]
  [ "$(find "$TMPD/a/b/vault" -mindepth 2 -name INDEX.md | wc -l)" -eq 34 ]
}

# ── Clasificación fail-closed del catálogo de entrada (auditoría externa 2026-12-15) ──

mk_catalog() {  # $1 = línea de frontmatter de confidencialidad (vacía = sin ella)
  {
    printf -- '---\ntitle: prueba\n'
    [[ -n "$1" ]] && printf '%s\n' "$1"
    printf -- '---\n\n| ID | Categoría | Dominio | Temas | Capacidad |\n|---|---|---|---|---|\n'
    printf '| QQ | Finanzas | Dominio de prueba | dato-confidencial-7f2c | cap |\n'
  } > "$TMPD/cat.md"
}

@test "L23: catálogo con confidentiality N3 se rechaza y no genera cúpulas N1" {
  mk_catalog 'confidentiality: N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [[ "$output" == *"confidentiality"* ]]
  [ ! -e "$TMPD/vault" ] || [ -z "$(find "$TMPD/vault" -name INDEX.md)" ]
  run grep -rq 'dato-confidencial-7f2c' "$TMPD/vault"
  [ "$status" -ne 0 ]
}

@test "L23: confidentiality duplicada (N1 y luego N3) se rechaza" {
  mk_catalog $'confidentiality: N1\nconfidentiality: N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [[ "$output" == *"confidentiality"* ]]
  [ ! -e "$TMPD/vault" ] || [ -z "$(find "$TMPD/vault" -name INDEX.md)" ]
}

@test "L23: confidentiality duplicada (N3 y luego N1) se rechaza" {
  mk_catalog $'confidentiality: N3\nconfidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
}

@test "L23: confidentiality duplicada con el mismo valor N1 también se rechaza" {
  mk_catalog $'confidentiality: N1\nconfidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
}

@test "L23: clave confidentiality entre comillas dobles duplicada con N3 se rechaza" {
  mk_catalog $'confidentiality: N1\n"confidentiality": N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/vault" ] || [ -z "$(find "$TMPD/vault" -name INDEX.md)" ]
}

@test "L23: clave confidentiality entre comillas simples duplicada con N3 se rechaza" {
  mk_catalog $'confidentiality: N1\n\'confidentiality\': N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
}

@test "L23: clave entrecomillada sola con N3 se rechaza" {
  mk_catalog '"confidentiality": N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
}

@test "L23: clave entrecomillada con N1 es válida y única" {
  mk_catalog '"confidentiality": N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 0 ]
}

@test "L23: catálogo sin confidentiality declarada se rechaza (fail-closed)" {
  mk_catalog ''
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
  [[ "$output" == *"confidentiality"* ]]
  [ ! -e "$TMPD/vault" ] || [ -z "$(find "$TMPD/vault" -name INDEX.md)" ]
}

@test "L23: --check también rechaza un catálogo no N1" {
  mk_catalog 'confidentiality: N3'
  run python3 "$GEN" --check --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 2 ]
}

@test "L23: catálogo con confidentiality N1 explícita genera su cúpula" {
  mk_catalog 'confidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  [ "$status" -eq 0 ]
  [ "$(find "$TMPD/vault" -mindepth 2 -name INDEX.md | wc -l)" -eq 1 ]
}

# ── La clasificación se lee como YAML, no con regex (rediseño tras 3 rondas HOLD) ──

assert_rechazado_sin_indices() {
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/vault" ] || [ -z "$(find "$TMPD/vault" -name INDEX.md)" ]
}

@test "L23: clave duplicada escrita con escape YAML se rechaza" {
  mk_catalog $'confidentiality: N1\n"confidentialit\\x79": N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: clave duplicada con comillas y valor N3 no genera INDEX.md" {
  mk_catalog $'confidentiality: N1\n"confidentiality": N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: clave explícita con interrogante duplicada se rechaza" {
  mk_catalog $'confidentiality: N1\n? confidentiality\n: N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: confidentiality dentro de un bloque literal no cuenta como declaración" {
  mk_catalog $'meta: |\n  confidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: confidentiality anidada en un mapa no cuenta como declaración" {
  mk_catalog $'meta:\n  confidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: valor de otro tipo (lista, número) se rechaza" {
  mk_catalog $'confidentiality: [N1]'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
  mk_catalog $'confidentiality: 1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: un --- sangrado dentro de un bloque literal no cierra el frontmatter" {
  mk_catalog $'confidentiality: N1\nx: |\n  ---\nconfidentiality: N3'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: N1 entrecomillado con espacio final se rechaza" {
  mk_catalog $'confidentiality: "N1 "'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: frontmatter YAML inválido se rechaza" {
  mk_catalog $'confidentiality: N1\nfoo: [sin cerrar'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

@test "L23: frontmatter cuya raíz no es un mapa se rechaza" {
  mk_catalog $'- confidentiality: N1'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
}

# ── CodeQL py/clear-text-logging-sensitive-data (alerta #141 de la PR #1819) ──

@test "L23: el rechazo no vuelca en el log el valor declarado por el catálogo" {
  mk_catalog 'confidentiality: valor-opaco-9b31'
  run python3 "$GEN" --catalog "$TMPD/cat.md" --vault "$TMPD/vault"
  assert_rechazado_sin_indices
  [[ "$output" == *"no acredita confidentiality: N1"* ]]
  [[ "$output" != *"valor-opaco-9b31"* ]]
}
