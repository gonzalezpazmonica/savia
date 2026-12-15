#!/usr/bin/env bats
# Auditoría externa kg-grafo (2026-12-11): export sin filtro, import destructivo,
# pipeline que oculta errores, migrador que certifica índices por nombre.

EXPORT="${BATS_TEST_DIRNAME}/../scripts/kg-export.sh"
PIPELINE="${BATS_TEST_DIRNAME}/../scripts/kg-pipeline.sh"
MIGRATE="${BATS_TEST_DIRNAME}/../scripts/kg-schema-migrate.py"
MIGRATE_CS="${BATS_TEST_DIRNAME}/../scripts/kg-schema-migrate-cs.py"

mkkg() {
  W="$BATS_TEST_TMPDIR/ws"; mkdir -p "$W/output"
  export SAVIA_WORKSPACE_DIR="$W" SAVIA_KG_DB="$W/output/knowledge-graph.db"
  python3 - "$SAVIA_KG_DB" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.executescript("""
CREATE TABLE entities (id INTEGER PRIMARY KEY, name TEXT, type TEXT, project_id TEXT, trust_level INTEGER DEFAULT 50, origin TEXT);
CREATE TABLE relations (id INTEGER PRIMARY KEY, entity_a INTEGER, relation TEXT, entity_b INTEGER);
CREATE TABLE frame_reaffirmations (id INTEGER PRIMARY KEY, task_id TEXT, reason TEXT);
INSERT INTO entities VALUES (1,'PUBLIC_ROW','spec',NULL,50,'public');
INSERT INTO entities VALUES (2,'PRIVATE_N3_CANARY_7F91','spec','private-project',95,'public');
INSERT INTO relations VALUES (1,1,'depends_on',2);
INSERT INTO frame_reaffirmations VALUES (1,'T1','FRAME_CANARY_55');
""")
c.commit()
PY
}

# Descomprime el snapshot a $OUT y vuelca sus cadenas.
snap_text() {
  local s="$W/.savia-kg/graph.db.zst"
  if [[ -f "$s" ]]; then zstd -d -c -q "$s" > "$BATS_TEST_TMPDIR/out.db"
  else gzip -d -c "$W/.savia-kg/graph.db.gz" > "$BATS_TEST_TMPDIR/out.db"; fi
  strings "$BATS_TEST_TMPDIR/out.db"
}

count() { python3 -c "import sqlite3,sys;print(sqlite3.connect(sys.argv[1]).execute(sys.argv[2]).fetchone()[0])" "$1" "$2"; }

@test "export excluye proyectos privados, sus relaciones y tablas no permitidas" {
  mkkg
  run bash "$EXPORT" export --mode fast
  [ "$status" -eq 0 ]
  run snap_text
  [[ "$output" == *PUBLIC_ROW* ]]
  [[ "$output" != *PRIVATE_N3_CANARY_7F91* ]]
  [[ "$output" != *FRAME_CANARY_55* ]]
  [ "$(count "$BATS_TEST_TMPDIR/out.db" 'select count(*) from relations')" -eq 0 ]
}

@test "export con KG_EXPORT_PROJECTS incluye solo los proyectos autorizados" {
  mkkg
  KG_EXPORT_PROJECTS="private-project" run bash "$EXPORT" export --mode fast
  [ "$status" -eq 0 ]
  run snap_text
  [[ "$output" == *PRIVATE_N3_CANARY_7F91* ]]
}

@test "export falla cerrado si la clasificacion (project_id) no existe" {
  mkkg
  python3 - "$SAVIA_KG_DB" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.executescript("DROP TABLE entities; CREATE TABLE entities (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO entities VALUES (1,'SECRET_X');")
c.commit()
PY
  rm -rf "$W/.savia-kg"
  run bash "$EXPORT" export --mode fast
  [ "$status" -ne 0 ]
  [ ! -e "$W/.savia-kg/graph.db.zst" ]
  [ ! -e "$W/.savia-kg/graph.db.gz" ]
}

@test "export falla cerrado si el KG no es SQLite" {
  mkkg
  echo '{"nodes":[]}' > "$SAVIA_KG_DB"
  run bash "$EXPORT" export --mode fast
  [ "$status" -ne 0 ]
}

@test "import corrupto conserva la DB existente y sale con error" {
  mkkg
  before=$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)
  mkdir -p "$W/.savia-kg"
  for ext in gz zst; do
    rm -f "$W/.savia-kg"/graph.db.*
    echo "no_valido" > "$W/.savia-kg/graph.db.$ext"
    run bash "$EXPORT" import
    [ "$status" -ne 0 ]
    [ "$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)" = "$before" ]
  done
}

@test "import de un snapshot descomprimible pero no SQLite conserva la DB" {
  mkkg
  before=$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)
  mkdir -p "$W/.savia-kg"; echo "texto plano" | gzip > "$W/.savia-kg/graph.db.gz"
  run bash "$EXPORT" import
  [ "$status" -ne 0 ]
  [ "$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)" = "$before" ]
}

@test "import con SHA distinto sale con error y conserva la DB" {
  mkkg
  bash "$EXPORT" export --mode fast
  before=$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)
  f=$(ls "$W/.savia-kg"/graph.db.*); printf 'x' >> "$f"
  run bash "$EXPORT" import
  [ "$status" -ne 0 ]
  [ "$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)" = "$before" ]
}

@test "ida y vuelta: import restaura el snapshot valido" {
  mkkg
  bash "$EXPORT" export --mode fast
  rm -f "$SAVIA_KG_DB"
  run bash "$EXPORT" import
  [ "$status" -eq 0 ]
  [ "$(count "$SAVIA_KG_DB" 'select count(*) from entities')" -eq 1 ]
}

@test "pipeline: fichero de entrada inexistente sale con error distinto de la entrada vacia" {
  run bash "$PIPELINE" "$BATS_TEST_TMPDIR/no-existe.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *'"error"'* ]]
  [[ "$output" != *"empty input"* ]]
}

@test "pipeline: si el extractor falla sale con codigo distinto de cero" {
  P="$BATS_TEST_TMPDIR/p"; mkdir -p "$P"; cp "$PIPELINE" "$P/kg-pipeline.sh"
  printf 'import sys\nsys.exit(3)\n' > "$P/kg-extract.py"
  echo "SE-291" > "$P/in.txt"
  run bash "$P/kg-pipeline.sh" "$P/in.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *'"error":"extraction failed"'* ]]
}

@test "pipeline: si el extractor devuelve JSON con error sale con codigo distinto de cero" {
  P="$BATS_TEST_TMPDIR/p"; mkdir -p "$P"; cp "$PIPELINE" "$P/kg-pipeline.sh"
  printf 'print(\x27{"error":"boom"}\x27)\n' > "$P/kg-extract.py"
  echo "SE-291" > "$P/in.txt"
  run bash "$P/kg-pipeline.sh" "$P/in.txt"
  [ "$status" -ne 0 ]
}

@test "kg-extract.py: modo sin ProviderRouter sale con codigo distinto de cero" {
  run bash -c "echo 'SE-291' | python3 '${BATS_TEST_DIRNAME}/../scripts/kg-extract.py' --mode llm"
  [ "$status" -ne 0 ]
  [[ "$output" == *'"error"'* ]]
}

@test "migrate --verify rechaza un indice con el mismo nombre sobre otra columna" {
  D="$BATS_TEST_TMPDIR/m.db"
  python3 "$MIGRATE" --db "$D" >/dev/null
  python3 - "$D" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("DROP INDEX idx_entities_trust")
c.execute("CREATE INDEX idx_entities_trust ON entities(name)")
c.commit()
PY
  run python3 "$MIGRATE" --db "$D" --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *'"valid": false'* ]]
}

@test "migrate no certifica un indice incompatible ya existente" {
  D="$BATS_TEST_TMPDIR/m2.db"
  python3 - "$D" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE entities (id INTEGER PRIMARY KEY, name TEXT, type TEXT)")
c.execute("CREATE INDEX idx_entities_trust ON entities(name)")
c.commit()
PY
  run python3 "$MIGRATE" --db "$D"
  [ "$status" -ne 0 ]
  [[ "$output" == *'"success": false'* ]]
}

@test "migrate-cs --verify rechaza un indice con el mismo nombre sobre otra columna" {
  D="$BATS_TEST_TMPDIR/c.db"
  python3 "$MIGRATE_CS" --db "$D" >/dev/null
  python3 - "$D" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("DROP INDEX idx_frame_reaffirmations_ts")
c.execute("CREATE INDEX idx_frame_reaffirmations_ts ON frame_reaffirmations(reason)")
c.commit()
PY
  run python3 "$MIGRATE_CS" --db "$D" --verify
  [ "$status" -ne 0 ]
  [[ "$output" == *'"valid": false'* ]]
}

@test "migrate: esquema correcto sigue siendo valido e idempotente" {
  D="$BATS_TEST_TMPDIR/ok.db"
  python3 "$MIGRATE" --db "$D" >/dev/null
  run python3 "$MIGRATE" --db "$D"
  [ "$status" -eq 0 ]
  run python3 "$MIGRATE" --db "$D" --verify
  [ "$status" -eq 0 ]
  python3 "$MIGRATE_CS" --db "$D" >/dev/null
  run python3 "$MIGRATE_CS" --db "$D" --verify
  [ "$status" -eq 0 ]
}

# ── Revisión r1: el KG por defecto (project_id NULL) mezcla memoria privada ──

KG="${BATS_TEST_DIRNAME}/../scripts/knowledge-graph.py"

mkreal() {
  # KG construido con knowledge-graph.py build (sin --project) y un HOME falso
  # cuya memory-cache.db lleva un canario.
  W="$BATS_TEST_TMPDIR/ws2"; mkdir -p "$W/output" "$BATS_TEST_TMPDIR/home/.savia"
  export SAVIA_WORKSPACE_DIR="$W" SAVIA_KG_DB="$W/output/knowledge-graph.db"
  python3 - "$BATS_TEST_TMPDIR/home/.savia/memory-cache.db" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE memory_entries (topic_key TEXT, type TEXT, content TEXT)")
c.execute("INSERT INTO memory_entries VALUES ('CANARIO_CACHE_Q8','decision','decide sobre SE-291 con CANARIO_BODY_Z3')")
c.commit()
PY
  HOME="$BATS_TEST_TMPDIR/home" python3 "$KG" build --db "$SAVIA_KG_DB" >/dev/null
}

@test "export del KG construido por defecto no filtra la memoria privada (memory-cache)" {
  mkreal
  [ "$(count "$SAVIA_KG_DB" "select count(*) from entities where name='CANARIO_CACHE_Q8'")" -eq 1 ]
  run bash "$EXPORT" export --mode fast
  [ "$status" -eq 0 ]
  run snap_text
  [[ "$output" != *CANARIO_CACHE_Q8* ]]
  [[ "$output" != *CANARIO_BODY_Z3* ]]
}

@test "export del KG construido por defecto conserva las entidades de fuentes publicas" {
  mkreal
  bash "$EXPORT" export --mode fast
  snap_text >/dev/null
  [ "$(count "$BATS_TEST_TMPDIR/out.db" "select count(*) from entities")" -gt 0 ]
  [ "$(count "$BATS_TEST_TMPDIR/out.db" "select count(*) from entities where name='pm-workspace'")" -eq 1 ]
}

@test "export falla cerrado si hay filas pero no existe la columna origin" {
  mkkg
  python3 - "$SAVIA_KG_DB" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("ALTER TABLE entities DROP COLUMN origin"); c.commit()
PY
  run bash "$EXPORT" export --mode fast
  [ "$status" -ne 0 ]
  [ ! -e "$W/.savia-kg/graph.db.zst" ]
}

@test "export excluye las filas sin procedencia (origin NULL)" {
  mkkg
  python3 - "$SAVIA_KG_DB" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("UPDATE entities SET origin=NULL"); c.commit()
PY
  run bash "$EXPORT" export --mode fast
  [ "$status" -eq 0 ]
  run snap_text
  [[ "$output" != *PUBLIC_ROW* ]]
}

# ── Revisión r1 P2: import no debe pisar en silencio el KG local ──

@test "import no sustituye en silencio un KG local existente: guarda copia .bak" {
  mkkg
  bash "$EXPORT" export --mode fast
  before=$(sha256sum "$SAVIA_KG_DB" | cut -d' ' -f1)
  run bash "$EXPORT" import
  [ "$status" -eq 0 ]
  [ -f "$SAVIA_KG_DB.bak" ]
  [ "$(sha256sum "$SAVIA_KG_DB.bak" | cut -d' ' -f1)" = "$before" ]
  [[ "$output" == *".bak"* ]]
}

# ── Revisión r2 P1: un export fallido no deja un snapshot previo con datos privados ──

@test "export fallido por KG invalido invalida el snapshot previo (zst, gz y meta)" {
  mkkg
  mkdir -p "$W/.savia-kg"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.zst"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.gz"
  echo '{"sha256":"x"}' > "$W/.savia-kg/meta.json"
  echo '{"nodes":[]}' > "$SAVIA_KG_DB"
  run bash "$EXPORT" export --mode fast
  [ "$status" -ne 0 ]
  [ ! -e "$W/.savia-kg/graph.db.zst" ]
  [ ! -e "$W/.savia-kg/graph.db.gz" ]
  [ ! -e "$W/.savia-kg/meta.json" ]
}

@test "export fallido por KG inexistente invalida el snapshot previo" {
  mkkg
  mkdir -p "$W/.savia-kg"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.zst"
  mv "$SAVIA_KG_DB" "$BATS_TEST_TMPDIR/kg-moved.db"
  run bash "$EXPORT" export --mode fast
  [ "$status" -ne 0 ]
  [ ! -e "$W/.savia-kg/graph.db.zst" ]
}

# ── Revisión r3 P1: si no se puede borrar el snapshot previo, el export aborta ──

@test "export aborta con error claro si no puede invalidar el snapshot previo (dir sin escritura, KG ausente)" {
  mkkg
  mkdir -p "$W/.savia-kg"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.zst"
  mv "$SAVIA_KG_DB" "$BATS_TEST_TMPDIR/kg-moved.db"
  chmod 555 "$W/.savia-kg"
  run bash "$EXPORT" export --mode fast
  chmod 755 "$W/.savia-kg"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot invalidate previous snapshot"* ]]
}

@test "export aborta antes de exportar si no puede invalidar el snapshot previo (KG valido)" {
  mkkg
  mkdir -p "$W/.savia-kg"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.zst"
  chmod 555 "$W/.savia-kg"
  run bash "$EXPORT" export --mode fast
  chmod 755 "$W/.savia-kg"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot invalidate previous snapshot"* ]]
  [[ "$output" != *"EXPORTED"* ]]
}

@test "export exitoso no deja un snapshot hermano obsoleto (gz previo)" {
  mkkg
  mkdir -p "$W/.savia-kg"
  echo PRIVATE_N3_CANARY_7F91 > "$W/.savia-kg/graph.db.gz"
  run bash "$EXPORT" export --mode fast
  [ "$status" -eq 0 ]
  [ ! -e "$W/.savia-kg/graph.db.gz" ]
}
