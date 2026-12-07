#!/usr/bin/env bats
# tests/test-path-contain-lib.bats — L13: contención de rutas por identificadores.
# Helper común scripts/lib/path-contain.sh, su consumidor agent-surface-guard.sh
# safe_rm_rf (borrado con contención al ejecutarse) y el lint sintáctico de borrados
# recursivos con variable contra la lista base scripts/path-contain.baseline.

REPO="${BATS_TEST_DIRNAME}/.."
LIB="${REPO}/scripts/lib/path-contain.sh"
LINT="${REPO}/scripts/path-contain-lint.sh"
GUARD="${REPO}/scripts/agent-surface-guard.sh"

setup() {
  W="$(mktemp -d)"
  ROOT="${W}/r/ws"
  mkdir -p "$ROOT" "${W}/r/ws-evil" "${W}/fuera"
  # shellcheck source=/dev/null
  source "$LIB"
}

teardown() {
  [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"
}

# ── require_safe_id ──────────────────────────────────────────────────────────

@test "require_safe_id rechaza recorridos, barras, vacío, punto y salto de línea" {
  local bad
  for bad in ".." "../x" "a/b" "/abs" "" "." $'a\nb' "a b" "x..y"; do
    run require_safe_id "$bad"
    [[ "$status" -ne 0 ]] || { echo "aceptó: [$bad]"; return 1; }
  done
}

@test "require_safe_id acepta run-1.a_b" {
  run require_safe_id "run-1.a_b"
  [[ "$status" -eq 0 ]]
}

# ── require_contained ────────────────────────────────────────────────────────

@test "require_contained acepta ROOT y rutas bajo ROOT, también inexistentes" {
  run require_contained "$ROOT" "$ROOT"
  [[ "$status" -eq 0 ]]
  run require_contained "$ROOT" "${ROOT}/run-1/surface.json"
  [[ "$status" -eq 0 ]]
}

@test "require_contained rechaza ../ que sale de ROOT" {
  run require_contained "$ROOT" "${ROOT}/../fuera"
  [[ "$status" -ne 0 ]]
  run require_contained "$ROOT" "${ROOT}/a/../../ws-evil"
  [[ "$status" -ne 0 ]]
}

@test "require_contained rechaza un ROOT con prefijo engañoso (/r/ws frente a /r/ws-evil)" {
  run require_contained "$ROOT" "${W}/r/ws-evil"
  [[ "$status" -ne 0 ]]
  run require_contained "$ROOT" "${W}/r/ws-evil/x"
  [[ "$status" -ne 0 ]]
}

@test "require_contained rechaza un enlace simbólico dentro de ROOT que apunta fuera" {
  ln -s "${W}/fuera" "${ROOT}/escape"
  run require_contained "$ROOT" "${ROOT}/escape"
  [[ "$status" -ne 0 ]]
  run require_contained "$ROOT" "${ROOT}/escape/sub/file"
  [[ "$status" -ne 0 ]]
}

@test "require_contained acepta un enlace simbólico que se queda dentro de ROOT" {
  mkdir -p "${ROOT}/real"
  ln -s "${ROOT}/real" "${ROOT}/alias"
  run require_contained "$ROOT" "${ROOT}/alias/x"
  [[ "$status" -eq 0 ]]
}

@test "require_contained rechaza argumentos vacíos" {
  run require_contained "" "${ROOT}/x"
  [[ "$status" -ne 0 ]]
  run require_contained "$ROOT" ""
  [[ "$status" -ne 0 ]]
}

@test "require_contained falla cerrado si realpath no está disponible" {
  # Un PATH sin realpath: la función debe rechazar, no aceptar por defecto.
  mkdir -p "${W}/bin"
  run env PATH="${W}/bin" /bin/bash -c 'source "$1"; require_contained "$2" "$2/x"' _ "$LIB" "$ROOT"
  [[ "$status" -ne 0 ]]
}

@test "require_contained falla cerrado si realpath falla" {
  mkdir -p "${W}/bin"
  printf '#!/bin/sh\nexit 3\n' > "${W}/bin/realpath"
  chmod +x "${W}/bin/realpath"
  run env PATH="${W}/bin:/usr/bin:/bin" bash -c 'source "$1"; require_contained "$2" "$2/x"' _ "$LIB" "$ROOT"
  [[ "$status" -ne 0 ]]
}

# ── Consumidor real: agent-surface-guard.sh ──────────────────────────────────

@test "agent-surface-guard.sh carga el helper y lo usa sobre run_dir" {
  grep -q 'lib/path-contain.sh' "$GUARD"
  grep -q 'require_safe_id' "$GUARD"
  grep -qE 'require_contained "\$\{?EVO_DIR\}?"' "$GUARD"
}

@test "agent-surface-guard declare no escribe por un enlace simbólico de .evo que sale fuera" {
  git -C "$W" init -q
  mkdir -p "${W}/.evo"
  ln -s "${W}/fuera" "${W}/.evo/run-x"
  run env SAVIA_WORKSPACE_DIR="$W" SAVIA_EVO_DIR="${W}/.evo" bash "$GUARD" declare --run-id run-x --editable "output/"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"run-id"* ]]
  [[ ! -e "${W}/fuera/surface.json" ]]
}

# ── Lint de repo: rm -rf "$…" sin pasar por el helper ───────────────────────

_fixture() {
  mkdir -p "${W}/repo/scripts"
  : > "${W}/repo/scripts/path-contain.baseline"
}

@test "lint: un rm -rf \"\$var\" nuevo sin helper ni lista base falla" {
  _fixture
  printf '#!/bin/bash\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"vault_path"* ]]
}

@test "lint: la misma entrada en la lista base pasa" {
  _fixture
  printf '#!/bin/bash\nrm -rf "${vault_path}/x"\n' > "${W}/repo/scripts/a.sh"
  printf 'scripts/a.sh\tvault_path\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
}

# Sustituye a «una variable que pasó por require_contained pasa sin lista base»: con el
# lint sintáctico una comprobación previa ya no exime el rm; lo que pasa es safe_rm_rf.
@test "lint: una variable que pasó por require_contained ya no exime un rm -rf directo" {
  _fixture
  printf '#!/bin/bash\nrequire_contained "$ROOT" "$vault_path" || exit 1\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"vault_path"* ]]
}

@test "lint: la misma variable borrada con safe_rm_rf pasa sin lista base" {
  _fixture
  printf '#!/bin/bash\nsafe_rm_rf "$ROOT" "$vault_path" || exit 1\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
}

@test "lint: require_contained después del rm no cuenta" {
  _fixture
  printf '#!/bin/bash\nrm -rf "$vault_path"\nrequire_contained "$ROOT" "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

@test "lint: un require_contained comentado antes del rm no cuenta" {
  _fixture
  printf '#!/bin/bash\n# require_contained "$ROOT" "$vault_path"\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"vault_path"* ]]
}

@test "lint: un require_contained en un comentario de final de línea no cuenta" {
  _fixture
  printf '#!/bin/bash\ntrue # require_contained "$ROOT" "$vault_path"\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

@test "lint: require_contained dentro de una cadena o de un echo no cuenta" {
  _fixture
  printf '#!/bin/bash\necho "require_contained $ROOT $vault_path"\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

@test "lint: una comprobación cuyo fallo se ignora (|| true) no cuenta" {
  _fixture
  printf '#!/bin/bash\nrequire_contained "$ROOT" "$vault_path" || true\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

# Sustituye a «require_contained tras && o if ! sigue contando» (el rm pasaba): ahora el
# rm directo es hallazgo tras if ! o &&, y las mismas formas con safe_rm_rf quedan limpias.
@test "lint: tras if ! o && con require_contained, el rm -rf directo es hallazgo" {
  _fixture
  printf '#!/bin/bash\nif ! require_contained "$ROOT" "$vault_path"; then exit 1; fi\nrm -rf "$vault_path"\n[ -n "$x" ] && require_contained "$ROOT" "$other" && rm -rf "$other"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"vault_path"* && "$output" == *"other"* ]]
}

@test "lint: tras if ! o &&, safe_rm_rf queda limpio" {
  _fixture
  printf '#!/bin/bash\nif ! safe_rm_rf "$ROOT" "$vault_path"; then exit 1; fi\n[ -n "$x" ] && safe_rm_rf "$ROOT" "$other"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
}

# Casos de las rondas del lint de flujo, ahora regresión del lint sintáctico: con cualquier
# comprobación previa (corte o no), el rm directo de "$v" es hallazgo; el mismo borrado con
# safe_rm_rf "$ROOT" "$v" queda limpio.
_lint_falla() {
  _fixture
  printf '#!/bin/bash\n%b\nrm -rf "$v"\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"v"* ]]
  printf '#!/bin/bash\n%b\nsafe_rm_rf "$ROOT" "$v"\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}
# Igual, pero el rm va dentro del propio CUERPO (el rm directo se cambia por safe_rm_rf).
_lint_falla_inline() {
  _fixture
  local safe="${1//rm -rf /safe_rm_rf \"\$ROOT\" }"
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"v"* ]]
  printf '#!/bin/bash\n%b\n' "$safe" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "lint P2-1: require_contained suelto, sin cortar el flujo, no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v"'
}

@test "lint P2-1: require_contained || echo aviso no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v" || echo aviso'
}

@test "lint P2-1: require_contained seguido de ; true no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v"; true'
}

@test "lint P2-1: true || require_contained (nunca se ejecuta) no cuenta" {
  _lint_falla 'true || require_contained "$ROOT" "$v"'
}

@test "lint P2-1: true || x && require_contained ... || exit (el || previo salta la comprobación) no cuenta" {
  _lint_falla 'true || [ -n "$x" ] && require_contained "$ROOT" "$v" || exit 1'
}

@test "lint P2-1: una tubería previa a la comprobación no cuenta" {
  _lint_falla 'echo hola | cat && require_contained "$ROOT" "$v" || exit 1'
}

@test "lint P2-1: require_contained en segundo plano (&) no cuenta" {
  _lint_falla 'require_contained "$ROOT" "$v" &'
}

@test "lint P2-1: require_contained dentro de un heredoc no cuenta" {
  _lint_falla 'cat <<EOF\nrequire_contained "$ROOT" "$v" || exit 1\nEOF'
}

@test "lint P2-1: if ! require_contained con un then que no corta no cuenta" {
  _lint_falla 'if ! require_contained "$ROOT" "$v"; then echo aviso; fi'
}

# Sustituye a «formas que sí cortan el flujo cuentan»: las mismas formas ya no eximen el rm
# directo (hallazgo) y con safe_rm_rf quedan limpias.
@test "lint P2-1: las formas que cortan el flujo ya no eximen el rm directo (|| exit, || { exit }, || die, && rm, if ! then exit, continuación con barra)" {
  _lint_falla 'require_contained "$ROOT" "$v" || exit 1'
  _lint_falla 'require_contained "$ROOT" "$v" || { echo mal; exit 1; }'
  _lint_falla 'die() { echo "$1" >&2; exit 1; }\nrequire_contained "$ROOT" "$v" || die "fuera"'
  _lint_falla_inline 'require_contained "$ROOT" "$v" && rm -rf "$v"'
  _lint_falla 'if ! require_contained "$ROOT" "$v"; then\n  exit 1\nfi'
  _lint_falla 'source lib.sh \\\n  && require_contained "$ROOT" "$v" \\\n  || { echo mal; exit 1; }'
  _lint_falla 'require_contained "$ROOT" "$v" \\\n  || { echo mal; exit 0; }'
}

# r2 P2-1: heredoc con delimitador entre comillas (la forma más habitual del repo).
@test "lint r2 P2-1: require_contained dentro de un heredoc <<'EOF' no cuenta" {
  _lint_falla "cat <<'EOF'\nrequire_contained \"\$ROOT\" \"\$v\" || exit 1\nEOF"
}

@test "lint r2 P2-1: require_contained dentro de un heredoc <<\"EOF\" no cuenta" {
  _lint_falla "cat <<\"EOF\"\nrequire_contained \"\$ROOT\" \"\$v\" || exit 1\nEOF"
}

@test "lint r2 P2-1: require_contained dentro de un heredoc <<-'EOF' no cuenta" {
  _lint_falla "cat <<-'EOF'\n\trequire_contained \"\$ROOT\" \"\$v\" || exit 1\n\tEOF"
}

# Sustituye a «tras un heredoc entrecomillado, una comprobación real sigue contando».
@test "lint r2 P2-1: tras un heredoc entrecomillado, la comprobación real ya no exime el rm directo" {
  _lint_falla "cat <<'EOF'\nhola\nEOF\nrequire_contained \"\$ROOT\" \"\$v\" || exit 1"
}

# r2 P2-2: exit dentro de un subshell solo sale del subshell.
@test "lint r2 P2-2: ( require_contained || exit 1 ) en subshell no cuenta" {
  _lint_falla '( require_contained "$ROOT" "$v" || exit 1 )'
}

# Sustituye a «{ require_contained || exit 1; } en grupo sí cuenta».
@test "lint r2 P2-2: { require_contained || exit 1; } en grupo ya no exime el rm directo" {
  _lint_falla '{ require_contained "$ROOT" "$v" || exit 1; }'
}

# r2 P2-3: un ! sin if/while delante no abre una ventana de corte.
@test "lint r2 P2-3: ! require_contained sin if, con exit posterior al rm, no cuenta" {
  _fixture
  printf '#!/bin/bash\n! require_contained "$ROOT" "$v"\nrm -rf "$v"\nexit 0\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

# r1 P2-2: una cadena con separador delante no es una orden.
@test "lint P2-2: una cadena con ; require_contained dentro no cuenta" {
  _lint_falla 'msg="; require_contained $ROOT $v || exit 1"'
}

@test "lint P2-3: la lista base no conserva la entrada del propio lint" {
  run grep -c '^scripts/path-contain-lint.sh' "$REPO/scripts/path-contain.baseline"
  [[ "$output" == "0" ]]
}

@test "lint P2-3: el lint no tiene el espacio comido en la asignación de base" {
  run grep -c 'base =os.path' "$REPO/scripts/path-contain-lint.sh"
  [[ "$output" == "0" ]]
}

@test "lint: una entrada de la lista base que ya no casa avisa sin fallar" {
  _fixture
  printf 'scripts/gone.sh\told_dir\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"scripts/gone.sh"*"old_dir"* ]]
}

@test "lint: sin lista base falla cerrado" {
  mkdir -p "${W}/repo/scripts"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
}

@test "lint: con locale no C compara en orden de bytes (comm sin avisos de orden)" {
  # En es_ES/en_US, sort y comm ordenan distinto las líneas con tabulador y
  # comm avisa de entrada desordenada: la diferencia puede salir mal.
  local loc=""
  for l in es_ES.utf8 en_US.utf8; do
    locale -a 2>/dev/null | grep -qx "$l" && { loc="$l"; break; }
  done
  [[ -n "$loc" ]] || skip "sin locale es_ES ni en_US instalado"
  run env LC_ALL="$loc" bash "$LINT" --root "$REPO"
  echo "$output"
  [[ "$output" != *"comm:"* ]]
}

@test "lint de repo: scripts/ contra scripts/path-contain.baseline sin entradas nuevas" {
  run bash "$LINT" --root "$REPO"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# ── ratchet de la lista base (revisión de Codex, PR 1771) ────────────────────

_repo_git() {
  _fixture
  printf '#!/bin/bash\nrm -rf "$vault_path"\n' > "${W}/repo/scripts/a.sh"
  printf 'scripts/a.sh\tvault_path\n' > "${W}/repo/scripts/path-contain.baseline"
  git -C "${W}/repo" init -q
  git -C "${W}/repo" add -A
  git -C "${W}/repo" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m base
}

@test "lint ratchet: una entrada añadida a la lista base respecto a la referencia falla" {
  _repo_git
  printf '#!/bin/bash\nrm -rf "$vault_path"\nrm -rf "$otro"\n' > "${W}/repo/scripts/a.sh"
  printf 'scripts/a.sh\tvault_path\nscripts/a.sh\totro\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash "$LINT" --root "${W}/repo" --base-ref HEAD
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"*"otro"* ]]
}

@test "lint ratchet: una lista base igual o menor que la referencia pasa" {
  _repo_git
  run bash "$LINT" --root "${W}/repo" --base-ref HEAD
  [[ "$status" -eq 0 ]]
}

@test "lint ratchet: una referencia ilegible falla cerrado" {
  _repo_git
  run bash "$LINT" --root "${W}/repo" --base-ref no-existe-esta-ref
  # rc 1 (no rc 2 del «uso:» por opción desconocida) y el motivo dicho (r1 P2-3)
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "lint ratchet: una referencia válida sin lista base (arranque) pasa con aviso explícito" {
  _repo_git
  # Referencia legible cuyo árbol no trae scripts/path-contain.baseline: es el caso de
  # la primera PR que introduce la lista (main aún no la tiene). Se acepta, avisando.
  git -C "${W}/repo" rm -q scripts/path-contain.baseline
  git -C "${W}/repo" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m sin-lista
  git -C "${W}/repo" tag sin-lista
  printf 'scripts/a.sh\tvault_path\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash "$LINT" --root "${W}/repo" --base-ref sin-lista
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"AVISO"*"no existe"* ]]
}

@test "lint ratchet: el check obligatorio (validate-ci-local --fresh-only) lo ejecuta contra origin/main y falla si la lista crece" {
  local table row check
  table="$(awk "/^FRESH_CHECKS_DEFAULT='/{f=1;sub(/^FRESH_CHECKS_DEFAULT='/,\"\")} f{print} f&&/'\$/{exit}" "${REPO}/scripts/validate-ci-local.sh")"
  row="$(grep -F 'path-contain-lint.sh' <<<"$table")"
  [[ -n "$row" ]]
  IFS='|' read -r _ check _ <<<"$row"
  [[ "$check" == *"--base-ref origin/main"* ]]
  [[ "$check" != *"sam.py check"* && "$check" != *"verify --only scm"* ]]
  _repo_git
  cp "$LINT" "${W}/repo/scripts/path-contain-lint.sh"
  # una entrada cualquiera de la lista base que el check debe comparar con la referencia
  printf 'scripts/path-contain-lint.sh\tVAR\n' >> "${W}/repo/scripts/path-contain.baseline"
  git -C "${W}/repo" add -A
  git -C "${W}/repo" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m lint
  git -C "${W}/repo" update-ref refs/remotes/origin/main HEAD
  run bash -c "cd '${W}/repo' && $check"
  echo "$output"
  [[ "$status" -eq 0 ]]
  printf '#!/bin/bash\nrm -rf "$vault_path"\nrm -rf "$otro"\n' > "${W}/repo/scripts/a.sh"
  printf 'scripts/a.sh\tvault_path\nscripts/a.sh\totro\nscripts/path-contain-lint.sh\tVAR\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash -c "cd '${W}/repo' && $check"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"crece"* ]]
}

# ── ci-selector-propias-mutantes.sh: la guarda aborta, no solo omite el rm ──

@test "mutantes: con W/m enlazado fuera, el script aborta sin escribir en el destino del enlace" {
  mkdir -p "${W}/trabajo"
  ln -s "${W}/fuera" "${W}/trabajo/m"
  run bash "${REPO}/scripts/ci-selector-propias-mutantes.sh" "${W}/trabajo"
  [[ "$status" -ne 0 ]]
  # El fallo tiene que venir de la guarda, no de un source roto o un argumento ausente (r1 P2-2)
  [[ "$output" == *"ABORTA"* ]]
  [[ ! -e "${W}/fuera/tests" ]]
  [[ ! -e "${W}/fuera/scripts" ]]
}
