#!/usr/bin/env bats
# Ref: CLAUDE.md Rule #1 · revisión del tren final (PR #1839), P1-1 y P2-2.
# Con `set -o pipefail`, `printf … | grep -q` acaba en 141 cuando grep halla la coincidencia al
# principio de un texto mayor que la tubería (64 KB): el acierto se leía como «nada» y el guard dejaba
# pasar. Cada caso pone la coincidencia en la primera línea y más de 64 KB de líneas detrás.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="$ROOT/.claude/hooks"

setup() {
  export TMPDIR="$BATS_TEST_TMPDIR"
  export WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.savia" "$WS/projects/proj-a" "$WS/projects/proj-b"
  # Los valores de ejemplo se montan en ejecución: el fichero no lleva ningún literal que case.
  GH="ghp_$(printf 'a%.0s' {1..36})"
  AWS="AKIA$(printf 'A%.0s' {1..16})"
  JDBC="jd""bc:postgresql://h/db"
  CONN="Server""=h;Pass""word=x"
  export GH AWS JDBC CONN
  export SAVIA_SHIELD_PORT=65535 SAVIA_HOOK_PROFILE=security
  unset SAVIA_PAT_BLOCK SAVIA_SHIELD_ENABLED SAVIA_ACTIVE_PROJECT SAVIA_ALLOW_CROSS_PROJECT
}

# 4000 líneas de 40 caracteres: unos 160 KB.
relleno() { local i; for ((i = 0; i < 4000; i++)); do echo "relleno inofensivo numero $i ............"; done; }

# entrada RUTA TEXTO-INICIAL → JSON compacto del hook con TEXTO-INICIAL delante del relleno.
entrada() {
  { printf '%s\n' "$2"; relleno; } | jq -Rsc --arg p "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:.}}'
}

# entrada_en_lineas CABECERA → JSON válido en varias líneas. Con todo en una sola, grep lee la línea
# entera antes de acertar y el fallo no aparece.
entrada_en_lineas() {
  local i
  printf '%s,\n"x":[\n' "$1"
  for ((i = 0; i < 8000; i++)); do echo '"relleno inofensivo",'; done
  echo '"fin"]}}'
}

# bin_sin NOMBRE → directorio de binarios de confianza al que le falta el nombrado.
bin_sin() {
  local b="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$b"
  for t in bash cat grep sed tr timeout jq python3 curl realpath dirname basename date mkdir base64 \
    sort wc mktemp rm head cut git env; do
    [[ "$t" == "$1" ]] || ln -sf "$(command -v "$t")" "$b/$t"
  done
  printf '%s' "$b"
}

pat_guard() { CLAUDE_PROJECT_DIR="$WS" bash "$HOOKS/block-pat-file-write.sh" < "$BATS_TEST_TMPDIR/in.json"; }
shield() { CLAUDE_PROJECT_DIR="$WS" bash "$HOOKS/data-sovereignty-gate.sh" < "$BATS_TEST_TMPDIR/in.json"; }
aislamiento() { SAVIA_WORKSPACE_DIR="$WS" bash "$HOOKS/project-isolation-gate.sh" < "$BATS_TEST_TMPDIR/in.json"; }

@test "PAT: token al principio de un contenido de más de 64 KB bloquea" {
  entrada "$WS/scripts/nuevo.sh" "T=$GH" > "$BATS_TEST_TMPDIR/in.json"
  run pat_guard
  [ "$status" -eq 2 ]
  [[ "$output" == *"credential-shaped content"* ]]
}

@test "PAT control: el mismo tamaño sin credencial pasa" {
  entrada "$WS/scripts/nuevo.sh" "echo hola" > "$BATS_TEST_TMPDIR/in.json"
  run pat_guard
  [ "$status" -eq 0 ]
}

@test "PAT sin jq: una entrada grande que nombra un token en su primera línea falla cerrado" {
  entrada_en_lineas "{\"tool_input\":{\"file_path\":\"$WS/scripts/nuevo.sh\",\"content\":\"mi token\"" \
    > "$BATS_TEST_TMPDIR/in.json"
  export SAVIA_TRUSTED_BIN_DIRS; SAVIA_TRUSTED_BIN_DIRS="$(bin_sin jq)"
  run pat_guard
  [ "$status" -eq 2 ]
  [[ "$output" == *"jq no disponible"* ]]
}

@test "Shield: cada patrón determinista bloquea con la coincidencia delante de más de 64 KB" {
  local caso motivo texto fallos=""
  for caso in "connection_string|$JDBC" "connection_string|$CONN" \
    "aws_key|$AWS" "github_token|$GH" "openai_key|sk-$(printf 'b%.0s' {1..40})" \
    "azure_sas|s""v=2026-01-01&sig=x" "private_key|-----BEGIN RSA PRIV""ATE KEY-----" \
    "internal_ip|10.$((1)).2.3"; do
    motivo="${caso%%|*}" texto="${caso#*|}"
    entrada "$WS/scripts/nuevo.sh" "$texto" > "$BATS_TEST_TMPDIR/in.json"
    run shield
    [[ "$status" -eq 2 && "$output" == *"[fallback]: ${motivo} "* ]] || fallos="$fallos $motivo($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "Shield: cadena de conexión ya presente al principio de un fichero grande bloquea (split_write)" {
  { echo "$CONN"; relleno; } > "$WS/scripts/grande.txt"
  jq -nc --arg p "$WS/scripts/grande.txt" '{tool_name:"Write",tool_input:{file_path:$p,content:"hola"}}' \
    > "$BATS_TEST_TMPDIR/in.json"
  run shield
  [ "$status" -eq 2 ]
  [[ "$output" == *"split_write"* ]]
}

@test "Shield sin python3: secreto al principio de un base64 grande bloquea (base64_credential)" {
  # El blob pasa por tubería: como argumento superaría el tope de un parámetro.
  { echo "$JDBC"; relleno; } | base64 -w0 | jq -Rsc --arg p "$WS/scripts/nuevo.sh" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:.}}' > "$BATS_TEST_TMPDIR/in.json"
  export SAVIA_TRUSTED_BIN_DIRS; SAVIA_TRUSTED_BIN_DIRS="$(bin_sin python3)"
  run shield
  [ "$status" -eq 2 ]
  [[ "$output" == *"base64_credential"* ]]
}

@test "Aislamiento: mención a otro proyecto al principio de una entrada grande bloquea" {
  entrada_en_lineas '{"tool_input":{"command":"cat projects/proj-b/x"' > "$BATS_TEST_TMPDIR/in.json"
  echo proj-a > "$WS/.savia/active-project"
  run aislamiento
  [ "$status" -eq 2 ]
  [[ "$output" == *"proj-b"* ]]
}
