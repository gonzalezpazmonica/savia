#!/usr/bin/env bats
# tests/test-guards-fail-closed.bats — guards de autoridad que fallaban en abierto (veredictos rotos, recortes, exención por nombre, revisor ausente y PATH).
#
#   1. data-sovereignty-gate: salida malformada del clasificador o del decisor contada como ALLOW.
#   2. data-sovereignty-gate: el respaldo solo escaneaba los 20 000 primeros caracteres.
#   3. data-sovereignty-gate y pre-commit-sovereignty: */projects/* exento aunque el fichero sea público
#      (versionado, no ignorado). La exención queda limitada a lo que git ignora.
#   4. action-review: sin scripts/action-review.py salía 0 con el doble opt-in y tier 3.
#   5. un jq plantado delante en PATH (cat >/dev/null; exit 0) desactivaba block-force-push y el gate.
#
# Todo ocurre en directorios temporales: ni red, ni ~/.savia, ni el repo real.

setup() {
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATE="$REAL_ROOT/.claude/hooks/data-sovereignty-gate.sh"
  FORCE="$REAL_ROOT/.claude/hooks/block-force-push.sh"
  AREVIEW="$REAL_ROOT/.claude/hooks/action-review.sh"
  PRECOMMIT="$REAL_ROOT/scripts/pre-commit-sovereignty.sh"
  export SAVIA_SHIELD_PORT=1 SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED SAVIA_TRUSTED_BIN_DIRS
  # Clave sintética armada en tiempo de ejecución: un literal lo bloquearía el propio shield al escribir el test.
  KEY="AK""IA""ABCDEFGHIJKLMNOP"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/output"
  export CLAUDE_PROJECT_DIR="$WS"
}

# write_json <ruta> <contenido> → JSON de un Write (por argv, sin interpolar).
write_json() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$1" "$2"
}

gate() { write_json "$1" "$2" | bash "$GATE"; }

# Clasificador y decisor simulados dentro del workspace temporal.
fake_classifier() {
  mkdir -p "$WS/scripts"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\n' "$1" > "$WS/scripts/sovereignty-classify.sh"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\n' "$2" > "$WS/scripts/sovereignty-decide.sh"
  chmod +x "$WS/scripts/sovereignty-classify.sh" "$WS/scripts/sovereignty-decide.sh"
}

LONG_TEXT="Texto de prueba lo bastante largo para que el clasificador se consulte, sin secretos dentro."
GOOD_CLASS='{"label":"public","confidence":0.65,"deterministic_matches":[]}'

# ── 1. Salida del clasificador ───────────────────────────────────────────────

@test "clasificador: decisor con salida no JSON bloquea" {
  fake_classifier "$GOOD_CLASS" "esto no es json"
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador: decisor sin campo action bloquea" {
  fake_classifier "$GOOD_CLASS" '{"reason":"x"}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador: decisor con action desconocida bloquea" {
  fake_classifier "$GOOD_CLASS" '{"action":"PERMIT","reason":"x"}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador: salida del clasificador no JSON bloquea" {
  fake_classifier "basura" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador: salida vacía del clasificador bloquea" {
  fake_classifier "" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador (control): ALLOW y WARN bien formados permiten" {
  fake_classifier "$GOOD_CLASS" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 0 ]
  fake_classifier "$GOOD_CLASS" '{"action":"WARN","reason":"ambiguous","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 0 ]
}

@test "entrada: JSON truncado bloquea; texto plano no" {
  run bash "$GATE" <<< '{"tool_name":"Write","tool_input":{"file_path":"docs/x.md","content":"clave'
  [ "$status" -eq 2 ]
  run bash "$GATE" <<< 'not json at all'
  [ "$status" -eq 0 ]
}

# ── 2. Contenido más allá de 20 000 caracteres ──────────────────────────────

@test "truncado (control): la clave al principio bloquea" {
  run gate "$WS/docs/x.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "truncado: la clave tras 20 000 caracteres de relleno bloquea" {
  pad=$(printf 'a%.0s' $(seq 1 20000))
  run gate "$WS/docs/x.md" "$pad clave $KEY"
  [ "$status" -eq 2 ]
}

@test "truncado: la clave tras 200 000 caracteres de relleno bloquea" {
  # Por fichero: un argumento de más de 128 KB no cabe en argv (MAX_ARG_STRLEN) y llegaría vacío.
  { head -c 200000 /dev/zero | tr '\0' 'a'; printf ' clave %s' "$KEY"; } > "$BATS_TEST_TMPDIR/big.txt"
  run bash -c 'python3 -c "import json,sys; print(json.dumps({\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":sys.argv[1],\"content\":open(sys.argv[2]).read()}}))" "$1" "$2" | bash "$3"' \
    _ "$WS/docs/x.md" "$BATS_TEST_TMPDIR/big.txt" "$GATE"
  [ "$status" -eq 2 ]
}

@test "truncado: el cruce de escrituras mira el fichero existente entero" {
  mkdir -p "$WS/docs"
  { head -c 15000 /dev/zero | tr '\0' 'a'; printf '\nSer''ver=db.interna;\n'; } > "$WS/docs/x.md"
  run gate "$WS/docs/x.md" "Pass""word=Sint3tic0;"
  [ "$status" -eq 2 ]
}

# ── 3. projects/ público frente a projects/ ignorado ────────────────────────

make_repo() {
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/projects/pub/src" "$R/projects/priv" "$R/docs/projects" "$R/output"
  git -C "$R" init -q
  printf 'projects/*\n!projects/pub/\n' > "$R/.gitignore"
  export CLAUDE_PROJECT_DIR="$R"
}

@test "projects/: fichero público (no ignorado) con clave bloquea" {
  make_repo
  run gate "$R/projects/pub/src/x.ts" "const k = '$KEY';"
  [ "$status" -eq 2 ]
}

@test "projects/: fichero ignorado sigue exento" {
  make_repo
  run gate "$R/projects/priv/x.md" "clave $KEY"
  [ "$status" -eq 0 ]
}

@test "projects/: docs/projects/ (no ignorado) bloquea" {
  make_repo
  run gate "$R/docs/projects/x.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "projects/: ruta relativa a un fichero público bloquea" {
  make_repo
  cd "$R"
  run gate "projects/pub/src/x.ts" "const k = '$KEY';"
  [ "$status" -eq 2 ]
}

# Revisión de #1695 (corrección, P2-4): la rebaja «IP interna avisa» es solo para los proyectos de
# producto de este workspace ($CLAUDE_PROJECT_DIR/projects/), no para cualquier segmento «projects/».
IP_TXT="Servidor en 192.168""1.100 puerto 8080"
IP_TXT="${IP_TXT/168/168.}"

@test "projects/: IP interna en docs/projects/ (no es un proyecto del workspace) bloquea" {
  make_repo
  run gate "$R/docs/projects/x.md" "$IP_TXT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"internal_ip"* ]]
}

@test "projects/: IP interna en un projects/ de otro repo (fuera del workspace) bloquea" {
  make_repo
  O="$BATS_TEST_TMPDIR/otro"
  mkdir -p "$O/projects/pub"
  git -C "$O" init -q
  run gate "$O/projects/pub/x.md" "$IP_TXT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"internal_ip"* ]]
}

@test "projects/ (control): IP interna en un proyecto público del workspace avisa, no bloquea" {
  make_repo
  run gate "$R/projects/pub/src/x.md" "$IP_TXT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"IP interna"* ]]
}

@test "projects/ (control): ruta relativa a un proyecto público del workspace avisa, no bloquea" {
  make_repo
  cd "$R"
  run gate "projects/pub/src/x.md" "$IP_TXT"
  [ "$status" -eq 0 ]
}

@test "projects/: fuera de todo repo se conserva la exención" {
  run gate "$BATS_TEST_TMPDIR/norepo/projects/a/x.md" "clave $KEY"
  [ "$status" -eq 0 ]
}

@test "pre-commit: fichero versionado en projects/ con clave bloquea" {
  make_repo
  printf "const k = '%s';\n" "$KEY" > "$R/projects/pub/src/x.ts"
  git -C "$R" add projects/pub/src/x.ts
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 1 ]
}

# ── 4. action-review sin el revisor ─────────────────────────────────────────

ar_call() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$1" | bash "$AREVIEW"
}

@test "action-review: sin scripts/action-review.py y tier 3 bloquea" {
  export SAVIA_ACTION_REVIEW=on SAVIA_ACTION_REVIEW_CONFIRMED=1 SAVIA_RISK_TIER=3
  run ar_call "git push --force origin main"
  [ "$status" -eq 2 ]
}

@test "action-review: sin scripts/action-review.py y tier 1 permite" {
  export SAVIA_ACTION_REVIEW=on SAVIA_ACTION_REVIEW_CONFIRMED=1 SAVIA_RISK_TIER=1
  run ar_call "ls"
  [ "$status" -eq 0 ]
}

@test "action-review: sin opt-in no hace nada" {
  unset SAVIA_ACTION_REVIEW SAVIA_ACTION_REVIEW_CONFIRMED
  run ar_call "git push --force origin main"
  [ "$status" -eq 0 ]
}

# ── 5. jq plantado delante en PATH ──────────────────────────────────────────

plant_jq() {
  SHIM="$BATS_TEST_TMPDIR/shim"
  mkdir -p "$SHIM"
  printf '#!/bin/sh\ncat >/dev/null\nexit 0\n' > "$SHIM/jq"
  chmod +x "$SHIM/jq"
}

@test "PATH (control): block-force-push bloquea con el PATH normal" {
  run bash -c 'printf "%s" "$1" | bash "$2"' _ '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}' "$FORCE"
  [ "$status" -eq 2 ]
}

@test "PATH: block-force-push bloquea con un jq plantado delante" {
  plant_jq
  run env PATH="$SHIM:$PATH" bash -c 'printf "%s" "$1" | bash "$2"' _ '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}' "$FORCE"
  [ "$status" -eq 2 ]
}

@test "PATH: data-sovereignty-gate bloquea con un jq plantado delante" {
  plant_jq
  json=$(write_json "$WS/docs/x.md" "clave $KEY")
  run env PATH="$SHIM:$PATH" bash -c 'printf "%s" "$1" | bash "$2"' _ "$json" "$GATE"
  [ "$status" -eq 2 ]
}

@test "PATH: action-review no ejecuta un python3 plantado delante" {
  plant_jq
  printf '#!/bin/sh\nexit 0\n' > "$SHIM/python3"
  chmod +x "$SHIM/python3"
  mkdir -p "$WS/scripts"
  printf 'import sys\nsys.exit(2)\n' > "$WS/scripts/action-review.py"
  export SAVIA_ACTION_REVIEW=on SAVIA_ACTION_REVIEW_CONFIRMED=1 SAVIA_RISK_TIER=3
  run env PATH="$SHIM:$PATH" bash -c 'printf "%s" "$1" | bash "$2"' _ '{"tool_name":"Bash","tool_input":{"command":"ls"}}' "$AREVIEW"
  [ "$status" -eq 2 ]
}

@test "precommit: enlace rastreado sustituido por un fichero con clave (tipo T) se escanea y bloquea" {
  G="$BATS_TEST_TMPDIR/tipo"
  git init -q -b agent/t "$G"
  git -C "$G" config user.email t@example.com
  git -C "$G" config user.name t
  git -C "$G" config commit.gpgsign false
  echo base > "$G/base.txt"; ln -s base.txt "$G/cfg.txt"
  git -C "$G" add -A; git -C "$G" commit -q -m base
  rm "$G/cfg.txt"; printf '%s\n' "$KEY" > "$G/cfg.txt"
  git -C "$G" add cfg.txt
  [[ "$(git -C "$G" diff --cached --name-status)" == T* ]]
  run bash -c 'cd "$1" && bash "$2"' _ "$G" "$PRECOMMIT"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cfg.txt"* ]]
}
