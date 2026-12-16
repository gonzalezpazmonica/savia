#!/usr/bin/env bash
set -uo pipefail

# prepare-training-data.sh — SPEC-080: Extract training data from agent traces
# Converts agent traces to Alpaca/ShareGPT format for Unsloth fine-tuning.
# Usage: prepare-training-data.sh --agent AGENT [--format alpaca|sharegpt] [--min-quality 0.7]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
TRACES_DIR="$BASE_DIR/output/agent-traces"
OUTPUT_DIR="$BASE_DIR/output/training-data"

usage() {
  cat <<'EOF'
Usage: prepare-training-data.sh --agent AGENT [options]

Options:
  --agent AGENT       Agent name (commit-guardian, tech-writer, etc.)
  --format FORMAT     Output format: alpaca (default) or sharegpt
  --min-quality N     Minimum quality score 0-1 (default: 0.7)
  --output FILE       Output JSONL file (default: output/training-data/{agent}.jsonl)
  --limit N           Max examples to extract (default: unlimited)

Extracts successful agent executions from traces and converts to
training data format compatible with Unsloth fine-tuning.
EOF
  exit 1
}

AGENT=""
FORMAT="alpaca"
MIN_QUALITY="0.7"
OUTPUT=""
LIMIT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --agent) AGENT="$2"; shift 2 ;;
    --format) FORMAT="$2"; shift 2 ;;
    --min-quality) MIN_QUALITY="$2"; shift 2 ;;
    --output) OUTPUT="$2"; shift 2 ;;
    --limit) LIMIT="$2"; shift 2 ;;
    *) usage ;;
  esac
done

[[ -z "$AGENT" ]] && usage

mkdir -p "$OUTPUT_DIR"
[[ -z "$OUTPUT" ]] && OUTPUT="$OUTPUT_DIR/${AGENT}-${FORMAT}.jsonl"

# Acotar el destino a output/ ANTES de escribir nada: realpath -m resuelve
# "..", rutas relativas y symlinks existentes; fuera de output/ se rechaza.
OUTPUT_ROOT="$(realpath -m -- "$BASE_DIR/output")"
OUTPUT_REAL="$(realpath -m -- "$OUTPUT")"
case "$OUTPUT_REAL" in
  "$OUTPUT_ROOT"/*) OUTPUT="$OUTPUT_REAL" ;;
  *) echo "ERROR: ruta de salida fuera de $OUTPUT_ROOT: $OUTPUT" >&2; exit 2 ;;
esac
mkdir -p -- "$(dirname -- "$OUTPUT")"

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Training Data Preparation — $AGENT"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# Parse traces as JSON (one record per line). The extraction runs in python:
# success comes from the record itself, non-JSON lines are warned and dropped,
# and no record carrying prompt/response reaches the dataset unless it passes
# an existing redactor. The repo has no text redactor applicable to N3/N4
# prompt/response content (model-gateway._redact hashes keys, path-redact.sh
# only strips $HOME paths), so such records are excluded and counted.
echo "  Agent: $AGENT"
echo "  Format: $FORMAT"
echo "  Min quality: $MIN_QUALITY"

: > "$OUTPUT"
python3 -I - "$TRACES_DIR" "$AGENT" "$FORMAT" "$MIN_QUALITY" "$LIMIT" "$OUTPUT" <<'PYEOF'
import json, sys
from pathlib import Path

traces_dir, agent, fmt, min_q, limit, out = sys.argv[1:7]
min_q = float(min_q)
limit = int(limit)
REDACTOR = None  # no applicable redactor exists in the repo (see script header)
seen = bad = failed = lowq = excluded = 0
files = sorted(Path(traces_dir).rglob("*.jsonl")) if Path(traces_dir).is_dir() else []
with open(out, "a", encoding="utf-8") as fh:
    for f in files:
        for n, line in enumerate(f.read_text(errors="replace").splitlines(), 1):
            if not line.strip():
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                bad += 1
                print(f"WARN: {f.name}:{n} no es JSON, descartada", file=sys.stderr)
                continue
            if not isinstance(rec, dict) or rec.get("agent") != agent:
                continue
            seen += 1
            if rec.get("success") is not True:
                failed += 1
                continue
            q = rec.get("quality", 1.0)
            if not isinstance(q, (int, float)) or isinstance(q, bool) or q < min_q:
                lowq += 1
                continue
            if "prompt" in rec or "response" in rec:
                if REDACTOR is None:
                    excluded += 1
                    continue
            # Records without prompt/response carry nothing to train on.
            continue
print(f"  Traces records for agent: {seen}")
print(f"  Descartadas (no JSON): {bad}")
print(f"  Descartadas (success!=true): {failed}")
print(f"  Descartadas (quality<{min_q}): {lowq}")
if excluded:
    print(f"  Excluidos {excluded} registros con prompt/respuesta: no hay redactor "
          "aplicable en el repo y no se copian al dataset (N3/N4).")
if seen == 0:
    print("")
    print(f"No hay trazas para el agente '{agent}' en {traces_dir}")
PYEOF

total=$(wc -l < "$OUTPUT" 2>/dev/null || echo 0)
echo ""
echo "✅ Extracted $total training examples"
echo "📄 Output: $OUTPUT"
echo ""
echo "Next steps:"
echo "  1. Upload $OUTPUT to Google Colab"
echo "  2. Open the Unsloth fine-tune notebook"
echo "  3. Train with: model='unsloth/Qwen2.5-3B-bnb-4bit'"
echo "  4. Export GGUF and download"
echo "  5. Load in Ollama: ollama create $AGENT-custom -f Modelfile"
