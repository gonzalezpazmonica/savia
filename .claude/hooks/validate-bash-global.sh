#!/bin/bash
set -uo pipefail
# Binarios solo de directorios del sistema no escribibles (barrido-rutas 3): un jq o un python3
# plantado delante en PATH salía 0 sin escribir nada y el guard leía «nada que evaluar». Sin la
# librería no se puede garantizar: fallo cerrado.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/lib/safe-env.sh" 2>/dev/null || { echo "BLOQUEADO [validate-bash-global]: falta lib/safe-env.sh; no se puede evaluar." >&2; exit 2; }
savia_safe_path
ENTRY_PWD="$PWD"  # SE-383 P8: cwd de entrada, capturado antes de que las libs puedan cambiarlo
# validate-bash-global.sh — Validación global de comandos Bash peligrosos
# Usado por: settings.json (PreToolUse hook para toda la sesión)
# Profile tier: security — guard de autoridad (fusiones, sudo, borrado de la raíz,
# aprobaciones): corre en todos los perfiles, también en minimal (P0-1).
# hook-audit-detector: HOOK-03,HOOK-06
# (contiene regex de detección para `curl | bash` y `sudo`; SE-060 skip intencional)

# Read stdin JSON robustly — consume all available data with timeout
# Claude Code sends tool input as JSON on stdin to PreToolUse hooks.
# Uses timeout+cat instead of read -t (which requires trailing newline).
INPUT=""
if INPUT=$(timeout 3 cat 2>/dev/null); then
  :
fi

# SE-397 F5A: parse before environment/profile setup. Only an unambiguous,
# non-empty string outside the closed lexical trigger set may use the fast exit.
COMMAND=""
STRING_COMMAND=0
# Disparadores del analizador de fusiones (P1-5, HOLD P1-1/P2-1): palabras de fusión
# o aprobación, clientes de GitHub/HTTP, shells, ejecutores de texto, decodificadores
# y cualquier expansión (`$`, acento grave). Se aplica al texto en minúsculas y sin comillas.
_MG_ERE='merge|approve|review|graphql|gh|curl|wget|http|xh|sh|tmux|screen|alias|python|perl|node|ruby|php|awk|base64|xxd|openssl|zcat|gunzip|eval|source|(^|[^a-z])at([^a-z]|$)|[$`]'
if [[ -n "$INPUT" ]]; then
  PARSED=$(printf '%s' "$INPUT" | jq -r '
    if ((.tool_input.command? // null) | type) == "string" then
      "STRING\n" + .tool_input.command
    else
      "NON_STRING"
    end
  ' 2>/dev/null) || PARSED=""
  if [[ "$PARSED" == "STRING" ]]; then
    STRING_COMMAND=1
  elif [[ "$PARSED" == STRING$'\n'* ]]; then
    STRING_COMMAND=1
    COMMAND="${PARSED#*$'\n'}"
  fi
fi

if [[ "$STRING_COMMAND" -eq 1 && -n "$COMMAND" ]]; then
  COMMAND_LOWER="${COMMAND,,}"
  # Sin comillas ni barras: `gi''t co\mmit` es git commit para bash. Antes se borran
  # las continuaciones de línea (`\` + salto), como hace bash: `gi\<salto>t` es `git`.
  COMMAND_LOWER_PLAIN="${COMMAND_LOWER//$'\\\r\n'/}"; COMMAND_LOWER_PLAIN="${COMMAND_LOWER_PLAIN//$'\\\n'/}"
  COMMAND_LOWER_PLAIN=$(printf '%s' "$COMMAND_LOWER_PLAIN" | tr -d "\"'\\\\")
  RELEVANCE_ERE='(^|[^a-z0-9_])(git|rm|chmod|curl|gh|sudo|commit)([^a-z0-9_]|$)'
  # The legacy grep rules are intentionally not rewritten in F5A. Keep their
  # historical embedded-word matches on the full path as a conservative guard.
  LEGACY_RULE_ERE='git[[:space:]]+(commit|add)|rm[[:space:]]+-rf[[:space:]]+/|chmod[[:space:]]+777|curl[[:space:]]+.*\|[[:space:]]*(ba)?sh|gh[[:space:]]+pr[[:space:]]+review.*--approve|gh[[:space:]]+pr[[:space:]]+merge.*--admin|^[[:space:]]*sudo[[:space:]]'
  # P1-5: `merge`/`approve`/`review`/`graphql` en cualquier forma (mergePullRequest,
  # $G pr merge, gh pr review -a, GraphQL desde fichero…) van al analizador.
  # HOLD P1-1/P2-1: una orden con expansiones (`${G}h pr mer$'g'e`) no muestra ninguna
  # palabra, y un intérprete, ssh, tmux o `base64 -d | bash` la esconden: con
  # cualquiera de los disparadores del analizador (_MG_ERE) no se sale por el atajo.
  if ! [[ "$COMMAND_LOWER" =~ $RELEVANCE_ERE ]] \
    && ! [[ "$COMMAND_LOWER_PLAIN" =~ $RELEVANCE_ERE ]] \
    && ! [[ "$COMMAND_LOWER" =~ $LEGACY_RULE_ERE ]] \
    && ! [[ "$COMMAND_LOWER_PLAIN" =~ $_MG_ERE ]]; then
    exit 0
  fi
fi

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

# Preserve the legacy jq behavior for malformed, missing and non-string input.
if [[ "$STRING_COMMAND" -eq 0 && -n "$INPUT" ]]; then
  # SE-453 S2: sin jq degrada a grep; si no puede evaluar, sale 2.
  # shellcheck source=/dev/null
  source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"
  hook_extract_command "$INPUT" || exit 2
  COMMAND="$HOOK_COMMAND"
fi

if [[ -z "$COMMAND" ]]; then
  exit 0
fi

# Bloquear git commit/add en main SOLO para savia/pm-workspace
# Sale con 2 si el repo savia/pm-workspace de $1 está en main/master.
guard_main_target() {
  local dir="$1" top name branch
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || return 0
  name=$(basename "$top")
  [[ "$name" == "savia" || "$name" == "pm-workspace" ]] || return 0
  branch=$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null)
  if [[ "$branch" == "main" || "$branch" == "master" ]]; then
    echo "BLOQUEADO: rama '$branch' en $dir. Cambia a feature branch." >&2
    exit 2
  fi
}
# Prefiltro amplio sobre el texto sin comillas ni barras (como el resolvedor y
# el guard TS: `gi''t co\mmit` también cuenta). `git` solo basta (un alias
# puede hacer commit) y `commit` solo también (`$x commit` con x=git). Qué es
# una orden real lo decide el resolvedor. Antes se borran las continuaciones de
# línea (`\` + salto), como hace bash: `gi\<salto>t` es `git`. `stage` = `add`.
_PLAIN="${COMMAND//$'\\\r\n'/}"; _PLAIN="${_PLAIN//$'\\\n'/}"
_PLAIN=$(printf '%s' "$_PLAIN" | tr -d "\"'\\\\")
_HAS_GIT=""; _HAS_OP=""
grep -iqE '(^|[^[:alnum:]_])git([^[:alnum:]_]|$)' < <(echo "$_PLAIN") && _HAS_GIT=1
grep -iqE '(^|[^[:alnum:]_-])(commit(-tree)?|add|stage)([^[:alnum:]_-]|$)' < <(echo "$_PLAIN") && _HAS_OP=1
if [[ -n "$_HAS_GIT" ]] || grep -iqE '(^|[^[:alnum:]_-])commit(-tree)?([^[:alnum:]_-]|$)' < <(echo "$_PLAIN"); then
  GIT_DIR_TARGET="${CLAUDE_PROJECT_DIR:-${OPENCODE_PROJECT_DIR:-$PWD}}"
  if git -C "$ENTRY_PWD" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # SE-383 P8 (worktree-aware): el cwd de entrada manda sobre el proyecto.
    GIT_DIR_TARGET="$ENTRY_PWD"
  fi
  # El repo que importa es el DESTINO de cada `git commit|add` real (git -C,
  # cd encadenado con o sin comillas y con ~, variables literales); heredocs
  # y cadenas son texto. Destino no resoluble → GIT_DIR_TARGET (conservador).
  # Sin Python, sin resolvedor o si falla: BLOQUEAR lo que dice git y commit|add.
  RESOLVER="$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/git_op_targets.py"
  # `timeout` no viene de serie en macOS: sin él, el resolvedor corre sin límite.
  _TIMEOUT=(); command -v timeout >/dev/null 2>&1 && _TIMEOUT=(timeout 5)
  if command -v python3 >/dev/null 2>&1 \
     && OP_TARGETS=$(printf '%s' "$COMMAND" | "${_TIMEOUT[@]}" python3 "$RESOLVER" "$GIT_DIR_TARGET" 2>/dev/null); then
    while IFS=$'\t' read -r _op _dir; do
      [[ -n "$_op" ]] || continue
      if [[ -z "$_dir" ]]; then
        echo "BLOQUEADO: destino de git $_op no reconocido con certeza (fail-closed). Forma admitida: git -C <ruta> $_op …" >&2
        exit 2
      fi
      if git -C "$_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        guard_main_target "$_dir"
      else
        guard_main_target "$GIT_DIR_TARGET"
      fi
    done <<< "$OP_TARGETS"
  elif [[ -n "$_HAS_GIT" && -n "$_HAS_OP" ]] \
       || grep -iqE '(^|[^[:alnum:]_-])commit(-tree)?([^[:alnum:]_-]|$)' < <(echo "$_PLAIN"); then
    # Sin Python, timeout o fallo del resolvedor: fail-closed con git y commit|add|stage,
    # o con `commit` solo (`"$x" -C … commit`, x=git). `git status` sigue pasando.
    echo "BLOQUEADO: resolvedor de destino no disponible para git commit/add (fail-closed). Forma admitida: git -C <ruta> commit …" >&2
    exit 2
  fi

  # Opciones, configuración, variables y transportes de git que ejecutan un programa o
  # escriben un fichero desde órdenes de consulta, descarga o envío: mismo analizador
  # (`--programs`) que el port TS. Sin él, las formas reconocibles se frenan (fail-closed).
  if [[ -n "$_HAS_GIT" ]]; then
    if command -v python3 >/dev/null 2>&1 \
       && _PROGRAMS=$(printf '%s' "$COMMAND" | "${_TIMEOUT[@]}" python3 "$RESOLVER" --programs "$GIT_DIR_TARGET" 2>/dev/null); then
      if [[ -n "$_PROGRAMS" ]]; then
        echo "BLOQUEADO: ${_PROGRAMS%%$'\n'*}. Repite la orden sin esa forma." >&2
        exit 2
      fi
    else
      _PROGRAM_ERE='--(upl|rece|exe|ext|textc|outp|open|op[=[:space:]]|conf|templ|filt)|[[:space:]]-[A-Za-z]*[Ocuo]|ext::|GIT_[A-Z_]+=|PAGER=|difftool|foreach'
      if [[ "$_PLAIN" =~ $_PROGRAM_ERE ]]; then
        echo "BLOQUEADO: analizador de opciones de git no disponible (fail-closed); la orden puede ejecutar un programa o escribir." >&2
        exit 2
      fi
    fi
  fi
fi

# Bloquear rm -rf / (root)
if echo "$COMMAND" | grep -iE 'rm[[:space:]]+-rf[[:space:]]+/' > /dev/null; then
  echo "BLOQUEADO: rm -rf con ruta root. Operación potencialmente destructiva." >&2
  exit 2
fi

# Bloquear chmod 777
if echo "$COMMAND" | grep -iE 'chmod[[:space:]]+777' > /dev/null; then
  echo "BLOQUEADO: chmod 777 es inseguro. Usa permisos más restrictivos." >&2
  exit 2
fi

# Bloquear curl | bash (ejecución remota ciega)
if echo "$COMMAND" | grep -iE 'curl[[:space:]]+.*\|\s*(ba)?sh' > /dev/null; then
  echo "BLOQUEADO: curl | bash es inseguro. Descarga primero, revisa, luego ejecuta." >&2
  exit 2
fi

# Bloquear auto-aprobación de PRs (GitHub no lo permite y es mala práctica)
if echo "$COMMAND" | grep -iE 'gh[[:space:]]+pr[[:space:]]+review.*--approve' > /dev/null; then
  echo "BLOQUEADO: No puedes aprobar tu propio PR. Asigna un reviewer o usa branch protection." >&2
  exit 2
fi

# Bloquear merge directo sin revisión (bypass de branch protection)
if echo "$COMMAND" | grep -iE 'gh[[:space:]]+pr[[:space:]]+merge.*--admin' > /dev/null; then
  echo "BLOQUEADO: --admin bypass de protección de rama. Requiere revisión humana." >&2
  exit 2
fi

# P1-5: fusión o aprobación de PR por caminos alternativos (`gh api …/pulls/N/merge`,
# `command|env|exec gh pr merge`, `/usr/bin/gh`, `\gh`, comillas, `bash -c`, `eval`,
# subshells, GraphQL mergePullRequest, `gh pr review -a`). El analizador normaliza la
# orden (scripts/lib/merge_path_guard.py): 0 = permitido, 3 = bloqueado con motivo.
# Sin Python, timeout o cualquier otro fallo: BLOQUEAR (fail-closed). La fusión legítima
# va por scripts/merge-sprint.sh, cuya orden no contiene nada de esto.
# HOLD P1-1: no basta con la palabra literal (`gh pr mer$'g'e`, `m${X}erge`): se llama
# al analizador ante cualquier cliente de GitHub/HTTP, ejecutor de texto o expansión.
_PLAIN_LOWER="${_PLAIN,,}"
if [[ "$_PLAIN_LOWER" =~ $_MG_ERE ]]; then
  MERGE_GUARD="$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/merge_path_guard.py"
  _MG_TIMEOUT=(); command -v timeout >/dev/null 2>&1 && _MG_TIMEOUT=(timeout 5)
  _mg_rc=1; _mg_out=""
  if command -v python3 >/dev/null 2>&1 && [[ -f "$MERGE_GUARD" ]]; then
    _mg_out=$(printf '%s' "$COMMAND" | "${_MG_TIMEOUT[@]}" python3 -I "$MERGE_GUARD" 2>/dev/null); _mg_rc=$?
  fi
  if [[ $_mg_rc -eq 3 ]]; then
    echo "BLOQUEADO: ${_mg_out:-fusión o aprobación de PR}. La fusión va por scripts/merge-sprint.sh con grant de la operadora." >&2
    exit 2
  elif [[ $_mg_rc -ne 0 ]]; then
    echo "BLOQUEADO: analizador de fusiones no disponible o falló (rc=$_mg_rc, fail-closed); la orden puede fusionar o aprobar una PR." >&2
    exit 2
  fi
fi

# Bloquear sudo sin excepción explícita
# FIX: \s not POSIX ERE. Use [[:space:]] instead.
# Al inicio de cualquier orden: tras separador o subshell, y con prefijos (VAR=valor, env…).
# También dentro de un envoltorio limpio de sandbox (`bwrap … bash -c '<orden>'`), como hace el
# guard TS desde #1237 (unwrapSandbox, .opencode/plugins/lib/sandbox.ts): el gate de paridad de
# SE-510 D3.5 halló que TS lo bloqueaba y bash no. Si no es un envoltorio limpio, solo la original.
_unwrap_sandbox() {
  local cmd="$1" rest inner tail quote re
  # HOLD f11 P1-2: la última opción `-c`/`-lc`/`-ec`… seguida de comilla simple o doble (`bash -c "sudo x"`),
  # como unwrapSandbox del guard TS.
  [[ "${cmd#"${cmd%%[![:space:]]*}"}" == "bwrap "* ]] || { printf '%s' "$cmd"; return; }
  re="^(.*)[[:space:]]-[A-Za-z]*c[[:space:]]+(['\"])(.*)\$"
  [[ "$cmd" =~ $re ]] || { printf '%s' "$cmd"; return; }
  quote="${BASH_REMATCH[2]}"; rest="${BASH_REMATCH[3]}"
  [[ "$rest" == *"$quote"* ]] || { printf '%s' "$cmd"; return; }
  inner="${rest%"$quote"*}"; tail="${rest##*"$quote"}"
  [[ -n "$inner" && "$tail" =~ ^[\\\"[:space:]]*$ ]] || { printf '%s' "$cmd"; return; }
  if [[ "$quote" == "'" ]]; then
    printf '%s' "${inner//"'\\''"/"'"}"
  else
    printf '%s' "$inner" | sed -e 's/\\\(["\\$`]\)/\1/g'
  fi
}
SUDO_ERE='(^|[;&|(`]|\$\()[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|env|command|nohup|time|exec)[[:space:]]+)*sudo([[:space:]]|$)'
for _sudo_cmd in "$COMMAND" "$(_unwrap_sandbox "$COMMAND")"; do
  if echo "$_sudo_cmd" | grep -iE "$SUDO_ERE" > /dev/null; then
    echo "BLOQUEADO: sudo no permitido desde agentes. Solicita elevación al PM." >&2
    exit 2
  fi
done

exit 0
