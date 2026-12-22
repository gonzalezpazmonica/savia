#!/usr/bin/env bats
# Auditoría externa Codex (import/export, 2026-12-11): vaults-export, gitagent-export,
# kg-export, import_sprint_story, trace-export-otlp.

REPO="${BATS_TEST_DIRNAME}/.."

setup() {
  T="$(mktemp -d)"
}
teardown() { rm -rf "$T"; }

# ── vaults-export: fail-closed ───────────────────────────────────────────────
mk_vault_tree() {
  mkdir -p "$T/r/scripts/lib" "$T/r/config" "$T/r/v"
  cp "$REPO/scripts/lib/uint.sh" "$T/r/scripts/lib/"
  cp "$REPO/scripts/vaults-export.sh" "$T/r/scripts/"
  cp "$REPO/scripts/vaults-export-copy.py" "$T/r/scripts/"
  printf 'vaults:\n  v1:\n    path: v\n    max_confidentiality: N2\n' > "$T/r/config/vaults.yaml"
  local v="$T/r/v"
  printf -- '---\nconfidentiality: N4\n---\nindex secreto\n' > "$v/INDEX.md"
  printf -- '---\nconfidentiality: N4\n---\nmap secreto\n' > "$v/MAP.md"
  printf -- '---\ntitle: x\n---\nsin nivel\n' > "$v/no-level.md"
  printf -- '---\nconfidentiality: SECRET\n---\ndesconocido\n' > "$v/unknown.md"
  printf -- '---\nconfidentiality: N1\n---\nok\n' > "$v/ok.md"
}

@test "vaults-export: INDEX/MAP N4, sin nivel y nivel desconocido no se exportan" {
  mk_vault_tree
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -eq 0 ]
  [ -f "$T/out/ok.md" ]
  [ ! -e "$T/out/INDEX.md" ]
  [ ! -e "$T/out/MAP.md" ]
  [ ! -e "$T/out/no-level.md" ]
  [ ! -e "$T/out/unknown.md" ]
}

@test "vaults-export: un enlace simbólico a fichero externo N1 no se exporta" {
  mk_vault_tree
  printf -- '---\nconfidentiality: N1\n---\nfuera de la cupula\n' > "$T/externo.md"
  ln -s "$T/externo.md" "$T/r/v/enlace.md"
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -eq 0 ]
  [ -f "$T/out/ok.md" ]
  [ ! -e "$T/out/enlace.md" ]
  ! grep -rq "fuera de la cupula" "$T/out"
}

@test "vaults-export: carrera find->cp (fichero sustituido por enlace) no exporta el destino externo" {
  mk_vault_tree
  printf -- '---\nconfidentiality: N1\n---\nfuera de la cupula\n' > "$T/externo.md"
  ln -s "$T/externo.md" "$T/r/v/carrera.md"
  # find simulado: informa del enlace como si aún fuera un fichero regular (la ruta cambió tras el find).
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -type f "* ]]; then
  "$REALFIND" "\$@"
  printf '%s\0' "$T/r/v/carrera.md"
else
  exec "$REALFIND" "\$@"
fi
EOF
  chmod +x "$T/shim/find"
  PATH="$T/shim:$PATH" run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -eq 0 ]
  [ ! -e "$T/out/carrera.md" ]
  ! grep -rq "fuera de la cupula" "$T/out"
}

@test "vaults-export: carrera en un directorio intermedio (sustituido por enlace tras el find) no exporta el destino externo" {
  mk_vault_tree
  mkdir -p "$T/ext"
  printf -- '---\nconfidentiality: N1\n---\nfuera de la cupula\n' > "$T/ext/x.md"
  # El directorio sub/ pasó a ser enlace tras el find: el fichero final no es un enlace (-L falso),
  # pero su ruta atraviesa uno. Solo una apertura sin seguir enlaces por componente lo detecta.
  ln -s "$T/ext" "$T/r/v/sub"
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -type f "* ]]; then
  "$REALFIND" "\$@"
  printf '%s\0' "$T/r/v/sub/x.md"
else
  exec "$REALFIND" "\$@"
fi
EOF
  chmod +x "$T/shim/find"
  PATH="$T/shim:$PATH" run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -eq 0 ]
  [ -f "$T/out/ok.md" ]
  [ ! -e "$T/out/sub/x.md" ]
  ! grep -rq "fuera de la cupula" "$T/out"
}

@test "vaults-export: raíz de la cúpula sustituida por enlace tras el find no exporta el destino externo" {
  mk_vault_tree
  mkdir -p "$T/ext"
  printf -- '---\nconfidentiality: N1\n---\nfuera de la cupula\n' > "$T/ext/x.md"
  # La propia raíz v pasó a ser enlace tras el find: solo abrirla sin seguir enlaces lo detecta.
  mv "$T/r/v" "$T/r/v.orig"
  ln -s "$T/ext" "$T/r/v"
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -type f "* ]]; then
  "$REALFIND" "\$@"
  printf '%s\0' "$T/r/v/x.md"
else
  exec "$REALFIND" "\$@"
fi
EOF
  chmod +x "$T/shim/find"
  PATH="$T/shim:$PATH" run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ ! -e "$T/out/x.md" ]
  ! grep -rq "fuera de la cupula" "$T/out" 2>/dev/null
}

@test "vaults-export: un fichero no regular (FIFO) se filtra sin bloquear" {
  mk_vault_tree
  mkfifo "$T/r/v/tuberia.md"
  run timeout 20 bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -eq 0 ]
  [ -f "$T/out/ok.md" ]
  [ ! -e "$T/out/tuberia.md" ]
}

@test "vaults-export: --max-level por encima del configurado se rechaza" {
  mk_vault_tree
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out" --max-level N4
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/ok.md" ]
}

@test "vaults-export: --max-level desconocido se rechaza" {
  mk_vault_tree
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out" --max-level ZZ
  [ "$status" -ne 0 ]
}

# ── gitagent-export: contención de rutas ─────────────────────────────────────
@test "gitagent-export: --agent con .. no escribe fuera de output-dir" {
  mkdir -p "$T/repo/.opencode/agents" "$T/out"
  printf -- '---\nname: escaped\ndescription: x\npermission_level: L1\ntools: Read\n---\ncuerpo\n' \
    > "$T/repo/.opencode/escaped.md"
  REPO_ROOT="$T/repo" run bash "$REPO/scripts/gitagent-export.sh" --agent ../escaped --output-dir "$T/out/sub"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/escaped" ]
  [ ! -e "$T/out/sub/../escaped/agent.yaml" ]
}

@test "gitagent-export: nombre con barra se rechaza con 2" {
  mkdir -p "$T/repo/.opencode/agents"
  REPO_ROOT="$T/repo" run bash "$REPO/scripts/gitagent-export.sh" --agent a/b --output-dir "$T/out"
  [ "$status" -eq 2 ]
}

# ── kg-export: import no destruye la base si el snapshot es corrupto ─────────
@test "kg-export import: gzip corrupto devuelve error y conserva la base" {
  mkdir -p "$T/ws/.savia-kg" "$T/ws/output"
  echo "contenido previo" > "$T/ws/output/knowledge-graph.db"
  echo "no es gzip" > "$T/ws/.savia-kg/graph.db.gz"
  SAVIA_WORKSPACE_DIR="$T/ws" SAVIA_KG_DB="$T/ws/output/knowledge-graph.db" \
    run bash "$REPO/scripts/kg-export.sh" import
  [ "$status" -ne 0 ]
  [ "$(cat "$T/ws/output/knowledge-graph.db")" = "contenido previo" ]
}

@test "kg-export import: gzip valido sigue restaurando" {
  mkdir -p "$T/ws/.savia-kg" "$T/ws/output"
  # #1819 exige que el snapshot sea SQLite válido (quick_check) antes de reemplazar
  python3 -c "import sqlite3,sys;c=sqlite3.connect(sys.argv[1]);c.execute('CREATE TABLE nuevo (id INTEGER)');c.commit()" "$T/nuevo.db"
  gzip -c "$T/nuevo.db" > "$T/ws/.savia-kg/graph.db.gz"
  SAVIA_WORKSPACE_DIR="$T/ws" SAVIA_KG_DB="$T/ws/output/knowledge-graph.db" \
    run bash "$REPO/scripts/kg-export.sh" import
  [ "$status" -eq 0 ]
  cmp "$T/nuevo.db" "$T/ws/output/knowledge-graph.db"
}

# ── import_sprint_story: fallo de sprint => codigo distinto de cero ──────────
@test "import_sprint_story: un sprint que falla devuelve codigo != 0" {
  echo pat > "$T/pat"
  run python3 -I -c "
import sys
sys.path.insert(0, '$REPO/scripts')
import import_sprint_story as m
def boom(*a, **k): raise RuntimeError('HTTP 401')
m.procesar_sprint = boom
sys.argv = ['x','--org','o','--project','p','--iteration-root','r','--pat-file','$T/pat','--sprints','1','--output-dir','$T/o']
rc = m.main()
sys.exit(rc if isinstance(rc, int) else 0)
"
  [ "$status" -ne 0 ]
}

# ── trace-export-otlp: --since validado ──────────────────────────────────────
@test "trace-export-otlp: --since mal formado sale con 2" {
  echo '{}' > "$T/t.jsonl"
  SAVIA_TELEMETRY_FILE="$T/t.jsonl" SAVIA_OTLP_ENDPOINT=http://127.0.0.1:9 \
    run bash "$REPO/scripts/trace-export-otlp.sh" --since banana
  [ "$status" -eq 2 ]
}

@test "trace-export-otlp: --since 24h filtra eventos antiguos" {
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = "-d" ] && printf %%s "$2" > "%s/body"; shift; done\n' "$T" > "$T/bin/curl"
  chmod +x "$T/bin/curl"
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  {
    echo '{"ts":"2000-01-01T00:00:00Z","trace_id":"a","span_id":"b","event":"viejo"}'
    echo "{\"ts\":\"$now\",\"trace_id\":\"c\",\"span_id\":\"d\",\"event\":\"nuevo\"}"
  } > "$T/t.jsonl"
  PATH="$T/bin:$PATH" SAVIA_TELEMETRY_FILE="$T/t.jsonl" SAVIA_OTLP_ENDPOINT=http://x \
    run bash "$REPO/scripts/trace-export-otlp.sh" --since 24h
  [ "$status" -eq 0 ]
  grep -q nuevo "$T/body"
  ! grep -q viejo "$T/body"
}
