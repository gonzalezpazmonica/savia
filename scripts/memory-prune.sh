#!/bin/bash
# memory-prune.sh — SE-270 S6: prune low-confidence memory entries
# Identifies entries below confidence threshold AND age threshold.
# Moves to tombstone (archive, not delete). Respects CRIT-024.
# Usage:
#   memory-prune.sh [--dry-run|--apply] [--confidence-threshold 0.3] [--age-days 90]
#   memory-prune.sh --report
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${PROJECT_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
STORE_FILE="${WORKSPACE}/output/.memory-store.jsonl"
TOMBSTONE_FILE="${WORKSPACE}/output/.memory-tombstone.jsonl"
REPORT_DIR="${WORKSPACE}/output/memory-prune-reports"

CONFIDENCE_THRESHOLD="${MEMORY_PRUNE_CONFIDENCE:-0.3}"
AGE_DAYS="${MEMORY_PRUNE_AGE_DAYS:-90}"
DRY_RUN=true
REPORT_ONLY=false
QUIET=false

log() { echo "[memory-prune] $*" >&2; }

usage() {
  cat <<USAGE
memory-prune.sh — SE-270 S6: prune low-confidence entries (CRIT-024)

Usage:
  memory-prune.sh                     # preview without writing
  memory-prune.sh --dry-run           # preview without writing
  memory-prune.sh --apply             # prune entries below threshold
  memory-prune.sh --report            # generate prune report only
  memory-prune.sh --confidence-threshold 0.2 --age-days 60
  memory-prune.sh --help

Exit: 0 (never blocks); 2 if --confidence-threshold is not a decimal in [0,1]
      or --age-days is not a non-negative integer (fail closed, store untouched)
USAGE
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=true; shift ;;
    --apply) DRY_RUN=false; shift ;;
    --report) REPORT_ONLY=true; shift ;;
    --quiet) QUIET=true; shift ;;
    --confidence-threshold)
      CONFIDENCE_THRESHOLD="${2-}"; shift; [[ $# -gt 0 ]] && shift ;;
    --age-days)
      AGE_DAYS="${2-}"; shift; [[ $# -gt 0 ]] && shift ;;
    --store) STORE_FILE="${2:-$STORE_FILE}"; shift 2 ;;
    --tombstone) TOMBSTONE_FILE="${2:-$TOMBSTONE_FILE}"; shift 2 ;;
    --help|-h) usage ;;
    *) shift ;;
  esac
done

# ── Almacén y tombstone deben ser ficheros distintos (alias, enlaces) ─────────
if [[ "$(realpath -m -- "$STORE_FILE")" == "$(realpath -m -- "$TOMBSTONE_FILE")" ]] \
   || [[ "$STORE_FILE" -ef "$TOMBSTONE_FILE" ]]; then
  log "ERROR: --store y --tombstone apuntan al mismo fichero: '$STORE_FILE'"
  exit 2
fi

# ── Validate numbers (L2/L10: fail closed, never prune more than asked) ──────

if [[ ! "$CONFIDENCE_THRESHOLD" =~ ^(0(\.[0-9]{1,6})?|1(\.0{1,6})?|\.[0-9]{1,6})$ ]]; then
  log "ERROR: --confidence-threshold must be a decimal in [0,1]: '$CONFIDENCE_THRESHOLD'"
  exit 2
fi
if [[ ! "$AGE_DAYS" =~ ^[0-9]{1,6}$ ]]; then
  log "ERROR: --age-days must be a non-negative integer: '$AGE_DAYS'"
  exit 2
fi

# ── Confinamiento (auditoria 2026-12-11): sin symlinks, dentro del workspace ──
WS_REAL="$(cd "$WORKSPACE" 2>/dev/null && pwd -P)" || { log "ERROR: workspace invalido"; exit 2; }
for _p in "$STORE_FILE" "$TOMBSTONE_FILE"; do
  if [[ -L "$_p" ]]; then
    log "ERROR: symlink rechazado: $_p"; exit 2
  fi
  # Un ".." tras un componente inexistente se resolveria despues, al crear el padre.
  if [[ "/$_p/" == */../* ]]; then
    log "ERROR: componente '..' rechazado: $_p"; exit 2
  fi
  # Primer ancestro existente: el padre aun no creado se confina por su ancestro.
  _a="$(dirname "$_p")"
  while [[ ! -d "$_a" && "$_a" != "/" && "$_a" != "." ]]; do _a="$(dirname "$_a")"; done
  _d="$(cd "$_a" 2>/dev/null && pwd -P)" || { log "ERROR: no se puede resolver el directorio de $_p"; exit 2; }
  if [[ "$_d" != "$WS_REAL" && "$_d" != "$WS_REAL"/* ]]; then
    log "ERROR: ruta fuera del workspace: $_p"; exit 2
  fi
done

if [[ ! -f "$STORE_FILE" ]]; then
  log "store file not found: $STORE_FILE — nothing to prune"
  exit 0
fi

# ── Decay first (idempotent, always run before prune) ──────────────────────────

if [[ "$DRY_RUN" != "true" && "${SAVIA_TEST_MODE:-false}" != "true" ]]; then
  python3 "$SCRIPT_DIR/memory-decay.py" --store "$STORE_FILE" \
    --threshold "$CONFIDENCE_THRESHOLD" --quiet 2>/dev/null \
    || { log "ERROR: memory-decay.py falló — poda abortada, almacén intacto"; exit 1; }
fi

# ── Classify entries via Python ─────────────────────────────────────────────────

if ! result=$(python3 - "$STORE_FILE" "$CONFIDENCE_THRESHOLD" "$AGE_DAYS" "$TOMBSTONE_FILE" "$DRY_RUN" <<'PY' 2>/dev/null
import json, os, sys
from datetime import datetime, timezone
from pathlib import Path

store_path = Path(sys.argv[1])
threshold = float(sys.argv[2])
age_days = int(sys.argv[3])
tombstone_path = Path(sys.argv[4])
dry_run = sys.argv[5].lower() == "true"

now_epoch = datetime.now(timezone.utc).timestamp()
cutoff_epoch = now_epoch - (age_days * 86400)

keep = []
tombstone = []
stats = {"total": 0, "pruned": 0, "kept": 0, "reasons": {}, "sample_tombstone": []}

with store_path.open(encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if not line:
            continue
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            keep.append(line)
            stats["kept"] += 1
            continue
        if not isinstance(entry, dict):
            keep.append(line)
            stats["kept"] += 1
            continue
        stats["total"] += 1

        # Determine confidence
        conf = entry.get("confidence")
        if conf is None:
            quality = entry.get("quality", "unverified")
            qmap = {"high": 0.9, "medium": 0.7, "low": 0.4, "unverified": 0.3}
            conf = qmap.get(quality, 0.5)

        # Determine age
        ts_str = entry.get("ts", entry.get("valid_from", ""))
        try:
            if "T" in ts_str:
                ts = datetime.fromisoformat(ts_str.replace("Z", "+00:00"))
            else:
                ts = datetime.strptime(ts_str[:10], "%Y-%m-%d").replace(tzinfo=timezone.utc)
            age = max((now_epoch - ts.timestamp()) / 86400, 0)
        except (ValueError, TypeError, OSError):
            age = 0

        # CRIT-024: never prune human-explicit instructions
        source = entry.get("source", "")
        is_human = source == "user:explicit"
        is_pinned = entry.get("pin", False) or entry.get("pinned", False)
        importance = entry.get("importance_tier", "B")
        # Protegidas por tipo y por origen: decisiones y feedback de la operadora
        etype = str(entry.get("type", entry.get("memory_type", ""))).lower()
        is_owner = str(entry.get("origin", "")).lower() == "owner"
        is_typed_protected = etype in ("feedback", "decision", "correction")

        should_prune = False
        reason = ""

        if is_human or is_pinned or is_owner or is_typed_protected or importance == "A":
            should_prune = False
        elif conf < threshold and age > age_days:
            should_prune = True
            reason = f"confidence={conf:.3f}<{threshold} age={age:.0f}d>{age_days}d"
        elif conf < threshold:
            reason = f"confidence={conf:.3f}<{threshold} (age OK: {age:.0f}d)"
        elif age > age_days and importance == "C":
            should_prune = True
            reason = f"tier=C age={age:.0f}d>{age_days}d"

        if should_prune:
            entry["tombstone_ts"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            entry["tombstone_reason"] = reason
            tombstone.append(entry)
            stats["pruned"] += 1
            if reason not in stats["reasons"]:
                stats["reasons"][reason] = 0
            stats["reasons"][reason] += 1
            if len(stats["sample_tombstone"]) < 3:
                stats["sample_tombstone"].append({
                    "topic_key": entry.get("topic_key", "?"),
                    "title": entry.get("title", "?")[:80],
                    "reason": reason,
                })
        else:
            keep.append(json.dumps(entry, ensure_ascii=False))
            stats["kept"] += 1

# Write tombstone (CRIT-024: quarantine, not delete)
if dry_run:
    print(json.dumps({**stats, "mode": "dry_run"}))
else:
    # Append to tombstone first (fsync): a failure later duplicates, never loses
    tombstone_path.parent.mkdir(parents=True, exist_ok=True)
    with tombstone_path.open("a", encoding="utf-8") as fh:
        for entry in tombstone:
            fh.write(json.dumps(entry, ensure_ascii=False) + "\n")
        fh.flush()
        os.fsync(fh.fileno())
    # Rewrite store atomically: temp in same dir, fsync, os.replace
    tmp = store_path.with_name(f".{store_path.name}.tmp.{os.getpid()}")
    try:
        with tmp.open("w", encoding="utf-8") as fh:
            fh.write("\n".join(keep) + "\n")
            fh.flush()
            os.fsync(fh.fileno())
        # El temporal nace con el umask; conservar el modo del almacén (p. ej. 0600).
        os.chmod(tmp, os.stat(store_path).st_mode & 0o777)
        os.replace(tmp, store_path)
    except BaseException:
        try:
            tmp.unlink()
        except OSError:
            pass
        raise
    print(json.dumps({**stats, "mode": "live"}))
PY
); then
  log "ERROR: el clasificador falló — poda abortada, almacén intacto"
  exit 1
fi

# ── Generate prune report ─────────────────────────────────────────────────────

stats_total=$(echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('total',0))" 2>/dev/null || echo 0)
stats_pruned=$(echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('pruned',0))" 2>/dev/null || echo 0)
stats_kept=$(echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('kept',0))" 2>/dev/null || echo 0)
stats_mode=$(echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('mode','?'))" 2>/dev/null || echo "?")

now_iso=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")
report_date=$(date +"%Y%m%d" 2>/dev/null || echo "unknown")
report_file="$REPORT_DIR/prune-${report_date}.json"

mkdir -p "$REPORT_DIR"

# L2: constant program; every datum travels by argv or stdin, never as code.
report_json=$(printf '%s' "$result" | python3 -I -c '
import json, sys
now_iso, store_file, tombstone_file, threshold, age_days, mode = sys.argv[1:7]
result = json.loads(sys.stdin.read())
report = {
    "ts": now_iso,
    "store_file": store_file,
    "tombstone_file": tombstone_file,
    "config": {
        "confidence_threshold": float(threshold) if "." in threshold else int(threshold),
        "age_days": int(age_days),
        "mode": mode,
    },
    "stats": result,
}
print(json.dumps(report, indent=2, ensure_ascii=False))
' "$now_iso" "$STORE_FILE" "$TOMBSTONE_FILE" "$CONFIDENCE_THRESHOLD" "$AGE_DAYS" "$stats_mode" 2>/dev/null || { log "ERROR: la generación del informe falló"; exit 1; })

echo "$report_json" > "$report_file"

if ! $QUIET; then
  echo "$report_json"
fi

log "prune complete: total=$stats_total pruned=$stats_pruned kept=$stats_kept mode=$stats_mode"
log "tombstone: $TOMBSTONE_FILE"
log "report: $report_file"

exit 0
