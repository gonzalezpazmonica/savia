#!/usr/bin/env bash
# document-cycle-check.sh — aviso de la regla de parada de ciclos documentales.
# Ref: docs/rules/domain/document-cycle-stop.md
#
# Uso: bash scripts/document-cycle-check.sh [--root DIR] [--since YYYY-MM-DD]
#
# Recorre docs/specs/*.md. Cada sección cuyo encabezado (## o ###) empieza por
# «Enmienda» y lleva una fecha >= --since (por defecto, la entrada en vigor de la
# regla) debe contener, dentro de la propia sección, una línea
#   Motivo de la versión: <dato nuevo|consumidor nuevo|decisión humana|errata|seguridad> …
# Si falta o el motivo no es uno de esos, emite una línea «WARN document-cycle: …».
# Solo avisa: la salida es siempre 0. Quien decide si el ciclo sigue es la persona.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SINCE="2026-11-28"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    --since) SINCE="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "uso: $0 [--root DIR] [--since YYYY-MM-DD]" >&2; exit 0 ;;
  esac
done

[[ "$SINCE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "document-cycle: --since inválido: $SINCE" >&2; exit 0; }
[[ -d "$ROOT/docs/specs" ]] || exit 0

shopt -s nullglob
for f in "$ROOT"/docs/specs/*.md; do
  rel="${f#"$ROOT"/}"
  awk -v since="$SINCE" -v rel="$rel" '
    function flush() {
      if (open && !ok) printf "WARN document-cycle: %s: «%s» sin «Motivo de la versión:» admitido (dato nuevo, consumidor nuevo, decisión humana, errata, seguridad)\n", rel, head
      open = 0; ok = 0
    }
    /^#+ / {
      match($0, /^#+/); lvl = RLENGTH
      if (open && lvl <= open_lvl) flush()
      if (!open && (lvl == 2 || lvl == 3)) {
        h = substr($0, lvl + 2)
        if (h ~ /^Enmienda/ && match(h, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) {
          d = substr(h, RSTART, 10)
          if (d >= since) { open = 1; open_lvl = lvl; ok = 0; head = h }
        }
      }
      next
    }
    open && /Motivo de la versi(ó|o)n:/ {
      line = tolower($0); sub(/.*motivo de la versi(ó|o)n:[*_ ]*/, "", line)
      if (line ~ /^(dato nuevo|consumidor nuevo|decisi(ó|o)n humana|errata|seguridad)/) ok = 1
    }
    END { flush() }
  ' "$f"
done
exit 0
