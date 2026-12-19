#!/usr/bin/env bats
# SE-466 «Actualizar primero»: avisos OSV publicados el 2026-12-01 que hacían
# BLOQUEAR el gate real (`osv-lockfile-audit.py --fail-on high`) sobre la rama
# de integración (revisión r1 de integra-saneo-gobernanza, P1-1):
#   GHSA-ghv9-86vm-4v8m (crítico) cross-spawn: corregido en 6.0.7 y 7.1.0
#   GHSA-2rq8-3rm6-2w8f, GHSA-qhgm-jj2j-75wj (altos) react-router: corregido en 7.18.5
#   GHSA-m2h6-j472-rp4c / PYSEC-2026-3554 cryptography 44.0.0: sin aviso en 50.0.2
# Se suben las versiones; no se añaden excepciones a la línea base.
# El test es estático (sin red): mira lo que fijan los lockfiles.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
PNPM_LOCK="$ROOT/projects/savia-sonora/app/pnpm-lock.yaml"
NPM_LOCK="$ROOT/projects/savia-vaults/package-lock.json"
REQS="$ROOT/tests/pentest-lab/mock-servers/requirements.txt"

# Versiones de $2 resueltas en el pnpm-lock $1 (claves «  nombre@versión:» o «(...)»).
pnpm_versions() {
  grep -oE "^  '?$2@[0-9][0-9A-Za-z.+-]*" "$1" | sed -E "s/^  '?$2@//" | sort -u
}

# Versiones de $2 en un package-lock de npm (todas las copias anidadas).
npm_versions() {
  python3 -I - "$1" "$2" <<'PY'
import json, sys
lock = json.load(open(sys.argv[1]))
name = sys.argv[2]
for key, pkg in lock.get("packages", {}).items():
    if key == f"node_modules/{name}" or key.endswith(f"/node_modules/{name}"):
        print(pkg.get("version", ""))
PY
}

# Sale 1 y nombra la versión si alguna de stdin está en un rango vulnerable.
# Rangos: «a<b» = desde a (incluida) hasta b (excluida).
check_ranges() {
  python3 -I -c '
import sys
def key(v): return [int(x) for x in v.split("+")[0].split("-")[0].split(".")]
ranges = [r.split("<") for r in sys.argv[1:]]
bad = []
for v in filter(None, (l.strip() for l in sys.stdin)):
    for lo, hi in ranges:
        if key(lo) <= key(v) < key(hi):
            bad.append(v)
print("\n".join(bad)); sys.exit(1 if bad else 0)' "$@"
}

@test "los tres ficheros existen" {
  [ -f "$PNPM_LOCK" ] && [ -f "$NPM_LOCK" ] && [ -f "$REQS" ]
}

@test "Sonora pnpm-lock: cross-spawn fuera de <6.0.7 y de 7.0.0<7.1.0 (GHSA-ghv9-86vm-4v8m)" {
  v="$(pnpm_versions "$PNPM_LOCK" cross-spawn)"
  [ -n "$v" ]
  run check_ranges 0.0.0\<6.0.7 7.0.0\<7.1.0 <<< "$v"
  echo "vulnerables: $output"
  [ "$status" -eq 0 ]
}

@test "Sonora pnpm-lock: react-router y react-router-dom >= 7.18.5 (GHSA-2rq8-3rm6-2w8f, GHSA-qhgm-jj2j-75wj)" {
  for p in react-router react-router-dom; do
    v="$(pnpm_versions "$PNPM_LOCK" "$p")"
    [ -n "$v" ]
    run check_ranges 7.0.0\<7.18.5 <<< "$v"
    echo "$p vulnerables: $output"
    [ "$status" -eq 0 ]
  done
}

@test "Sonora: los overrides de cross-spawn están en pnpm-workspace.yaml" {
  run grep -cE '^  cross-spawn@' "$ROOT/projects/savia-sonora/app/pnpm-workspace.yaml"
  [ "$output" -eq 2 ]
}

@test "savia-vaults package-lock: ninguna copia de cross-spawn vulnerable (GHSA-ghv9-86vm-4v8m)" {
  v="$(npm_versions "$NPM_LOCK" cross-spawn)"
  [ -n "$v" ]
  run check_ranges 0.0.0\<6.0.7 7.0.0\<7.1.0 <<< "$v"
  echo "vulnerables: $output"
  [ "$status" -eq 0 ]
}

@test "pentest-lab: cryptography fijado >= 50.0.2 (GHSA-m2h6-j472-rp4c)" {
  v="$(grep -E '^cryptography==' "$REQS" | cut -d= -f3)"
  [ -n "$v" ]
  run check_ranges 0.0.0\<50.0.2 <<< "$v"
  echo "vulnerables: $output"
  [ "$status" -eq 0 ]
}
