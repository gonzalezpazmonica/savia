#!/usr/bin/env bash
# context-receipts-validate.sh — SE-030
# Validates that agent output contains receipts for claims.
# Ref: docs/rules/domain/receipts-protocol.md
#
# Usage:
#   bash scripts/context-receipts-validate.sh --input FILE [--strict] [--json]
#
# Exit codes:
#   0 = all claims have valid receipts
#   1 = WARN (claims without receipts; non-blocking in rollout phase 1)
#   2 = FAIL (broken receipts: file not found, line OOB, bad SHA)

set -uo pipefail

INPUT_FILE=""
STRICT=false
JSON_OUT=false
REPO_ROOT="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)" || REPO_ROOT="."

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \?//'
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --input) INPUT_FILE="$2"; shift 2 ;;
    --strict) STRICT=true; shift ;;
    --json) JSON_OUT=true; shift ;;
    --help|-h) usage ;;
    *) echo "Error: unknown flag $1" >&2; exit 2 ;;
  esac
done

[[ -z "$INPUT_FILE" ]] && { echo "Error: --input required" >&2; exit 2; }
[[ ! -f "$INPUT_FILE" ]] && { echo "Error: file not found: $INPUT_FILE" >&2; exit 2; }

# ── Parse claims and validate every receipt ──────────────────────────────────
# A claim is verified only if its receipts: block holds >=1 receipt and every
# receipt is valid (file: path + line in range + existing sha; spec exists; test/decision
# files exist under the root; url is http(s) with ISO accessed date;
# commit exists; ...). Empty/invalid blocks are broken, never verified.
# Parsing lives in a python3 helper (YAML-lite, stdlib only).

CLAIMS_TOTAL=0
CLAIMS_VERIFIED=0
CLAIMS_UNVERIFIED=0
CLAIMS_BROKEN=0
declare -a BROKEN_LIST=()
declare -a UNVERIFIED_LIST=()

PARSE_OUT=$(python3 -I - "$INPUT_FILE" "$REPO_ROOT" <<'PYEOF'
import datetime, os, re, subprocess, sys

CLAIM_RE = re.compile(r'^\s*claim:\s')
RECEIPTS_RE = re.compile(r'^(\s*)receipts:\s*$')
ENTRY_RE = re.compile(r'^\s*-\s+([A-Za-z_]+):\s*(.*)$')
FIELD_RE = re.compile(r'^\s+([A-Za-z_]+):\s*(.*)$')
SHA_RE = re.compile(r'^[0-9a-fA-F]{7,40}$')
URL_RE = re.compile(r'^https?://\S+$')
DATE_RE = re.compile(r'^\d{4}-\d{2}-\d{2}$')
KEYS = {'file', 'spec', 'decision', 'commit', 'pr', 'test', 'url'}

def clean(v):
    return v.strip().strip('"').strip("'")

def git_has_commit(root, sha):
    try:
        r = subprocess.run(['git', '-C', root, 'cat-file', '-e', sha + '^{commit}'],
                           capture_output=True, timeout=10)
        return r.returncode == 0
    except Exception:
        return False

def under_root(root, path):
    full = os.path.realpath(os.path.join(root, path))
    return full.startswith(os.path.realpath(root) + os.sep) and os.path.isfile(full)

def check_entry(entry, root):
    kind = entry['_kind']
    val = clean(entry['_val'])
    if not val:
        return f'{kind}: empty value'
    if kind == 'file':
        path = val.split()[0]
        full = os.path.realpath(os.path.join(root, path))
        if not full.startswith(os.path.realpath(root) + os.sep) or not os.path.isfile(full):
            return f'file not found: {path}'
        line = clean(entry.get('line', ''))
        if not line.isdigit() or int(line) < 1:
            return f'file receipt without valid line: {path}'
        with open(full, 'rb') as fh:
            nlines = sum(1 for _ in fh)
        if int(line) > nlines:
            return f'line out of range: {path}:{line} (file has {nlines})'
        sha = clean(entry.get('sha', ''))
        if not SHA_RE.match(sha):
            return f'file receipt without valid sha: {path}'
        if not git_has_commit(root, sha):
            return f'sha not found: {sha}'
    elif kind == 'spec':
        spec_id = val.split('#')[0].split()[0]
        d = os.path.join(root, 'docs', 'propuestas')
        ok = os.path.isdir(d) and any(
            n.startswith(spec_id) and n.endswith('.md') for n in os.listdir(d))
        if not ok:
            return f'spec not found: {spec_id}'
    elif kind == 'commit':
        sha = val.split()[0]
        if not SHA_RE.match(sha) or not git_has_commit(root, sha):
            return f'commit not found: {sha}'
    elif kind == 'pr':
        if not val.lstrip('#').isdigit():
            return f'invalid pr: {val}'
    elif kind == 'test':
        # test: path[:case] — fichero existente bajo la raíz (mismo control que file)
        path = val.split()[0].split(':')[0]
        if not under_root(root, path):
            return f'test not found: {path}'
    elif kind == 'decision':
        # decision: fichero#ancla — el fichero debe existir; el ancla es opcional
        path = val.split()[0].split('#')[0]
        if not path or not under_root(root, path):
            return f'decision file not found: {path}'
    elif kind == 'url':
        if not URL_RE.match(val.split()[0]):
            return f'invalid url: {val}'
        acc = clean(entry.get('accessed', ''))
        if not DATE_RE.match(acc):
            return f'url receipt without valid accessed date: {val}'
        try:
            datetime.date.fromisoformat(acc)
        except ValueError:
            return f'url receipt without valid accessed date: {val}'
    return None

path, root = sys.argv[1], sys.argv[2]
with open(path, encoding='utf-8', errors='replace') as fh:
    lines = fh.read().split('\n')
claim_idx = [i for i, l in enumerate(lines) if CLAIM_RE.match(l)]
print(f'CLAIMS {len(claim_idx)}')
for n, start in enumerate(claim_idx):
    end = claim_idx[n + 1] if n + 1 < len(claim_idx) else len(lines)
    rec_i = None
    for j in range(start + 1, end):
        # El bloque receipts: debe seguir a su afirmación: un encabezado corta
        # la búsqueda (otra sección ya no pertenece a esta afirmación).
        if lines[j].lstrip().startswith('#'):
            break
        m = RECEIPTS_RE.match(lines[j])
        if m:
            rec_i, rec_indent = j, len(m.group(1))
            break
    if rec_i is None:
        text = re.sub(r'^\s*claim:\s*', '', lines[start]).replace('"', '')[:60]
        print(f'U line {start + 1}: {text}')
        continue
    entries, cur, bad = [], None, []
    for j in range(rec_i + 1, end):
        l = lines[j]
        if not l.strip():
            continue
        if len(l) - len(l.lstrip()) <= rec_indent:
            break
        m = ENTRY_RE.match(l)
        if m:
            cur = {'_kind': m.group(1), '_val': m.group(2)}
            entries.append(cur)
            if m.group(1) not in KEYS:
                bad.append(f'line {j + 1}: unknown receipt type {m.group(1)}')
            continue
        m = FIELD_RE.match(l)
        if m and cur is not None:
            cur[m.group(1)] = m.group(2)
    if not entries:
        print(f'B line {rec_i + 1}: empty receipts block')
        continue
    for e in entries:
        if e['_kind'] in KEYS:
            err = check_entry(e, root)
            if err:
                bad.append(err)
    if bad:
        for b in bad:
            print(f'B {b}')
    else:
        print('V')
PYEOF
) || { echo "Error: receipts parser failed" >&2; exit 2; }

while IFS= read -r rec; do
  case "$rec" in
    "CLAIMS "*) CLAIMS_TOTAL="${rec#CLAIMS }" ;;
    V) CLAIMS_VERIFIED=$((CLAIMS_VERIFIED + 1)) ;;
    "U "*) CLAIMS_UNVERIFIED=$((CLAIMS_UNVERIFIED + 1)); UNVERIFIED_LIST+=("${rec#U }") ;;
    "B "*) CLAIMS_BROKEN=$((CLAIMS_BROKEN + 1)); BROKEN_LIST+=("${rec#B }") ;;
  esac
done <<< "$PARSE_OUT"

# ── Determine exit code ──────────────────────────────────────────────────────
EXIT_CODE=0
if (( CLAIMS_BROKEN > 0 )); then
  EXIT_CODE=2
elif (( CLAIMS_UNVERIFIED > 0 )); then
  $STRICT && EXIT_CODE=2 || EXIT_CODE=1
fi

# ── Output ───────────────────────────────────────────────────────────────────
if $JSON_OUT; then
  printf '{"total":%d,"verified":%d,"unverified":%d,"broken":%d,"exit":%d}\n' \
    "$CLAIMS_TOTAL" "$CLAIMS_VERIFIED" "$CLAIMS_UNVERIFIED" "$CLAIMS_BROKEN" "$EXIT_CODE"
else
  echo "=== Receipts validation: $INPUT_FILE ==="
  printf "PASS | %d claims with valid receipts\n" "$CLAIMS_VERIFIED"
  if (( CLAIMS_UNVERIFIED > 0 )); then
    printf "WARN | %d claims unverified (no receipt attached)\n" "$CLAIMS_UNVERIFIED"
    for u in "${UNVERIFIED_LIST[@]:0:5}"; do
      echo "       - $u"
    done
    (( CLAIMS_UNVERIFIED > 5 )) && echo "       ... and $((CLAIMS_UNVERIFIED - 5)) more"
  fi
  if (( CLAIMS_BROKEN > 0 )); then
    printf "FAIL | %d broken receipts\n" "$CLAIMS_BROKEN"
    for b in "${BROKEN_LIST[@]:0:5}"; do
      echo "       - $b"
    done
  fi
fi

exit "$EXIT_CODE"
