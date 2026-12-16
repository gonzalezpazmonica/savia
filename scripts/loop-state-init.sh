#!/usr/bin/env bash
set -uo pipefail
# loop-state-init.sh — Inicializa STATE.md canónico para un skill autónomo
# SPEC: SE-228 Slice 1 — Loop State Schema
#
# Usage:
#   bash scripts/loop-state-init.sh --skill <nombre>
#   bash scripts/loop-state-init.sh --skill <nombre> --force
#   bash scripts/loop-state-init.sh --skill <nombre> --dry-run
#
# Exit codes:
#   0 — OK (creado o ya existía sin --force)
#   1 — Error (argumento faltante, fallo de escritura)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

SKILL_NAME=""
FORCE=false
DRY_RUN=false

# ── Parse args ──────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --skill)
      [[ -z "${2:-}" ]] && { echo "ERROR: --skill requires a value" >&2; exit 1; }
      SKILL_NAME="$2"
      shift 2
      ;;
    --force)
      FORCE=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --help|-h)
      sed -n '2,10p' "$0" | sed 's/^# //'
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$SKILL_NAME" ]]; then
  echo "ERROR: --skill <nombre> is required" >&2
  exit 1
fi

# Nombre de skill: un solo componente, sin «..» ni separadores (evita path traversal)
[[ "$SKILL_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$SKILL_NAME" != *..* ]] || { echo "ERROR: invalid --skill name (allowed: letters, digits, . _ -; no '..' or '/')" >&2; exit 1; }

# Guard único de escritura (rediseño r3 aud4). Idéntico en loop-run-log.sh,
# loop-state-init.sh y loop-state-prune.sh (un test lo verifica). Rechaza, con exit 1,
# un symlink en la base (con o sin barra final), en cada ancestro de la base dentro
# de la raíz del proyecto (p. ej. output/) o, si la base es externa, hasta «/»,
# en el directorio de la skill y en el
# fichero destino. Todo punto que cree, escriba o trunque estado pasa por aquí.
loop_guard_write() {
  local base="$1" skill="$2" fname="$3" root="$4" p
  while [[ "$base" == */ && "$base" != "/" ]]; do base="${base%/}"; done
  for p in "$base" "$base/$skill" "$base/$skill/$fname"; do
    if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
  done
  [[ "$base" == /* ]] || base="$PWD/$base"
  p="$base"
  if [[ "$base" == "$root"/* ]]; then
    # Base dentro del proyecto: ancestros hasta la raíz (la raíz puede colgar de un symlink legítimo).
    while [[ "$p" == "$root"/* ]]; do
      p="$(dirname "$p")"
      if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
    done
  else
    # Base personalizada fuera del proyecto: todos los ancestros hasta «/».
    while [[ "$p" != "/" && "$p" != "." ]]; do
      p="$(dirname "$p")"
      if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
    done
  fi
}
loop_guard_write "${PROJECT_ROOT}/output/loop-state" "$SKILL_NAME" STATE.md "$PROJECT_ROOT"
STATE_DIR="${PROJECT_ROOT}/output/loop-state/${SKILL_NAME}"
STATE_FILE="${STATE_DIR}/STATE.md"
NOW_UTC="$(date -u '+%Y-%m-%d %H:%M UTC')"

# ── Check if already exists ─────────────────────────────────────────────────
if [[ -f "$STATE_FILE" ]] && [[ "$FORCE" == false ]]; then
  echo "INFO: STATE.md already exists: ${STATE_FILE} (use --force to overwrite)"
  exit 0
fi

# ── Dry-run ─────────────────────────────────────────────────────────────────
if [[ "$DRY_RUN" == true ]]; then
  echo "DRY-RUN: would create ${STATE_FILE}"
  echo "DRY-RUN: skill = ${SKILL_NAME}"
  echo "DRY-RUN: Last run = ${NOW_UTC}"
  [[ "$FORCE" == true ]] && echo "DRY-RUN: --force active — would overwrite if exists"
  exit 0
fi

# ── Create directory ─────────────────────────────────────────────────────────
mkdir -p "$STATE_DIR"

# ── Write STATE.md from template ─────────────────────────────────────────────
cat > "$STATE_FILE" <<STATE_TEMPLATE
# Loop State — ${SKILL_NAME}

Last run: ${NOW_UTC}

## High Priority (loop actuando o esperando humano)

## Watch List

## Recently Resolved

## Noise / Ignored
STATE_TEMPLATE

echo "OK: created ${STATE_FILE}"
