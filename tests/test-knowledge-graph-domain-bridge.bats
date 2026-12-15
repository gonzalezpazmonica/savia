#!/usr/bin/env bats
set -uo pipefail
# Auditoría Codex 2026-12-15 (P1): el puente de dominio unía en UNA entidad global
# los términos iguales de proyectos distintos (N4 exige aislamiento estricto).
# Todo en un directorio temporal: ni ~/.savia ni los proyectos reales.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  DB="$T/kg.db"
  mkdir -p "$T/root/projects/alfa" "$T/root/projects/beta"
  for p in alfa beta; do
    printf '| Term | Definition |\n|---|---|\n| Liquidacion | def %s |\n| Solo-%s | x |\n' "$p" "$p" \
      > "$T/root/projects/$p/CONTEXT.md"
  done
  python3 - "$DB" <<'PY'
import sqlite3, sys, importlib.util
spec = importlib.util.spec_from_file_location("kg", "scripts/knowledge-graph.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
c = m.open_db(__import__("pathlib").Path(sys.argv[1])); c.commit()
PY
}
teardown() { rm -rf "$T"; }

bridge() { (cd "$REPO" && python3 scripts/knowledge-graph-domain-bridge.py --db "$DB" --root "$T/root"); }

@test "mismo termino en dos proyectos: dos entidades, una por proyecto" {
  run bridge
  [ "$status" -eq 0 ]
  n=$(sqlite3 "$DB" "SELECT COUNT(*) FROM entities WHERE name LIKE '%Liquidacion' AND type='concept'")
  [ "$n" -eq 2 ]
}

@test "cada proyecto solo se enlaza con su propia entidad de termino" {
  run bridge
  [ "$status" -eq 0 ]
  # ningun termino enlazado a dos proyectos distintos
  n=$(sqlite3 "$DB" "SELECT COUNT(*) FROM (SELECT entity_b FROM relations WHERE relation='DOMAIN_TERM' GROUP BY entity_b HAVING COUNT(DISTINCT entity_a)>1)")
  [ "$n" -eq 0 ]
  # el termino de cada proyecto lleva su etiqueta de proyecto
  n=$(sqlite3 "$DB" "SELECT COUNT(*) FROM entities e JOIN relations r ON r.entity_b=e.id JOIN entities p ON p.id=r.entity_a WHERE r.relation='DOMAIN_TERM' AND e.project_id IS NOT p.name")
  [ "$n" -eq 0 ]
}

@test "consulta con --project no devuelve terminos de otro proyecto" {
  run bridge
  run env KG_DB="$DB" python3 "$REPO/scripts/knowledge-graph.py" query "Liquidacion" --project alfa --db "$DB"
  [[ "$output" != *"beta"* ]]
}

@test "reejecutar el puente es idempotente" {
  bridge; bridge
  n=$(sqlite3 "$DB" "SELECT COUNT(*) FROM entities WHERE name LIKE '%Liquidacion'")
  [ "$n" -eq 2 ]
}
