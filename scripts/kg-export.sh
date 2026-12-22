#!/usr/bin/env bash
set -uo pipefail
# kg-export.sh — SE-218 S2: KG snapshot versionado (codebase-memory-mcp pattern)
# Ref: docs/propuestas/SE-218-codebase-memory-patterns.md
# Usage:
#   kg-export.sh export [--mode best|fast]   — exportar snapshot
#   kg-export.sh import                      — importar snapshot existente
#   kg-export.sh status                      — ver estado del snapshot

# ── Paths ─────────────────────────────────────────────────────────────────────

WORKSPACE_ROOT="${SAVIA_WORKSPACE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
KG_DB="${SAVIA_KG_DB:-$WORKSPACE_ROOT/output/knowledge-graph.db}"
SNAPSHOT_DIR="$WORKSPACE_ROOT/.savia-kg"
SNAPSHOT_FILE="$SNAPSHOT_DIR/graph.db.zst"
SNAPSHOT_META="$SNAPSHOT_DIR/meta.json"

# ── Helpers ───────────────────────────────────────────────────────────────────

_write_meta() {
  local mode="$1" file="$2"
  local sha; sha=$(sha256sum "$file" 2>/dev/null | cut -d' ' -f1 || echo "unknown")
  local ts; ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "now")
  printf '{"mode":"%s","file":"%s","sha256":"%s","exported_at":"%s"}\n' \
    "$mode" "$file" "$sha" "$ts" > "$SNAPSHOT_META"
}

_ensure_gitattributes() {
  local file="$1"
  local rel; rel="${file#$WORKSPACE_ROOT/}"
  local ga="$WORKSPACE_ROOT/.gitattributes"
  local line="$rel merge=ours"
  if [[ -f "$ga" ]]; then
    grep -qF "$rel" "$ga" || echo "$line" >> "$ga"
  else
    echo "$line" > "$ga"
  fi
}

# ── Subcommand: export ────────────────────────────────────────────────────────

export_snapshot() {
  local mode="${1:-best}"
  [[ "$mode" != "best" && "$mode" != "fast" ]] && echo "ERROR: mode must be best or fast" >&2 && exit 2

  mkdir -p "$SNAPSHOT_DIR"

  # Fail-closed: un export que falla (o que cambia de zst a gz) no puede dejar un
  # snapshot previo, posiblemente con datos que la política actual excluiría.
  # Se invalida todo antes de empezar; solo un export completo lo vuelve a crear.
  # Si el borrado falla (p. ej. directorio sin escritura), se aborta antes de
  # exportar: un snapshot previo no puede quedar pasando por bueno.
  if ! rm -f "$SNAPSHOT_FILE" "${SNAPSHOT_FILE%.zst}.gz" "$SNAPSHOT_META"; then
    echo "ERROR: cannot invalidate previous snapshot in $SNAPSHOT_DIR — export aborted" >&2
    exit 1
  fi

  # Verificar que hay KG
  [[ ! -f "$KG_DB" ]] && echo "ERROR: KG not found at $KG_DB — run knowledge-graph.py first" >&2 && exit 1

  local level=9
  [[ "$mode" == "fast" ]] && level=3

  # Política de privacidad (fail-closed): se comprime una copia filtrada, nunca la DB completa
  local filt; filt=$(mktemp "$SNAPSHOT_DIR/.filtered.XXXXXX") || { echo "ERROR: no temp file" >&2; exit 1; }
  # shellcheck disable=SC2064
  trap "rm -f '$filt'" EXIT
  python3 "$(dirname "${BASH_SOURCE[0]}")/kg-export-filter.py" "$KG_DB" "$filt" || {
    echo "ERROR: export refused by privacy policy (KG unclassifiable or invalid)" >&2; exit 1
  }

  if ! command -v zstd >/dev/null 2>&1; then
    echo "WARN: zstd not available — using gzip fallback" >&2
    local gz_file="${SNAPSHOT_FILE%.zst}.gz"
    gzip -"$level" -c "$filt" > "$gz_file" 2>/dev/null || {
      echo "ERROR: neither zstd nor gzip available" >&2; exit 1
    }
    echo "EXPORTED mode=$mode file=$gz_file" >&2
    _write_meta "$mode" "$gz_file"
    _ensure_gitattributes "$gz_file"
    return 0
  fi

  zstd -"$level" -f -q "$filt" -o "$SNAPSHOT_FILE" 2>/dev/null || {
    echo "ERROR: compression failed" >&2; exit 1
  }

  _write_meta "$mode" "$SNAPSHOT_FILE"
  _ensure_gitattributes "$SNAPSHOT_FILE"

  local size; size=$(wc -c < "$SNAPSHOT_FILE" 2>/dev/null || echo "?")
  local orig; orig=$(wc -c < "$filt" 2>/dev/null || echo "?")
  echo "EXPORTED mode=$mode file=$SNAPSHOT_FILE size=${size}B orig=${orig}B" >&2
}

# ── Subcommand: import ────────────────────────────────────────────────────────

import_snapshot() {
  local snap="$SNAPSHOT_FILE"
  # Fallback gzip
  [[ ! -f "$snap" && -f "${snap%.zst}.gz" ]] && snap="${snap%.zst}.gz"

  if [[ ! -f "$snap" ]]; then
    echo "WARN: no snapshot found at $SNAPSHOT_FILE — skipping import" >&2
    exit 0
  fi

  # Verificar SHA si hay meta
  if [[ -f "$SNAPSHOT_META" ]]; then
    local saved_sha; saved_sha=$(python3 -c "import sys; import json; d=json.load(open(sys.argv[1])); print(d.get('sha256',''))" "$SNAPSHOT_META" 2>/dev/null || echo "")
    if [[ -n "$saved_sha" ]]; then
      local actual_sha; actual_sha=$(sha256sum "$snap" 2>/dev/null | cut -d' ' -f1 || echo "")
      if [[ -n "$actual_sha" && "$saved_sha" != "$actual_sha" ]]; then
        echo "ERROR: SHA mismatch on snapshot (saved=$saved_sha actual=$actual_sha) — import aborted, KG untouched" >&2
        exit 1
      fi
    fi
  fi

  mkdir -p "$(dirname "$KG_DB")"
  # Descomprimir a temporal junto al destino; el KG actual no se toca hasta validar
  local tmp; tmp=$(mktemp "$(dirname "$KG_DB")/.kg-import.XXXXXX") || { echo "ERROR: no temp file" >&2; exit 1; }
  # shellcheck disable=SC2064
  trap "rm -f '$tmp'" EXIT

  if [[ "$snap" == *.zst ]]; then
    command -v zstd >/dev/null 2>&1 || { echo "ERROR: zstd not available — cannot import .zst" >&2; exit 1; }
    zstd -d -f -q "$snap" -o "$tmp" 2>/dev/null || {
      echo "ERROR: decompression failed — snapshot may be corrupt; KG untouched" >&2; exit 1
    }
  else
    gzip -d -c "$snap" > "$tmp" 2>/dev/null || {
      echo "ERROR: gzip decompression failed; KG untouched" >&2; exit 1
    }
  fi

  python3 -c "
import sqlite3, sys
r = sqlite3.connect('file:' + sys.argv[1] + '?mode=ro', uri=True).execute('PRAGMA quick_check').fetchone()
sys.exit(0 if r and r[0] == 'ok' else 1)" "$tmp" 2>/dev/null || {
    echo "ERROR: snapshot is not a valid SQLite database; KG untouched" >&2; exit 1
  }

  # El snapshot es una copia filtrada: no debe pisar en silencio un KG local completo
  if [[ -f "$KG_DB" ]]; then
    cp -f "$KG_DB" "$KG_DB.bak" || { echo "ERROR: could not back up KG; untouched" >&2; exit 1; }
    echo "WARN: KG local existente guardado en $KG_DB.bak (el snapshot es una copia filtrada)" >&2
  fi
  mv -f "$tmp" "$KG_DB" || { echo "ERROR: could not replace KG; untouched" >&2; exit 1; }
  echo "IMPORTED $snap -> $KG_DB" >&2
}

# ── Subcommand: status ────────────────────────────────────────────────────────

status_snapshot() {
  echo "Snapshot: $SNAPSHOT_FILE"
  if [[ -f "$SNAPSHOT_FILE" ]]; then
    echo "  exists: yes"
    echo "  size:   $(wc -c < "$SNAPSHOT_FILE" 2>/dev/null || echo '?') bytes"
    if [[ -f "$SNAPSHOT_META" ]]; then
      echo "  meta:   $(cat "$SNAPSHOT_META")"
    fi
  else
    echo "  exists: no"
  fi
  echo "KG DB: $KG_DB"
  if [[ -f "$KG_DB" ]]; then
    echo "  exists: yes"
    echo "  size:   $(wc -c < "$KG_DB" 2>/dev/null || echo '?') bytes"
  else
    echo "  exists: no"
  fi
}

# ── Main dispatch ─────────────────────────────────────────────────────────────

cmd="${1:-help}"; shift || true
case "$cmd" in
  export)
    # Parse --mode flag or positional
    local_mode="best"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --mode) local_mode="${2:-best}"; shift 2 ;;
        best|fast) local_mode="$1"; shift ;;
        *) echo "ERROR: unknown option '$1'" >&2; exit 2 ;;
      esac
    done
    export_snapshot "$local_mode"
    ;;
  import)  import_snapshot ;;
  status)  status_snapshot ;;
  help|--help|-h)
    echo "Usage: kg-export.sh export [--mode best|fast] | import | status" >&2
    exit 0 ;;
  *) echo "ERROR: unknown command '$cmd'" >&2; exit 2 ;;
esac
