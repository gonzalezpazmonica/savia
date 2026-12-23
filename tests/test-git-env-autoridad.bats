#!/usr/bin/env bats
# Las variables GIT_* heredadas no cambian lo que un guion con autoridad lee de git.
# Cada caso: repositorio temporal propio («real») y uno ajeno («otro»).
# Ref: SPEC-111 (firma por árbol), SE-343, SE-362, SE-501, autonomous-safety.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="scripts/confidentiality-sign.sh"
  T="$(mktemp -d)"
  REAL="$T/real"; OTHER="$T/otro"
  # El runner puede traer GIT_* propias: los repos del test no deben verlas.
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  export HOME="$T/home" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mkdir -p "$HOME"
}

teardown() { cd "$ROOT" && rm -rf "$T"; }

# new_repo <dir> <origen> — commitea lo que haya en <dir> y lo publica como origin/main.
new_repo() {
  git -C "$1" init -q -b main
  git -C "$1" remote add origin "$2"
  publish "$1"
}
publish() {
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m x
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}

# ── confidentiality-sign.sh verify-main: a qué commit se refiere el ref ──
@test "confidentiality-sign verify-main: GIT_DIR heredado no cambia el commit auditado" {
  mkdir -p "$REAL/scripts" "$OTHER"
  cp "$ROOT/scripts/confidentiality-sign.sh" "$REAL/scripts/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  : > "$OTHER/f"; new_repo "$OTHER" https://github.com/test-org/repo-a.git
  audited="$(git -C "$OTHER" rev-parse HEAD)"
  # gh simulado: solo el commit del repo ajeno tiene ejecución de auditoría.
  printf '#!/bin/bash\ncase "$2" in *%s*) echo %q ;; *) echo %q ;; esac\n' "$audited" \
    "{\"workflow_runs\":[{\"id\":1,\"path\":\".github/workflows/confidentiality-main.yml\",\"event\":\"push\",\"head_branch\":\"main\",\"head_sha\":\"$audited\",\"conclusion\":\"success\"}]}" \
    '{"workflow_runs":[]}' > "$T/gh"
  chmod +x "$T/gh"
  cd "$REAL"
  run env SAVIA_GH="$T/gh" SAVIA_GH_REPO=test-org/repo-a GIT_DIR="$OTHER/.git" bash scripts/confidentiality-sign.sh verify-main origin/main
  [ "$status" -eq 1 ]
}

# ── confidentiality-sign.sh verify: qué árbol se compara con la firma ──
# sign_of <repo> — firma en $REAL con el hash del árbol de <repo> (sign está retirado, SE-501).
sign_of() {
  local h s
  h="$(git -C "$1" ls-tree -r HEAD | sha256sum | awk '{print $1}')"
  s="$(python3 -I -c 'import hmac,hashlib,sys;print(hmac.new(b"clave-de-test",sys.argv[1].encode(),hashlib.sha256).hexdigest())' "$h")"
  printf 'diff_hash=%s\nsignature=%s\n' "$h" "$s" > "$T/firma"
}
verify_setup() {
  mkdir -p "$REAL/scripts" "$OTHER"
  cp "$ROOT/scripts/confidentiality-sign.sh" "$REAL/scripts/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  echo ajeno > "$OTHER/f"; new_repo "$OTHER" https://github.com/test-org/repo-a.git
}
# verify_with VAR=valor ... — do_verify del repo real con esas variables heredadas.
verify_with() {
  run env CONFIDENTIALITY_HMAC_KEY=clave-de-test CONFIDENTIALITY_SIG_FILE="$T/firma" "$@" \
    bash "$REAL/$SCRIPT" verify
}
verify_with_foreign_git_dir() { verify_with GIT_DIR="$OTHER/.git"; }

@test "confidentiality-sign verify: GIT_DIR heredado no valida la firma de un árbol ajeno" {
  verify_setup
  sign_of "$OTHER"
  verify_with_foreign_git_dir
  [ "$status" -eq 1 ]
  [[ "$output" == *"Diff hash mismatch"* ]]
}

@test "confidentiality-sign verify: la firma del árbol propio sigue valiendo con GIT_DIR ajeno" {
  verify_setup
  sign_of "$REAL"
  verify_with_foreign_git_dir
  [ "$status" -eq 0 ]
  [[ "$output" == *"VERIFIED"* ]]
}

@test "confidentiality-sign verify: GIT_DIR vacío (empty) no impide verificar el árbol propio" {
  verify_setup
  sign_of "$REAL"
  verify_with GIT_DIR=
  [ "$status" -eq 0 ]
  [[ "$output" == *"Diff: MATCH"* ]]
}

@test "confidentiality-sign verify: GIT_DIR inexistente (nonexistent) no cambia el hash del árbol" {
  verify_setup
  sign_of "$REAL"
  verify_with GIT_DIR="$T/no-existe"
  [ "$status" -eq 0 ]
  [[ "$output" == *"HMAC: VERIFIED"* ]]
}

@test "confidentiality-sign get_diff_hash: la firma de un árbol vacío (empty) da error aunque GIT_OBJECT_DIRECTORY oculte los objetos" {
  verify_setup
  # Sin objetos legibles ls-tree no lista nada: el hash sería el de la entrada vacía.
  local h s
  h="$(printf '' | sha256sum | awk '{print $1}')"
  s="$(python3 -I -c 'import hmac,hashlib,sys;print(hmac.new(b"clave-de-test",sys.argv[1].encode(),hashlib.sha256).hexdigest())' "$h")"
  printf 'diff_hash=%s\nsignature=%s\n' "$h" "$s" > "$T/firma"
  verify_with GIT_OBJECT_DIRECTORY="$T/no-existe"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Diff hash mismatch"* ]]
}

@test "confidentiality-sign hmac_key: firma HMAC ajena da error también con GIT_DIR heredado" {
  verify_setup
  sign_of "$REAL"
  local h; h="$(grep '^diff_hash=' "$T/firma")"
  printf '%s\nsignature=%064d\n' "$h" 0 > "$T/firma"
  verify_with_foreign_git_dir
  [ "$status" -eq 1 ]
  [[ "$output" == *"HMAC mismatch"* ]]
}

@test "confidentiality-sign require_hmac: clave vacía (empty) con HMAC exigido da error con el árbol propio" {
  verify_setup
  sign_of "$REAL"
  verify_with GIT_DIR="$OTHER/.git" CONFIDENTIALITY_HMAC_KEY= CONFIDENTIALITY_REQUIRE_HMAC=1
  [ "$status" -eq 1 ]
  [[ "$output" == *"HMAC requerido y sin clave"* ]]
}

@test "confidentiality-sign do_verify_main: ref inexistente (nonexistent) da error aunque exista en el GIT_DIR heredado" {
  verify_setup
  git -C "$OTHER" update-ref refs/heads/solo-ajena HEAD
  printf '#!/bin/bash\necho %q\n' '{"workflow_runs":[]}' > "$T/gh"
  chmod +x "$T/gh"
  cd "$REAL"
  run env SAVIA_GH="$T/gh" SAVIA_GH_REPO=test-org/repo-a GIT_DIR="$OTHER/.git" bash "$SCRIPT" verify-main solo-ajena
  [ "$status" -eq 2 ]
  [[ "$output" == *"ref ilegible"* ]]
}

@test "confidentiality-sign: el guion mantiene set -uo pipefail y descarta también GIT_COMMON_DIR" {
  head -n 3 "$ROOT/$SCRIPT" | grep -q '^set -uo pipefail$'
  # GIT_COMMON_DIR ajeno cambia de dónde salen los objetos: sin la limpieza el árbol propio no se lee.
  verify_setup
  sign_of "$REAL"
  verify_with GIT_COMMON_DIR="$OTHER/.git"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Diff: MATCH"* ]]
}

# ── confidentiality-sign.sh: el repositorio es el del guion, no el del directorio actual ──
# from_other — repo «real» (con el guion) y «otro» con remoto distinto; directorio actual en «otro»
# y ninguna GIT_* definida. gh simulado: como el real, `repo view` sale del remoto del directorio
# actual; `api` anota la ruta pedida y no devuelve ejecuciones.
from_other() {
  verify_setup
  git -C "$OTHER" remote set-url origin https://github.com/test-org/repo-b.git
  real_sha="$(git -C "$REAL" rev-parse HEAD)"
  cat > "$T/gh" <<EOF
#!/bin/bash
case "\$1" in
  repo) url="\$(git remote get-url origin)"; url="\${url#https://github.com/}"; echo "\${url%.git}" ;;
  api) echo "\$2" >> "$T/api.log"; echo '{"workflow_runs":[]}' ;;
esac
EOF
  chmod +x "$T/gh"
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  cd "$OTHER"
}

@test "confidentiality-sign verify-main: desde otro repo busca el commit del repo del guion" {
  from_other
  run env SAVIA_GH="$T/gh" SAVIA_GH_REPO=test-org/repo-a bash "$REAL/$SCRIPT" verify-main main
  [ "$status" -eq 1 ]
  grep -q "head_sha=$real_sha&" "$T/api.log"
}

@test "confidentiality-sign verify-main: desde otro repo pregunta por el repositorio del guion" {
  from_other
  run env -u SAVIA_GH_REPO SAVIA_GH="$T/gh" bash "$REAL/$SCRIPT" verify-main "$real_sha"
  [ "$status" -eq 1 ]
  grep -q "^repos/test-org/repo-a/actions/runs" "$T/api.log"
}

@test "confidentiality-sign verify-main: CDPATH heredado no cambia el repositorio" {
  from_other
  # Ruta relativa al guion desde «otro»: con CDPATH, `cd` iría a la trampa y la raíz quedaría vacía.
  ln -s "$REAL" "$OTHER/r"
  mkdir -p "$T/trampa/r/scripts"
  run env CDPATH="$T/trampa" SAVIA_GH="$T/gh" SAVIA_GH_REPO=test-org/repo-a bash "r/$SCRIPT" verify-main main
  [ "$status" -eq 1 ]
  grep -q "head_sha=$real_sha&" "$T/api.log"
}

# ── La tabla del CHANGELOG no da por inofensivo a un hook que rechaza ──
# Vale también tras consolidar el fragmento en CHANGELOG.md.
@test "CHANGELOG: ningún hook con salida de error figura como que solo avisa" {
  local hook bad=""
  for hook in $(grep -rhF 'solo avisan, no bloquean' "$ROOT/CHANGELOG.md" "$ROOT/CHANGELOG.d" \
      | cut -d'|' -f2 | grep -oE '`[a-z0-9-]+`' | tr -d '`'); do
    [ -f "$ROOT/.claude/hooks/$hook.sh" ] || bad+=" $hook(no existe)"
    ! grep -qE '^[[:space:]]*exit [1-9]' "$ROOT/.claude/hooks/$hook.sh" || bad+=" $hook"
  done
  echo "filas falsas:$bad"
  [ -z "$bad" ]
}

# ── Huecos conocidos, pendientes y sin parche ──
# Evidencia de las filas «pendiente, sin parche» del fragmento de CHANGELOG. Cada caso fija el
# comportamiento ACTUAL: sin la variable el hook bloquea (2), con ella deja pasar (0). Al corregir
# un hook su caso falla: invertir entonces la segunda aserción y actualizar la fila.

# hook_in_real <hook> <json> [VAR=valor ...] — ejecuta el hook de este repo sobre $REAL.
hook_in_real() {
  local hook="$ROOT/.claude/hooks/$1" json="$2"; shift 2
  cd "$REAL"
  run env -u CLAUDE_TOOL_INPUT -u SAVIA_CONTRACT_ALLOWLIST -u OPENCODE_PROJECT_DIR "$@" SAVIA_HOOK_PROFILE=standard \
    bash -c 'printf %s "$1" | bash "$2"' _ "$json" "$hook"
}
two_repos() {
  mkdir -p "$REAL" "$OTHER"
  : > "$OTHER/f"; new_repo "$OTHER" https://github.com/test-org/repo-a.git
}

@test "pendiente: block-project-whitelist deja de bloquear con GIT_DIR heredado" {
  two_repos
  printf 'projects/*\n' > "$REAL/.gitignore"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  echo 'projects/' > "$OTHER/.git/info/exclude"
  json="{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$REAL/.gitignore\",\"content\":\"output/\\n\"}}"
  hook_in_real block-project-whitelist.sh "$json" CLAUDE_PROJECT_DIR="$REAL"
  [ "$status" -eq 2 ]
  hook_in_real block-project-whitelist.sh "$json" CLAUDE_PROJECT_DIR="$REAL" GIT_DIR="$OTHER/.git"
  [ "$status" -eq 0 ]
}

@test "pendiente: contract-test-guard toma la rama del repositorio de GIT_DIR" {
  two_repos
  mkdir -p "$REAL/.claude/contracts"
  echo tests/sellado.bats > "$REAL/.claude/contracts/allowlist.txt"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  git -C "$REAL" checkout -q -b agent/x
  json='{"tool_name":"Edit","tool_input":{"file_path":"tests/sellado.bats"}}'
  hook_in_real contract-test-guard.sh "$json" CLAUDE_PROJECT_DIR="$REAL"
  [ "$status" -eq 2 ]
  hook_in_real contract-test-guard.sh "$json" CLAUDE_PROJECT_DIR="$REAL" GIT_DIR="$OTHER/.git"
  [ "$status" -eq 0 ]
}

@test "pendiente: project-isolation-gate toma la raíz de GIT_WORK_TREE sin variables de proyecto" {
  two_repos
  mkdir -p "$REAL/.savia" "$REAL/projects/uno" "$REAL/projects/dos"
  echo uno > "$REAL/.savia/active-project"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  json='{"tool_name":"Read","tool_input":{"file_path":"projects/dos/x"}}'
  local sin=(-u CLAUDE_PROJECT_DIR -u SAVIA_WORKSPACE_DIR -u SAVIA_ACTIVE_PROJECT -u SAVIA_ALLOW_CROSS_PROJECT)
  hook_in_real project-isolation-gate.sh "$json" "${sin[@]}"
  [ "$status" -eq 2 ]
  hook_in_real project-isolation-gate.sh "$json" "${sin[@]}" GIT_DIR="$REAL/.git" GIT_WORK_TREE="$OTHER"
  [ "$status" -eq 0 ]
}
