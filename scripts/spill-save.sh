#!/usr/bin/env bash
# spill-save.sh — SE-326 S2: persiste output oversized a fichero privado.
#
# Inspirado en deepseek-harness packages/spill/spill-local + spill-policy (SE-326).
#
# Escribe el contenido COMPLETO bajo output/spill/{session}/{random}-{safeName}
# con permisos seguros (dir 0700, fichero 0o600 + open 'wx' exclusivo) para que
# un symlink plantado no pueda redirigir la escritura. Devuelve locator + hint.
#
# Best-effort: si la escritura falla (permisos, ENOSPC) → exit 1 SIN tocar nada,
# el caller conserva el output inline original.
#
# Uso:
#   spill-save.sh --session <id> --name <suggested_name> --file <src_path>
#   echo "$OUTPUT" | spill-save.sh --session <id> --name <name>
#
# Exit: 0 + preview/locator en stdout | 1 fallo de almacenamiento
set -uo pipefail

SESSION="${SAVIA_SESSION_ID:-default}"
NAME=""
SRC_FILE=""
SPILL_ROOT="${SPILL_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)/output/spill}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --session) SESSION="$2"; shift 2 ;;
    --name)    NAME="$2";    shift 2 ;;
    --file)    SRC_FILE="$2"; shift 2 ;;
    *)         shift ;;
  esac
done

# ── Sanitizar nombre sugerido a un único segmento de path ────────────────────
[[ -z "$NAME" ]] && NAME="output.txt"
SAFE_NAME=$(printf '%s' "$NAME" | tr '/\\' '__' | tr -cd '[:alnum:]._-')
[[ -z "$SAFE_NAME" ]] && SAFE_NAME="output.txt"

# ── Root privado + sesión hash ──────────────────────────────────────────────
if [[ -n "$SRC_FILE" && ! -f "$SRC_FILE" ]]; then
  echo "[spill] ERROR: origen no existe: $SRC_FILE" >&2
  exit 1
fi

# La sesión también es un único segmento: ".." o "/" no pueden salir del root.
SAFE_SESSION=$(printf '%s' "$SESSION" | tr '/\\' '__' | tr -cd '[:alnum:]._-')
[[ -z "$SAFE_SESSION" || "$SAFE_SESSION" == "." || "$SAFE_SESSION" == ".." ]] && SAFE_SESSION="default"
SESSION_DIR="$SPILL_ROOT/$SAFE_SESSION"

# Ningún componente de la ruta raíz puede ser enlace: se comprueba SPILL_ROOT y
# cada ancestro hasta la raíz del repo (o, fuera del repo, los dos niveles sobre
# SPILL_ROOT), antes y después de crear el directorio.
_REPO_TOP="$(git rev-parse --show-toplevel 2>/dev/null || true)"
_no_symlink_path() {
  local p="$1" n=0
  while [[ "$p" != "/" && "$p" != "." && -n "$p" ]]; do
    [[ -L "$p" ]] && return 1
    if [[ -n "$_REPO_TOP" && "$p" == "$_REPO_TOP" ]]; then _BOUNDARY="$p"; return 0; fi
    n=$((n + 1))
    if [[ -z "$_REPO_TOP" || "$SPILL_ROOT" != "$_REPO_TOP"/* ]]; then
      [[ $n -ge 3 ]] && { _BOUNDARY="$p"; return 0; }
    fi
    p="$(dirname "$p")"
  done
  _BOUNDARY="$p"
  return 0
}
_BOUNDARY="/"
if ! _no_symlink_path "$SESSION_DIR"; then
  echo "[spill] ERROR: la ruta de spill contiene un symlink: $SESSION_DIR" >&2
  exit 1
fi
if ! mkdir -p "$SESSION_DIR" 2>/dev/null; then
  echo "[spill] ERROR: no se pudo crear $SESSION_DIR" >&2
  exit 1
fi
if ! _no_symlink_path "$SESSION_DIR"; then
  echo "[spill] ERROR: la ruta de spill cambió a symlink: $SESSION_DIR" >&2
  exit 1
fi
# Los permisos (0700) los fija más abajo el fchmod sobre el descriptor, no un chmod por ruta.

# ── Nombre final: random + safeName ─────────────────────────────────────────
RANDOM_SUFFIX="$(od -An -N6 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
if [[ -z "$RANDOM_SUFFIX" ]]; then
  RANDOM_SUFFIX="$$$(date +%s)"
fi
DEST="$SESSION_DIR/${RANDOM_SUFFIX}-${SAFE_NAME}"

# ── Escritura exclusiva anclada a descriptores de directorio ────────────────
# La ruta se recorre desde _BOUNDARY (ancestro confiable) con O_NOFOLLOW por
# componente y la escritura usa dir_fd: un symlink plantado entre la
# comprobación de bash y la escritura no puede redirigirla (TOCTOU).
if ! python3 -c "
import os, sys
boundary, session_dir, name, src = sys.argv[1:5]
rel = os.path.relpath(session_dir, boundary)
flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
dfd = os.open(os.path.realpath(boundary), os.O_RDONLY | os.O_DIRECTORY)
try:
    for part in [c for c in rel.split(os.sep) if c not in ('', '.')]:
        if part == '..':
            raise OSError('componente invalido')
        try:
            os.mkdir(part, 0o700, dir_fd=dfd)
        except FileExistsError:
            pass
        nfd = os.open(part, flags, dir_fd=dfd)
        os.close(dfd)
        dfd = nfd
    os.fchmod(dfd, 0o700)
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=dfd)
    try:
        with os.fdopen(fd, 'wb') as fout:
            if src:
                with open(src, 'rb') as fin:
                    fout.write(fin.read())
            else:
                fout.write(sys.stdin.buffer.read())
    except BaseException:
        try: os.unlink(name, dir_fd=dfd)
        except OSError: pass
        raise
finally:
    os.close(dfd)
" "$_BOUNDARY" "$SESSION_DIR" "${RANDOM_SUFFIX}-${SAFE_NAME}" "$SRC_FILE" 2>/dev/null; then
  echo "[spill] ERROR: no se pudo escribir $DEST" >&2
  exit 1
fi

BYTES=$(wc -c < "$DEST" 2>/dev/null || echo 0)

# ── Preview head/tail (≈40 líneas) + locator + hint ─────────────────────────
PREVIEW_LINES=20
HEAD_PREVIEW=$(sed -n "1,${PREVIEW_LINES}p" "$DEST" 2>/dev/null || true)
TAIL_PREVIEW=$(tail -n "$PREVIEW_LINES" "$DEST" 2>/dev/null || true)

BLOCK="--- preview (primeras ${PREVIEW_LINES} líneas) ---
${HEAD_PREVIEW}
--- preview (últimas ${PREVIEW_LINES} líneas) ---
${TAIL_PREVIEW}
--- fin preview ---
[spill] output completo en ${DEST} (${BYTES} bytes)
[spill] usa Read/Grep sobre esa ruta para el contenido íntegro"
printf '%s\n' "$BLOCK"

exit 0
