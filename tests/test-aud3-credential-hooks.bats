#!/usr/bin/env bats
# Auditoría externa 3 (credential-leak-hooks): hallazgos P1/P2 de los tres hooks de credenciales
# y del control de seguimiento N3+. Tests de comportamiento con entradas JSON sintéticas en un
# directorio temporal; ningún token es real (se montan en ejecución).
# AUD3_HOOKS_DIR / AUD3_GITHOOKS_DIR permiten probar una copia parcheada de los hooks.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  H="${AUD3_HOOKS_DIR:-$REPO/.claude/hooks}"
  GH="${AUD3_GITHOOKS_DIR:-$REPO/.githooks}"
  export SAVIA_HOOK_PROFILE=standard
  unset SAVIA_PAT_BLOCK SAVIA_SENSITIVE_TRACKING
  R="$BATS_TEST_TMPDIR/r"
  mkdir -p "$R/conf" "$R/tests/x" "$R/mytests" "$R/secrets" "$R/ignored" "$R/config" "$R/projects/alfa/private"
  git -C "$R" init -q
  printf 'ignored/\n' > "$R/.gitignore"
  ln -s ../conf "$R/tests/link"
  ln -s projects "$R/proj-link"
}

cmd_json() { jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }
file_json() { jq -n --arg t "$1" --arg p "$2" '{tool_name:$t,tool_input:{file_path:$p}}'; }
leak() { cmd_json "$1" | bash "$H/block-credential-leak.sh"; }
rep() { printf "%$2s" '' | tr ' ' "$1"; }   # rep CHAR N

# ── Hallazgo 3: la excepción de hash no puede eximir otros candidatos ────────
@test "leak: token de 52 caracteres en cabecera + SHA de git en la misma orden se bloquea" {
  tok="$(rep Q 26)$(rep z 26)"
  sha="$(rep a 40)"
  run leak "curl -H \"Authorization: Bearer $tok\" https://x.invalid && echo rev=$sha"
  [ "$status" -eq 2 ]
  [[ "$output" == *"PAT-shaped"* ]]
}

@test "leak: un SHA de git (40 hex) solo, tras = , sigue permitido" {
  run leak "echo rev=$(rep a 40)"
  [ "$status" -eq 0 ]
}

# ── Hallazgo 4: formato fine-grained de GitHub ───────────────────────────────
@test "leak: token github_pat_ fine-grained sin contexto de asignación se bloquea" {
  tok="github_pat_11$(rep A 20)_$(rep b 59)"
  run leak "echo $tok"
  [ "$status" -eq 2 ]
  [[ "$output" == *"GitHub"* ]]
}

# ── Hallazgo 6: error de lectura de stdin no es permiso ──────────────────────
@test "leak: stdin que no llega (timeout de lectura) sale 2, no 0" {
  run bash -c "(sleep 6) | bash '$H/block-credential-leak.sh'"
  [ "$status" -eq 2 ]
}

# ── Hallazgo 2: excepciones del control PAT ──────────────────────────────────
pat() { bash "$H/block-pat-file-write.sh" --path "$1"; }

@test "pat: ../ tras tests/ no esquiva el bloqueo" {
  run pat "$R/tests/../conf/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: enlace simbólico desde tests/ hacia un destino versionable no esquiva el bloqueo" {
  run pat "$R/tests/link/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: directorio que solo termina en tests (mytests/) no es excepción" {
  run pat "$R/mytests/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: secrets/ no ignorado por git dentro del repo no se da por privado" {
  run pat "$R/secrets/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat (control): destino ignorado por git y tests/ real siguen permitidos" {
  run pat "$R/ignored/devops-pat"
  [ "$status" -eq 0 ]
  run pat "$R/tests/x/devops-pat"
  [ "$status" -eq 0 ]
}

# ── Hallazgo 7: interruptor ──────────────────────────────────────────────────
@test "pat: valores desconocidos del interruptor (disabled, 0, ON) mantienen la protección" {
  for v in disabled 0 ON no; do
    run env SAVIA_PAT_BLOCK=$v bash "$H/block-pat-file-write.sh" --path "$R/conf/devops-pat"
    [ "$status" -eq 2 ] || { echo "valor $v desactivó el guard"; return 1; }
  done
}

@test "pat (control): solo off desactiva explícitamente" {
  run env SAVIA_PAT_BLOCK=off bash "$H/block-pat-file-write.sh" --path "$R/conf/devops-pat"
  [ "$status" -eq 0 ]
}

# ── Hallazgo 6: fail-closed en el control PAT ────────────────────────────────
@test "pat: JSON malformado en stdin sale 2" {
  run bash -c "printf '{no-json' | bash '$H/block-pat-file-write.sh'"
  [ "$status" -eq 2 ]
}

@test "pat: sin jq y con entrada sale 2" {
  BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
  for c in bash dirname timeout cat sed grep head date mkdir tr basename realpath git; do
    p=$(command -v "$c") && ln -sf "$p" "$BIN/$c"
  done
  # El hook fija su propio PATH (savia_safe_path): quitar jq de PATH no basta, hay que acotar los
  # directorios de confianza. Se comprueba el motivo para saber que es esta rama la que bloquea.
  run env SAVIA_TRUSTED_BIN_DIRS="$BIN" "$(command -v bash)" -c "printf '%s' '{\"tool_input\":{\"file_path\":\"$R/conf/devops-pat\"}}' | '$(command -v bash)' '$H/block-pat-file-write.sh'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"jq no disponible"* ]]
}

@test "pat (control): evento válido sin ruta no es aplicable y sale 0" {
  run bash -c "printf '{\"tool_input\":{\"command\":\"ls\"}}' | bash '$H/block-pat-file-write.sh'"
  [ "$status" -eq 0 ]
}

# ── Hallazgos 5 y 6: control de rutas sensibles ──────────────────────────────
sens() {  # sens TOOL PATH
  file_json "$1" "$2" | CLAUDE_PROJECT_DIR="$R" bash "$H/block-sensitive-tracking.sh"
}

setup_sens() {
  cp "$REPO/config/sensitive-paths.yaml" "$R/config/sensitive-paths.yaml"
}

@test "sens: ruta absoluta bajo projects/*/private se bloquea" {
  setup_sens
  run sens Write "$R/projects/alfa/private/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: ../ hacia projects/*/private se bloquea" {
  setup_sens
  run sens Write "$R/conf/../projects/alfa/private/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: enlace simbólico hacia projects se resuelve al destino físico" {
  setup_sens
  run sens Edit "$R/proj-link/alfa/private/a.md"
  [ "$status" -eq 2 ]
}

@test "sens (control): ruta normal, ruta fuera del proyecto y allowlist siguen permitidas" {
  setup_sens
  run sens Write "$R/conf/a.md"; [ "$status" -eq 0 ]
  run sens Write "/tmp/aud3-fuera/projects/alfa/private/a.md"; [ "$status" -eq 0 ]
  run sens Write "$R/tests/fixtures/data/relacion/a.md"; [ "$status" -eq 0 ]
}

@test "sens: enlace dentro del proyecto que apunta fuera sigue bloqueando la ruta N3 registrada (ruta original)" {
  setup_sens
  mkdir -p "$R/.claude/external-memory" "$BATS_TEST_TMPDIR/fuera-mem/auto"
  ln -s "$BATS_TEST_TMPDIR/fuera-mem/auto" "$R/.claude/external-memory/auto"
  run sens Write ".claude/external-memory/auto/MEMORY.md"
  [ "$status" -eq 2 ]
  run sens Write "$R/.claude/external-memory/auto/MEMORY.md"
  [ "$status" -eq 2 ]
}

@test "pat: --path sin valor no se cuelga y sale 2" {
  run timeout 5 bash "$H/block-pat-file-write.sh" --path
  [ "$status" -eq 2 ]
}

@test "sens: JSON malformado sale 2" {
  setup_sens
  run bash -c "printf 'not-json' | CLAUDE_PROJECT_DIR='$R' bash '$H/block-sensitive-tracking.sh'"
  [ "$status" -eq 2 ]
}

@test "sens: sin jq y con entrada sale 2" {
  setup_sens
  BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
  for c in dirname timeout cat sed grep head date mkdir tr basename realpath git; do
    p=$(command -v "$c") && ln -sf "$p" "$BIN/$c"
  done
  run env PATH="$BIN" CLAUDE_PROJECT_DIR="$R" "$(command -v bash)" -c "printf '%s' '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"data/relacion/x.md\"}}' | '$(command -v bash)' '$H/block-sensitive-tracking.sh'"
  [ "$status" -eq 2 ]
}

# ── HOLD Codex PR 1825: registro presente pero no interpretable bloquea ──────
sens_reg() {  # sens_reg CONTENIDO -> Write sobre una ruta N4 con ese registro
  printf '%s\n' "$1" > "$R/config/sensitive-paths.yaml"
  sens Write "$R/data/relacion/a.md"
}

@test "sens: registro vacío bloquea" {
  run sens_reg ""
  [ "$status" -eq 2 ]
}

@test "sens: registro con YAML inválido bloquea" {
  run sens_reg 'levels: [sin cerrar'
  [ "$status" -eq 2 ]
}

@test "sens: registro sin niveles bloquea" {
  run sens_reg 'version: "1.0"'
  [ "$status" -eq 2 ]
}

@test "sens: registro con una clave de nivel duplicada bloquea" {
  run sens_reg $'levels:\n  N4:\n    paths: ["data/relacion/**"]\n  N4:\n    paths: ["otra/**"]\n  N3:\n    paths: ["p/**"]\n  N2:\n    paths: []\nallowlist:\n  paths: []'
  [ "$status" -eq 2 ]
}

@test "sens: registro con listas en línea se interpreta y protege" {
  run sens_reg $'levels:\n  N4:\n    paths: ["data/relacion/**"]\n  N3:\n    paths: ["p/**"]\n  N2:\n    paths: []\nallowlist:\n  paths: []'
  [ "$status" -eq 2 ]
  [[ "$output" == *"protected path"* ]]
}

@test "sens: fallo de sed al leer el registro no abre la ruta protegida" {
  setup_sens
  BIN="$BATS_TEST_TMPDIR/bin-sed"; mkdir -p "$BIN"
  printf '#!/bin/sh\nexit 1\n' > "$BIN/sed"; chmod +x "$BIN/sed"
  PATH="$BIN:$PATH" run sens Write "$R/data/relacion/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: sin PyYAML bloquea" {
  setup_sens
  mkdir -p "$BATS_TEST_TMPDIR/sinyaml"
  echo 'raise ImportError("sin yaml")' > "$BATS_TEST_TMPDIR/sinyaml/yaml.py"
  PYTHONPATH="$BATS_TEST_TMPDIR/sinyaml" run sens Write "$R/conf/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: registro sin permiso de lectura bloquea" {
  [ "$(id -u)" -ne 0 ] || skip "root lee sin permisos"
  setup_sens
  chmod 000 "$R/config/sensitive-paths.yaml"
  run sens Write "$R/data/relacion/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: registro que no es un fichero bloquea" {
  mkdir -p "$R/config/sensitive-paths.yaml"
  run sens Write "$R/data/relacion/a.md"
  [ "$status" -eq 2 ]
}

@test "sens: registro como enlace simbólico roto bloquea" {
  ln -s "$R/no-existe" "$R/config/sensitive-paths.yaml"
  run sens Write "$R/data/relacion/a.md"
  [ "$status" -eq 2 ]
}

# ── HOLD Codex PR 1825: un evento incompleto no es un permiso ────────────────
sens_ev() {  # sens_ev JSON
  printf '%s' "$1" | CLAUDE_PROJECT_DIR="$R" bash "$H/block-sensitive-tracking.sh"
}

@test "sens: evento sin los campos esperados sale 2" {
  setup_sens
  for ev in '{}' '{"tool_input":{"file_path":"data/relacion/a.md"}}' \
    '{"tool_name":null}' '{"tool_name":""}' '{"tool_name":false}' \
    '{"tool_name":"Write"}' '{"tool_name":"Write","tool_input":null}' \
    '{"tool_name":"Write","tool_input":{}}' '{"tool_name":"Edit","tool_input":{"file_path":null}}' \
    '{"tool_name":"Edit","tool_input":{"file_path":""}}' '{"tool_name":"Write","tool_input":{"file_path":false}}' \
    '[]' 'null' '   ' \
    '{"tool_name":"Bash"} {"tool_name":"Write","tool_input":{"file_path":"data/relacion/a.md"}}'; do
    run sens_ev "$ev"
    [ "$status" -eq 2 ] || { echo "permitido: $ev"; return 1; }
    [[ "$output" == *"malformada"* ]] || { echo "sin diagnóstico: $ev"; return 1; }
  done
}

@test "sens (control): otra herramienta sin file_path sigue permitida" {
  setup_sens
  run sens_ev '{"tool_name":"Bash","tool_input":{"command":"ls"}}'
  [ "$status" -eq 0 ]
  run sens_ev '{"tool_name":"Read"}'
  [ "$status" -eq 0 ]
}

CHK="scripts/check-staged-sensitive-paths.sh"

@test "pre-commit invoca el control de rutas sensibles y rechaza el commit" {
  setup_sens
  mkdir -p "$R/scripts" "$R/.claude/hooks/lib"; cp "$REPO/$CHK" "$R/scripts/"
  cp "$REPO/.claude/hooks/lib/sensitive-registry.py" "$R/.claude/hooks/lib/"
  echo x > "$R/projects/alfa/private/a.md"
  git -C "$R" add -f projects/alfa/private/a.md
  git -C "$R" switch -q -c agent/t
  run bash -c "cd '$R' && bash '$GH/pre-commit'"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/alfa/private/a.md"* ]]
}

# ── Añadidos por la PR 1838 (tren c) ──
staged_check() { (cd "$R" && bash "$REPO/$CHK"); }

staged_with_registry() {  # staged_with_registry <contenido del registro>
  printf '%s\n' "$1" > "$R/config/sensitive-paths.yaml"
  echo x > "$R/projects/alfa/private/a.md"
  git -C "$R" add -f projects/alfa/private/a.md
  staged_check
}

@test "pat: un '*' en el ignore global de XDG no exime un PAT versionable" {
  H0="$BATS_TEST_TMPDIR/home"; mkdir -p "$H0/.config/git"
  printf '*\n' > "$H0/.config/git/ignore"
  run env -u XDG_CONFIG_HOME HOME="$H0" bash "$H/block-pat-file-write.sh" --path "$R/conf/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: GIT_CONFIG_COUNT con un excludesFile propio no exime un PAT versionable" {
  printf '*\n' > "$BATS_TEST_TMPDIR/excl"
  run env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0="$BATS_TEST_TMPDIR/excl" \
    bash "$H/block-pat-file-write.sh" --path "$R/conf/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: GIT_COMMON_DIR roto no convierte el repo en 'fuera de repo' para eximir secrets/" {
  run env GIT_COMMON_DIR="$BATS_TEST_TMPDIR/no-existe" bash "$H/block-pat-file-write.sh" --path "$R/secrets/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat: GIT_COMMON_DIR roto no hace que un docs/ por encima del repo exima (r1 P2-2 rev2)" {
  R2="$BATS_TEST_TMPDIR/docs/repo"; mkdir -p "$R2/conf"; git -C "$R2" init -q
  run env GIT_COMMON_DIR="$BATS_TEST_TMPDIR/no-existe" bash "$H/block-pat-file-write.sh" --path "$R2/conf/devops-pat"
  [ "$status" -eq 2 ]
}

@test "pat (control): fuera de un repo, secrets/ sigue exento" {
  run pat "$BATS_TEST_TMPDIR/fuera/secrets/devops-pat"
  [ "$status" -eq 0 ]
}

@test "staged: una ruta N3 en el índice bloquea (salida 1) y nombra la ruta" {
  setup_sens
  echo x > "$R/projects/alfa/private/a.md"
  git -C "$R" add -f projects/alfa/private/a.md
  run staged_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/alfa/private/a.md"* ]]
}

@test "staged: ruta N4 en el índice bloquea" {
  setup_sens
  mkdir -p "$R/data/relacion"; echo x > "$R/data/relacion/l.jsonl"
  git -C "$R" add -f data/relacion/l.jsonl
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged: fallo del enumerador del índice bloquea (fail-closed)" {
  setup_sens
  echo x > "$R/conf/a.txt"
  printf 'basura que no es un indice' > "$R/.git/index"
  run staged_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"no se pudo enumerar el índice"* ]]
}

@test "staged (control): fichero normal y allowlist no bloquean" {
  setup_sens
  echo x > "$R/conf/a.txt"; git -C "$R" add conf/a.txt
  mkdir -p "$R/tests/fixtures/data/relacion"; echo x > "$R/tests/fixtures/data/relacion/f"; git -C "$R" add tests/fixtures
  run staged_check
  [ "$status" -eq 0 ]
}

@test "staged: registro con YAML sin estructura bloquea (no pasa en silencio)" {
  run staged_with_registry "esto no es yaml: [[["
  [ "$status" -eq 1 ]
  [[ "$output" == *"fail-closed"* ]]
}

@test "staged: registro vacío bloquea" {
  run staged_with_registry ""
  [ "$status" -eq 1 ]
}

@test "staged: nivel N3 sin rutas ni 'paths: []' bloquea" {
  run staged_with_registry $'levels:\n  N4:\n    paths:\n      - "data/relacion/**"\n  N3:\n    description: "x"\n  N2:\n    paths: []\nallowlist:\n  paths:\n    - "tests/fixtures/**"'
  [ "$status" -eq 1 ]
  [[ "$output" == *"N3"* ]]
}

@test "staged: registro sin allowlist bloquea" {
  run staged_with_registry $'levels:\n  N4:\n    paths:\n      - "a/**"\n  N3:\n    paths:\n      - "b/**"\n  N2:\n    paths: []'
  [ "$status" -eq 1 ]
}
