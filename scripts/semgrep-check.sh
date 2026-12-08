#!/usr/bin/env bash
# semgrep-check.sh — ¿Puede analizar la capa Semgrep del AST Quality Gate?
# Fuente única de la versión fijada de Semgrep (SE-453, enmienda 2026-12-01).
# Savia no instala Semgrep: la instalación es decisión de la persona.
#
# Uso: bash scripts/semgrep-check.sh            → 0 si está en la versión fijada, 1 si no
#      bash scripts/semgrep-check.sh --pinned   → imprime la versión fijada
set -uo pipefail

SEMGREP_PINNED_VERSION="1.187.0"
INSTALL_HINT="instálalo con la versión fijada: pipx install semgrep==${SEMGREP_PINNED_VERSION}"

if [[ "${1:-}" == "--pinned" ]]; then
  echo "$SEMGREP_PINNED_VERSION"
  exit 0
fi

if ! command -v semgrep &>/dev/null; then
  echo "semgrep no está instalado: la capa Semgrep del AST Quality Gate no analiza nada; ${INSTALL_HINT}"
  exit 1
fi

installed="$(semgrep --version 2>/dev/null | head -1 | tr -d '[:space:]')"
if [[ "$installed" != "$SEMGREP_PINNED_VERSION" ]]; then
  echo "semgrep ${installed:-desconocida} instalado, versión fijada ${SEMGREP_PINNED_VERSION}: las reglas del gate solo están verificadas con la fijada; ${INSTALL_HINT}"
  exit 1
fi

echo "semgrep ${installed} (versión fijada)"
exit 0
