#!/usr/bin/env bats
# SE-544 (PROPOSED): contrato de la spec que pidió la revisión r1 de la rama
# agent/spec-20261128-identidad-agentes. La spec es el contrato de S1-S4: si pierde
# una de estas decisiones, la PR de implementación no tiene contra qué medirse.
# Cada comprobación tiene su caso negativo en `negativo_*` (SE-456: un test que no
# puede fallar no vale).

setup() {
  REPO_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SPEC="$REPO_DIR/docs/specs/SE-544-identidad-de-agentes-e-integridad-mcp.spec.md"
  [ -f "$SPEC" ]
}

# Texto de una sección «**Dn.m …**» hasta la siguiente decisión en negrita o cabecera.
decision() {
  awk -v k="**$2 " 'index($0,k)==1{on=1; print; next} on && (/^\*\*D[0-9]/ || /^#/){exit} on' "$1"
}

# Filas de la tabla de criterios de aceptación.
ac_rows() { grep -E '^\| AC-[0-9]+ \|' "$1"; }

# Valor de una clave del frontmatter (la primera, como comprehension-gate.py).
fm() { awk -v k="$2:" 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} index($0,k)==1{sub(k" *","");print;exit}' "$1"; }

# --- P1-1: un trabajador aislado tiene que poder enviar y acusar recibo ---

entrega_aislada_ok() {
  local d12; d12=$(decision "$1" D1.2)
  # Decide un canal de salida propio y dice qué pasa con el ledger.
  grep -q 'outbox' <<<"$d12" || return 1
  grep -q 'ledger.jsonl' <<<"$d12" || return 1
  grep -q 'collect' <<<"$d12" || return 1
  # AC positivo dentro del aislamiento: child firmado al padre, verificado, acuse registrado.
  ac_rows "$1" | grep 'aislar.sh' | grep '`child`' | grep -q 'acuse' || return 1
}

@test "P1-1: D1.2 decide cómo entrega un aislado (outbox, collect, ledger) y hay AC positivo" {
  run entrega_aislada_ok "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P1-1 negativo: una spec sin outbox ni AC positivo no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  sed -e 's/outbox/buzón/g' "$SPEC" >"$tmp"
  run entrega_aislada_ok "$tmp"
  [ "$status" -ne 0 ]
}

# --- P2-1: entradas duplicadas en registry.jsonl ---

duplicados_ok() {
  decision "$1" D1.4 | grep -qi 'duplicad' || return 1
  ac_rows "$1" | grep '^| AC-11 ' | grep -qi 'duplicad' || return 1
}

@test "P2-1: D1.4 fija qué pasa con identidades duplicadas y AC-11 lo prueba" {
  run duplicados_ok "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P2-1 negativo: sin la regla de duplicados no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  sed -e 's/[Dd]uplicad[ao]s*/repetida/g' "$SPEC" >"$tmp"
  run duplicados_ok "$tmp"
  [ "$status" -ne 0 ]
}

# --- P2-2: tests existentes que S2 reescribe ---

tests_reescritos_ok() {
  local f
  for f in tests/test-agent-messaging.bats tests/structure/test-pma-learnings.bats; do
    grep -q "\`$f" "$1" || return 1
  done
  grep -qi 'se reescriben' "$1" || return 1
}

@test "P2-2: la spec lista los tests que usan steer y --from y que S2 reescribe" {
  run tests_reescritos_ok "$SPEC"
  [ "$status" -eq 0 ]
  # Las líneas citadas siguen existiendo con lo que la spec dice que cambia.
  grep -q -- '--role steer' "$REPO_DIR/tests/test-agent-messaging.bats"
  grep -q -- '--role steer' "$REPO_DIR/tests/structure/test-pma-learnings.bats"
}

@test "P2-2 negativo: sin la lista no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  sed -e 's/se reescriben/cambian/g' "$SPEC" >"$tmp"
  run tests_reescritos_ok "$tmp"
  [ "$status" -ne 0 ]
}

# --- P2-3: sin lanzador aislante la instalación es «solo detección» ---

sin_lanzador_ok() {
  local d4; d4=$(awk '/^### D4 /{on=1; next} on && /^### /{exit} on' "$1")
  grep -q 'sin lanzador aislante' <<<"$d4" || return 1
  grep -q 'solo detección' <<<"$d4" || return 1
  grep -q '`verify`' <<<"$d4" || return 1
}

@test "P2-3: D4 dice que sin lanzador aislante se cae a solo detección y verify lo informa" {
  run sin_lanzador_ok "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P2-3 negativo: sin esa frase no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  sed -e 's/sin lanzador aislante/sin bubblewrap/g' "$SPEC" >"$tmp"
  run sin_lanzador_ok "$tmp"
  [ "$status" -ne 0 ]
}

# --- P2-4: human_surface: false necesita exención explícita ---

exencion_ok() {
  local hs ex
  hs=$(fm "$1" human_surface)
  [ "$hs" = "true" ] && return 0
  ex=$(fm "$1" human_surface_exempt | tr -d '"')
  [ "${#ex}" -ge 20 ] || return 1
}

@test "P2-4: human_surface: false lleva human_surface_exempt con motivo" {
  run exencion_ok "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P2-4 negativo: false sin motivo no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  grep -v '^human_surface_exempt:' "$SPEC" >"$tmp"
  run exencion_ok "$tmp"
  [ "$status" -ne 0 ]
}

# --- P2-5: los ficheros que nombra la spec existen ---

rutas_ok() {
  local n f
  n=0
  # dist/ está en .gitignore: cada dist/server/X.js tiene que salir de src/server/X.ts.
  for f in $(grep -oE 'dist/server/[a-z0-9-]+\.js' "$1" | sort -u); do
    n=$((n+1))
    f=${f#dist/server/}
    [ -f "$2/projects/savia-vaults/src/server/${f%.js}.ts" ] || return 1
  done
  [ "$n" -ge 1 ] || return 1
  # La plantilla systemd se cita con su ruta desde la raíz.
  grep -q '`deploy/savia-vaults.service`' "$1" && return 1
  grep -q '`projects/savia-vaults/deploy/savia-vaults.service`' "$1" || return 1
  [ -f "$2/projects/savia-vaults/deploy/savia-vaults.service" ]
}

@test "P2-5: D5 nombra un fichero real de dist/server y la plantilla systemd con su ruta" {
  run rutas_ok "$SPEC" "$REPO_DIR"
  [ "$status" -eq 0 ]
}

@test "P2-5 negativo: un fichero inventado en dist/server no pasa" {
  tmp="$BATS_TEST_TMPDIR/spec.md"
  sed -e 's#dist/server/mcp\.js#dist/server/tools.js#g' "$SPEC" >"$tmp"
  run rutas_ok "$tmp" "$REPO_DIR"
  [ "$status" -ne 0 ]
}
