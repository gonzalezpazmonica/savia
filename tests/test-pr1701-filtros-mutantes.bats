#!/usr/bin/env bats
# Auditoría de mutación de los arreglos de filtros de #1701 (98e7a217c) y del fallo cerrado de #1665
# (8268716ea). Cada test mata al menos un superviviente de las suites existentes.
# Ref: docs/evidence/mutacion/pr1701-filtros.md
#
# Ojo (L15): en bats, «! orden» en mitad de un test no hace fallar nada (set -e lo ignora).
# Aquí las negaciones se comprueban con «run» + estado o con [ ].

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPD="$(mktemp -d)"
}
teardown() { chmod -R u+w "$TMPD" 2>/dev/null; rm -rf "$TMPD"; }

# ── knowledge-lint.sh --fix (#1701) ─────────────────────────────────────────

_kl_mem() {
  export MEMORY_DIR="$TMPD/mem"
  mkdir -p "$MEMORY_DIR"
  printf -- '---\nname: buena\n---\nx\n' > "$MEMORY_DIR/buena.md"
}

@test "knowledge-lint: borrar la huérfana ena.md no borra la línea de buena.md (K3)" {
  _kl_mem
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Rota](ena.md) — huérfana que es subcadena de otra ref"
  } > "$MEMORY_DIR/MEMORY.md"
  run bash "$REPO_ROOT/scripts/knowledge-lint.sh" --fix
  grep -qF "[Buena](buena.md)" "$MEMORY_DIR/MEMORY.md"
  run grep -cF "(ena.md)" "$MEMORY_DIR/MEMORY.md"
  [ "$output" = "0" ]
}

@test "knowledge-lint: un índice con solo la huérfana queda vacío y se anuncia el arreglo (K4, K7)" {
  _kl_mem
  echo "- [Vieja](vieja.md) — ya no existe" > "$MEMORY_DIR/MEMORY.md"
  run bash "$REPO_ROOT/scripts/knowledge-lint.sh" --fix
  [[ "$output" == *"Removed orphan entry: vieja.md"* ]]
  run grep -c "vieja.md" "$MEMORY_DIR/MEMORY.md"
  [ "$output" = "0" ]
}

@test "knowledge-lint: si grep muere al escribir el temporal, el índice queda intacto y no se anuncia FIXED (K5, K6)" {
  _kl_mem
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Vieja](vieja.md) — ya no existe"
  } > "$MEMORY_DIR/MEMORY.md"
  # ulimit -f 0: grep recibe SIGXFSZ al escribir el temporal y sale con >1.
  run bash -c 'ulimit -f 0; bash "$1" --fix' _ "$REPO_ROOT/scripts/knowledge-lint.sh"
  [[ "$output" != *"Removed orphan entry"* ]]
  [[ "$output" == *"no se pudo reescribir"* ]]
  grep -qF "[Buena](buena.md)" "$MEMORY_DIR/MEMORY.md"
  grep -qF "[Vieja](vieja.md)" "$MEMORY_DIR/MEMORY.md"
}

@test "knowledge-lint: si no se puede reemplazar MEMORY.md, no anuncia FIXED (defecto real)" {
  [ "$(id -u)" -ne 0 ] || skip "root ignora los permisos de la carpeta"
  _kl_mem
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Vieja](vieja.md) — ya no existe"
  } > "$MEMORY_DIR/MEMORY.md"
  chmod 555 "$MEMORY_DIR"
  run bash "$REPO_ROOT/scripts/knowledge-lint.sh" --fix
  chmod 755 "$MEMORY_DIR"
  [[ "$output" != *"Removed orphan entry"* ]]
  [[ "$output" == *"no se pudo reescribir"* ]]
  [ "$status" -ne 0 ]
  grep -qF "[Vieja](vieja.md)" "$MEMORY_DIR/MEMORY.md"
}

# ── knowledge-lint.sh: fallo cerrado (#1665) ────────────────────────────────

@test "knowledge-lint: MEMORY_DIR que es un fichero y no una carpeta falla cerrado con 3 (F3)" {
  echo "no soy una carpeta" > "$TMPD/fichero"
  MEMORY_DIR="$TMPD/fichero" run bash "$REPO_ROOT/scripts/knowledge-lint.sh"
  [ "$status" -eq 3 ]
  [[ "$output" == *"No se ha revisado nada"* ]]
  [[ "$output" != *"HEALTHY"* ]]
}

# ── sdd-research-lane.sh (#1701) ────────────────────────────────────────────

_sdd_init() {
  export SDD_RESEARCH_SPECS_DIR="$TMPD/specs"
  bash "$REPO_ROOT/scripts/sdd-research-lane.sh" select ch --grant documentation >/dev/null
  RESEARCH="$SDD_RESEARCH_SPECS_DIR/ch/research.md"
}

@test "sdd-research-lane: un claim que contiene «- Última consulta: » no se reescribe como frescura (S3)" {
  _sdd_init
  run bash "$REPO_ROOT/scripts/sdd-research-lane.sh" log ch --claim "cita - Última consulta: falsa" --fetched "2026-01-02" --level N1
  [ "$status" -eq 0 ]
  grep -qF 'Claim: "cita - Última consulta: falsa"' "$RESEARCH"
  run grep -c '^- Última consulta: ' "$RESEARCH"
  [ "$output" = "1" ]
}

@test "sdd-research-lane: si awk muere al escribir la frescura, research.md no se trunca (S7)" {
  _sdd_init
  run bash "$REPO_ROOT/scripts/sdd-research-lane.sh" log ch --claim "c1" --fetched "2026-01-02" --level N1
  [ "$status" -eq 0 ]
  local before; before="$(cat "$RESEARCH")"
  [ -n "$before" ]
  run bash -c 'ulimit -f 0; bash "$1" log ch --claim "c2" --fetched "2026-02-03" --level N1' _ "$REPO_ROOT/scripts/sdd-research-lane.sh"
  [ "$(cat "$RESEARCH")" = "$before" ]
}

# ── model-capability-resolver.sh (#1701) ────────────────────────────────────
# El nombre lleva órdenes relativas: con rutas absolutas, la «/» partía proveedor e id y el
# test existente no llegaba a probar SAVIA_MODEL_PROVIDER ni SAVIA_MODEL_ID por separado.

_mcr_copy() { # <dir> [con-config]
  mkdir -p "$1/scripts"
  cp "$REPO_ROOT/scripts/model-capability-resolver.sh" "$1/scripts/"
  if [ "${2:-}" = "con-config" ]; then
    mkdir -p "$1/config"
    cp "$REPO_ROOT/config/model-capabilities.yaml" "$REPO_ROOT/config/model-registry.json" "$1/config/"
  fi
}

@test "model-resolver: proveedor e id hostiles no ejecutan nada al hacer source (R5, R6)" {
  cd "$TMPD"
  run bash -c 'source <(bash "$1" --model "p\$(touch PWN_P)/m\`touch PWN_M\`" </dev/null); echo "[$SAVIA_MODEL_PROVIDER|$SAVIA_MODEL_ID]"' _ "$REPO_ROOT/scripts/model-capability-resolver.sh"
  [ ! -e "$TMPD/PWN_P" ]
  [ ! -e "$TMPD/PWN_M" ]
  [[ "$output" == *'[p$(touch PWN_P)|m`touch PWN_M`]'* ]]
}

@test "model-resolver: sin config, modelo, proveedor e id hostiles no ejecutan nada (R2, R3)" {
  _mcr_copy "$TMPD/inst"
  cd "$TMPD"
  run bash -c 'source <(bash "$1" --model "p\$(touch PWN_P)/m;touch PWN_M" </dev/null); echo "[$SAVIA_DETECTED_MODEL|$SAVIA_MODEL_PROVIDER|$SAVIA_MODEL_ID|$SAVIA_MODEL_METADATA_STATUS]"' _ "$TMPD/inst/scripts/model-capability-resolver.sh"
  [ ! -e "$TMPD/PWN_P" ]
  [ ! -e "$TMPD/PWN_M" ]
  [[ "$output" == *'[p$(touch PWN_P)/m;touch PWN_M|p$(touch PWN_P)|m;touch PWN_M|unknown]'* ]]
}

@test "model-resolver: instalado en una carpeta con \$(orden) en el nombre, con y sin config (R7, R8)" {
  local d="$TMPD/"'i$(touch PWN_D)'
  _mcr_copy "$d" con-config
  _mcr_copy "$TMPD/"'s$(touch PWN_S)'
  cd "$TMPD"
  run bash -c 'source <(bash "$1" --model x </dev/null); echo "[$SAVIA_MODEL_METADATA_SOURCE]"' _ "$d/scripts/model-capability-resolver.sh"
  [ ! -e "$TMPD/PWN_D" ]
  [[ "$output" == *'i$(touch PWN_D)/scripts/../config/model-capabilities.yaml]'* ]]
  run bash -c 'source <(bash "$1" --model x </dev/null); echo "[$SAVIA_MODEL_METADATA_SOURCE]"' _ "$TMPD/"'s$(touch PWN_S)/scripts/model-capability-resolver.sh'
  [ ! -e "$TMPD/PWN_S" ]
  [[ "$output" == *'s$(touch PWN_S)/scripts/../config/model-capabilities.yaml]'* ]]
}

@test "model-resolver: valores hostiles en el YAML de capacidades no ejecutan nada (R9)" {
  _mcr_copy "$TMPD/inst"
  mkdir -p "$TMPD/inst/config"
  cat > "$TMPD/inst/config/model-capabilities.yaml" <<'Y'
models:
  hostil:
    context_window: 1;touch${IFS}PWN_C
    tier: a;touch${IFS}PWN_T
    supports_extended_thinking: t;touch${IFS}PWN_K
    recommended_compact_threshold_pct: 7;touch${IFS}PWN_H

default:
  context_window: 0
Y
  echo '{"models": []}' > "$TMPD/inst/config/model-registry.json"
  cd "$TMPD"
  run bash -c 'source <(bash "$1" --model hostil </dev/null); echo "[$SAVIA_MODEL_TIER]"' _ "$TMPD/inst/scripts/model-capability-resolver.sh"
  [ ! -e "$TMPD/PWN_C" ]
  [ ! -e "$TMPD/PWN_T" ]
  [ ! -e "$TMPD/PWN_K" ]
  [ ! -e "$TMPD/PWN_H" ]
  [[ "$output" == *'[a;touch${IFS}PWN_T]'* ]]
}
