#!/usr/bin/env bats
# Auditoría externa 4 (org + relación): un fallo por prueba, entradas exactas del hallazgo.
# Ref: scripts/relacion-capture.sh, scripts/relacion-report.sh, scripts/org-registrar.py

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  REG="$REPO_ROOT/scripts/org-registrar.py"
  CAP="$REPO_ROOT/scripts/relacion-capture.sh"
  REP="$REPO_ROOT/scripts/relacion-report.sh"
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMP"
}

valid_entity() {
  cat > "$1" <<'EOF'
---
id: role-aud
type: role
name: "Aud"
status: active
origin: owner
source: human
---
EOF
}

# ── P1: relacion-capture no ejecuta código del texto ─────────────────────────

@test "capture: texto con comillas triples no ejecuta código" {
  payload="x''' + str(__import__('os').system('touch $TMP/MARKER')) + '''"
  run env LEDGER="$TMP/ledger.jsonl" bash "$CAP" feedback_explicito "$payload"
  [ ! -e "$TMP/MARKER" ]
  [ "$status" -eq 0 ]
  run python3 -c "
import json,sys
e=json.loads(open('$TMP/ledger.jsonl').read().splitlines()[-1])
sys.exit(0 if e['texto']==sys.argv[1] else 1)" "$payload"
  [ "$status" -eq 0 ]
}

@test "capture: claim-id y contexto con comillas se guardan literales" {
  printf "it's a 'quoted' context\n" > "$TMP/ctx.txt"
  run env LEDGER="$TMP/ledger.jsonl" bash "$CAP" override "texto con ' y \"" --claim-id "c'1" --contexto "$TMP/ctx.txt"
  [ "$status" -eq 0 ]
  run python3 -c "
import json
e=json.loads(open('$TMP/ledger.jsonl').read().splitlines()[-1])
assert e['claim_id']==\"c'1\", e
assert e['texto']=='texto con \\' y \"', e
assert e['contexto'].startswith(\"it's a 'quoted'\"), e"
  [ "$status" -eq 0 ]
}

# ── P2: propose ──────────────────────────────────────────────────────────────

@test "propose: una entidad inválida no deja copia y sale con 2" {
  printf -- '---\nid: x\ntype: rocket\n---\n' > "$TMP/bad.md"
  run python3 "$REG" propose --file "$TMP/bad.md" --out "$TMP/prop"
  [ "$status" -eq 2 ]
  [ ! -e "$TMP/prop/bad.md" ]
}

@test "propose: rechaza un destino dentro de un repo versionado" {
  valid_entity "$TMP/a.md"
  git init -q "$TMP/repo"
  run python3 "$REG" propose --file "$TMP/a.md" --out "$TMP/repo/proposals"
  [ "$status" -ne 0 ]
  [ ! -e "$TMP/repo/proposals/a.md" ]
}

@test "propose: rechaza un destino que por enlace simbólico cae en un repo" {
  valid_entity "$TMP/a.md"
  git init -q "$TMP/repo"
  ln -s "$TMP/repo" "$TMP/link"
  run python3 "$REG" propose --file "$TMP/a.md" --out "$TMP/link/proposals"
  [ "$status" -ne 0 ]
  [ ! -e "$TMP/repo/proposals/a.md" ]
}

@test "propose: GIT_DIR inválido heredado no abre un destino en repo" {
  valid_entity "$TMP/a.md"
  git init -q "$TMP/repo"
  GIT_DIR="$TMP/no-existe" run python3 "$REG" propose --file "$TMP/a.md" --out "$TMP/repo/proposals"
  [ "$status" -ne 0 ]
  [ ! -e "$TMP/repo/proposals/a.md" ]
}

@test "propose: un destino privado fuera de repos sigue funcionando" {
  valid_entity "$TMP/a.md"
  run python3 "$REG" propose --file "$TMP/a.md" --out "$TMP/prop"
  [ "$status" -eq 0 ]
  [ -f "$TMP/prop/a.md" ]
}

# ── P2: index no sigue enlaces fuera del árbol ───────────────────────────────

@test "index: descarta un enlace simbólico a un Markdown externo" {
  mkdir -p "$TMP/dir" "$TMP/ext"
  valid_entity "$TMP/ext/out.md"
  ln -s "$TMP/ext/out.md" "$TMP/dir/out.md"
  valid_entity "$TMP/dir/in.md"
  sed -i 's/role-aud/role-in/' "$TMP/dir/in.md"
  run python3 "$REG" index --dir "$TMP/dir" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *"role-in"* ]]
  [[ "$output" != *"role-aud"* ]]
}

# Guarda de regresión: ya pasaba contra el padre (rglob no sigue enlaces de directorio); no discrimina.
@test "index: descarta un directorio enlazado hacia fuera" {
  mkdir -p "$TMP/dir" "$TMP/ext"
  valid_entity "$TMP/ext/out.md"
  ln -s "$TMP/ext" "$TMP/dir/sub"
  run python3 "$REG" index --dir "$TMP/dir" --json
  [ "$status" -eq 0 ]
  [[ "$output" != *"role-aud"* ]]
}

# ── P2: query distingue error de vacío ───────────────────────────────────────

@test "query: un grafo con JSON inválido sale distinto de cero" {
  echo '{no json' > "$TMP/g.json"
  run python3 "$REG" query --graph "$TMP/g.json" --what uses_resource --id r
  [ "$status" -ne 0 ]
  [[ "$output" != "[]" ]]
}

@test "query: un grafo ausente sale distinto de cero" {
  run python3 "$REG" query --graph "$TMP/no-existe.json" --what uses_resource --id r
  [ "$status" -ne 0 ]
}

@test "query: una consulta válida sin resultados devuelve [] con 0" {
  echo '{"entities": {}}' > "$TMP/g.json"
  run python3 "$REG" query --graph "$TMP/g.json" --what uses_resource --id r
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

# ── P2: relacion-report usa un solo ledger ───────────────────────────────────

@test "report: LEDGER se respeta y el contenido es el de ese ledger, desde otro cwd" {
  mkdir -p "$TMP/otro"
  printf '%s\n' \
    '{"entry_id":"a","tipo":"override","texto":"uno","ts":"2026-01-01T00:00:00Z"}' \
    '{"entry_id":"b","tipo":"acierto_verificado","texto":"dos","ts":"2026-01-02T00:00:00Z"}' > "$TMP/l.jsonl"
  cd "$TMP/otro"
  run env LEDGER="$TMP/l.jsonl" bash "$REP"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Total entradas: 2"* ]]
  [[ "$output" != *"No hay libro"* ]]
}

@test "report: ledger inexistente indicado por LEDGER dice que no hay libro" {
  run env LEDGER="$TMP/no.jsonl" bash "$REP"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No hay libro"* ]]
}
