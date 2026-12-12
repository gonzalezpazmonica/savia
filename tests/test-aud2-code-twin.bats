#!/usr/bin/env bats
# Auditoría externa 2 de Code Twin (SPEC-190): PII en anonimización, sync-check
# vacío, confinamiento de symlinks y rutas absolutas en el CTF generado.

setup() {
  R="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  T="$(mktemp -d)"
  mkdir -p "$T/src/domain"
  cat > "$T/src/domain/a.md" <<'MD'
---
module_id: Alpha
layer: domain
version: 1.0.0
last_sync: 2026-12-01
token_budget: 100
depends_on: []
provides:
  - go
stale_after_days: 30
status: STABLE
---
# Alpha
Contacto: maria.lopez@clientereal.es
MD
  mkdir -p "$T/src/seeds"
  echo '{"email":"juan.perez@clientereal.es","name":"Juan"}' > "$T/src/seeds/u.jsonl"
  printf 'Acme\n' > "$T/names.txt"
}

teardown() { rm -rf "$T"; }

@test "anonymize falla si la lista de nombres no existe" {
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/nope.txt"
  [ "$status" -eq 2 ]
}

@test "anonymize falla si la lista de nombres está vacía" {
  : > "$T/empty.txt"
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/empty.txt"
  [ "$status" -eq 2 ]
}

@test "anonymize elimina correos de los Markdown" {
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/names.txt"
  [ "$status" -eq 0 ]
  run grep -c 'clientereal' "$T/out/domain/a.md"
  [ "$output" = "0" ]
}

@test "anonymize elimina correos de los jsonl copiados" {
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/names.txt"
  [ "$status" -eq 0 ]
  run grep -c 'clientereal' "$T/out/seeds/u.jsonl"
  [ "$output" = "0" ]
}

@test "anonymize rechaza ficheros de formato no reconocido" {
  printf '\x00\x01bin' > "$T/src/seeds/blob.bin"
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/names.txt"
  [ "$status" -eq 2 ]
}

@test "anonymize no escribe a través de un symlink de salida" {
  mkdir -p "$T/out" "$T/outside"
  ln -s "$T/outside" "$T/out/domain"
  run bash "$R/scripts/code-twin-anonymize.sh" "$T/src" "$T/out" --anon-list "$T/names.txt"
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$T/outside")" ]
}

@test "lint rechaza un CTF con correo real" {
  run bash "$R/scripts/code-twin-lint.sh" "$T/src/domain/a.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"PII"* ]]
}

@test "sync-check falla con un directorio vacío" {
  mkdir "$T/empty"
  run bash "$R/scripts/code-twin-sync-check.sh" "$T/empty"
  [ "$status" -eq 2 ]
}

@test "sync-check falla con un .md sin metadatos" {
  mkdir "$T/bad"; echo "# nada" > "$T/bad/x.md"
  run bash "$R/scripts/code-twin-sync-check.sh" "$T/bad"
  [ "$status" -eq 2 ]
}

@test "load no sigue un symlink que escapa del twin" {
  mkdir -p "$T/twin" "$T/outside"
  cp "$T/src/domain/a.md" "$T/outside/leak.md"
  ln -s "$T/outside/leak.md" "$T/twin/leak.md"
  run bash "$R/scripts/code-twin-load.sh" Alpha --twin "$T/twin"
  [ "$status" -ne 0 ]
  [[ "$output" != *"maria.lopez"* ]]
}

@test "extract no escribe a través de un symlink de salida" {
  mkdir -p "$T/proj/src" "$T/o" "$T/outside"
  cat > "$T/proj/src/svc.py" <<'PY'
class Svc:
    def run(self):
        return 1
PY
  for l in domain application infrastructure api frontend cross-cutting meta; do ln -s "$T/outside" "$T/o/$l"; done
  run python3 "$R/scripts/code-twin-extract.py" --src "$T/proj/src" --out "$T/o" --lang python
  [ -z "$(ls -A "$T/outside")" ]
}

@test "generate no incrusta la ruta absoluta de origen" {
  cat > "$T/svc.py" <<'PY'
class Svc:
    def run(self):
        return 1
PY
  run python3 "$R/scripts/code-twin-generate.py" --file "$T/svc.py" --output "$T/g"
  [ "$status" -eq 0 ]
  run grep -rc "$T" "$T/g"
  [[ "$output" != *":1"* && "$output" != *":2"* ]]
}

@test "r1-P1: sync-check sobre un scaffold recién creado por init no falla por README" {
  mkdir -p "$T/proj"
  run bash "$R/scripts/code-twin-init.sh" "$T/proj"
  [ "$status" -eq 0 ]
  run bash "$R/scripts/code-twin-sync-check.sh" "$T/proj/code-twin" --json
  [ "$status" -ne 2 ]
  [[ "$output" != *"README.md"* ]]
}

@test "r1-P2: db/ con frontmatter roto falla en sync-check" {
  mkdir -p "$T/tw/db"
  cp "$T/src/domain/a.md" "$T/tw/a.md"
  printf -- '---\ntitle: roto\n---\n# schema\n' > "$T/tw/db/schema.md"
  run bash "$R/scripts/code-twin-sync-check.sh" "$T/tw" --today 2026-12-02
  [ "$status" -eq 2 ]
  [[ "$output" == *"db/schema.md"* ]]
}

@test "r1-P2: db/ sin frontmatter (doc de esquema) se exime" {
  mkdir -p "$T/tw/db"
  cp "$T/src/domain/a.md" "$T/tw/a.md"
  printf '# schema\ntabla x\n' > "$T/tw/db/schema.md"
  run bash "$R/scripts/code-twin-sync-check.sh" "$T/tw" --today 2026-12-02
  [ "$status" -eq 0 ]
}
