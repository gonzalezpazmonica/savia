#!/usr/bin/env bash
# safe-env.sh — binarios de confianza para los guards de autoridad.
#
# El PATH heredado por la sesión empieza por directorios que el propio agente puede escribir
# (~/.savia/node/bin, ~/.local/bin, ~/.bun/bin, a veces /usr/local/bin). Un `jq` plantado ahí que
# sale 0 con salida vacía hacía que block-force-push y data-sovereignty-gate leyeran «nada que
# evaluar» y dejaran pasar. Esta librería resuelve los binarios solo desde directorios del sistema
# que el usuario actual NO puede escribir.
#
#   savia_safe_path      → fija PATH a esos directorios y quita variables que redirigen git/python/bash.
#   savia_trusted_bin X  → imprime la ruta absoluta de X en esos directorios (rc 1 si no hay).
#   savia_jq_ok          → 0 si el jq resuelto responde como un jq de verdad.
#
# SAVIA_TRUSTED_BIN_DIRS (separado por «:») sustituye la lista por defecto, para instalaciones donde
# jq o python3 solo están en un directorio del usuario (macOS con Homebrew:
# SAVIA_TRUSTED_BIN_DIRS=/usr/bin:/bin:/opt/homebrew/bin). Es decisión de la operadora y se acepta tal
# cual: un directorio escribible por el agente vuelve a abrir el vector. No añade una vía nueva: quien
# controla el entorno del hook ya puede apagarlo (SAVIA_SHIELD_ENABLED=false).

_savia_trusted_dirs() {
  local d out="" uid="${EUID:-1}" explicit=0 list="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:/opt/local/bin"
  if [[ -n "${SAVIA_TRUSTED_BIN_DIRS:-}" ]]; then list="$SAVIA_TRUSTED_BIN_DIRS"; explicit=1; fi
  local IFS=':'
  for d in $list; do
    [[ -n "$d" && "$d" == /* && -d "$d" ]] || continue
    case ":$out:" in *":$d:"*) continue ;; esac
    # Por defecto, solo directorios que el usuario actual no puede escribir.
    [[ $explicit -eq 0 && "$uid" != "0" && -w "$d" ]] && continue
    out="${out:+$out:}$d"
  done
  printf '%s' "${out:-/usr/bin:/bin}"
}

savia_safe_path() {
  PATH="$(_savia_trusted_dirs)"
  export PATH
  unset BASH_ENV ENV GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_EXEC_PATH GIT_CEILING_DIRECTORIES PYTHONPATH PYTHONHOME PYTHONSTARTUP
  hash -r 2>/dev/null || true
  savia_timeout_fallback
}

# Sin un `timeout` de confianza (macOS sin coreutils, Homebrew excluido por escribible) `timeout 3 cat`
# fallaba con «command not found», stdin quedaba vacío y los guards permitían sin analizar (revisión
# #1698 fusion5, P1). Se define una función `timeout` que quita las opciones y la duración y ejecuta el
# programa tal cual; las funciones las heredan las subshells `$(...)`. El hook ya corre con el tope
# propio de Claude Code, y stdin llega cerrado.
savia_timeout_fallback() {
  savia_trusted_bin timeout >/dev/null 2>&1 && return 0
  timeout() {
    while [[ $# -gt 0 && "$1" == -* ]]; do
      case "$1" in -s|-k|--signal|--kill-after) shift 2 ;; *) shift ;; esac
    done
    shift  # duración
    "$@"
  }
}

savia_trusted_bin() {
  local name="$1" d
  local IFS=':'
  for d in $(_savia_trusted_dirs); do
    if [[ -x "$d/$name" && ! -d "$d/$name" ]]; then
      printf '%s\n' "$d/$name"
      return 0
    fi
  done
  return 1
}

# savia_git_repo_state <dir> <abs> → ignored | public | norepo | nogit | error. Solo cuenta lo que ignora
# el propio repo (revisión #1698 r1, P2-3; paridad con data-sovereignty-gate.ts): sin configuración
# global ni de sistema, sin excludesFile global (git usa ~/.config/git/ignore aunque no haya
# configuración) y sin ninguna variable GIT_* heredada (GIT_CONFIG_COUNT, GIT_COMMON_DIR…). Todo eso lo
# puede escribir el agente, y un `*` ahí hacía «ignorado» cualquier destino. Solo «not a git
# repository» es «fuera de repo»; cualquier otro error (dubious ownership…) es «error» y no exime.
savia_git_repo_state() {
  local dir="$1" abs="$2" g err
  g="$(savia_trusted_bin git)" || { echo nogit; return; }
  # Un symlink ignorado puede apuntar a un fichero público (revisión #1698 f8, P1): se juzga el destino
  # real. Sin poder resolverlo (ni realpath -m ni python3 de confianza) o con un enlace colgante: error
  # (no exime, se escanea). El destino puede no existir todavía: se resuelve el tramo existente.
  local real="" rp py
  if [[ -L "$abs" && ! -e "$abs" ]]; then echo error; return; fi
  if rp="$(savia_trusted_bin realpath)"; then real="$("$rp" -m -- "$abs" 2>/dev/null)" || real=""; fi
  if [[ -z "$real" ]] && py="$(savia_trusted_bin python3)"; then
    real="$("$py" -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$abs" 2>/dev/null)" || real=""
  fi
  [[ -n "$real" ]] || { echo error; return; }
  if [[ "$real" != "$abs" ]]; then
    abs="$real"
    dir=$(dirname "$abs")
    while [[ ! -d "$dir" && "$dir" != "/" ]]; do dir=$(dirname "$dir"); done
  fi
  (
    for _v in $(compgen -e GIT_); do unset "$_v"; done
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
    if ! err=$("$g" -c core.excludesFile=/dev/null -C "$dir" rev-parse --show-toplevel 2>&1 >/dev/null); then
      case "$err" in *"not a git repository"*) echo norepo ;; *) echo error ;; esac
      exit 0
    fi
    if "$g" -c core.excludesFile=/dev/null -C "$dir" check-ignore -q -- "$abs" 2>/dev/null; then echo ignored; else echo public; fi
  )
}

savia_jq_ok() {
  command -v jq >/dev/null 2>&1 || return 1
  [[ "$(printf '{"a":"savia-jq-ok"}' | jq -r '.a' 2>/dev/null)" == "savia-jq-ok" ]]
}
