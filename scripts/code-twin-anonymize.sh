#!/usr/bin/env bash
# code-twin-anonymize.sh — SPEC-190 Slice 8 (AC-14)
# Produces an anonymized copy of a code twin directory where:
#   (a) No module_id or content contains real project names from the exclusion list
#   (b) Absolute paths are replaced by {project_path}
#   (c) All output CTFs pass code-twin-lint.sh
#
# Usage:
#   code-twin-anonymize.sh <twin_dir> <out_dir> [--anon-list <file>]
#
# Options:
#   --anon-list  Path to project name list (one name per line, # = comment).
#                Default: .claude/rules/twin-anon-projects.local.txt
#
# Exit codes:
#   0 — success
#   2 — argument / IO error
set -uo pipefail

TWIN_DIR=""
OUT_DIR=""
ANON_LIST="${ANON_PROJECTS_FILE:-.claude/rules/twin-anon-projects.local.txt}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --anon-list)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --anon-list requires an argument" >&2
        exit 2
      fi
      ANON_LIST="$2"
      shift 2
      ;;
    -*)
      echo "ERROR: unknown option: $1" >&2
      exit 2
      ;;
    *)
      if [[ -z "$TWIN_DIR" ]]; then
        TWIN_DIR="$1"
      elif [[ -z "$OUT_DIR" ]]; then
        OUT_DIR="$1"
      else
        echo "ERROR: unexpected argument: $1" >&2
        exit 2
      fi
      shift
      ;;
  esac
done

if [[ -z "$TWIN_DIR" || -z "$OUT_DIR" ]]; then
  echo "Usage: code-twin-anonymize.sh <twin_dir> <out_dir> [--anon-list <file>]" >&2
  exit 2
fi

if [[ ! -d "$TWIN_DIR" ]]; then
  echo "ERROR: twin directory not found: $TWIN_DIR" >&2
  exit 2
fi

python3 - "$TWIN_DIR" "$OUT_DIR" "$ANON_LIST" << 'PYEOF'
import sys, os, re, shutil

twin_dir  = sys.argv[1]
out_dir   = sys.argv[2]
anon_list = sys.argv[3]

def fail(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)

# Load project name exclusion list (required: an absent/empty list would
# silently leave project names in the output)
anon_names = []
if not os.path.isfile(anon_list):
    fail(f"anonymization list not found: {anon_list}")
with open(anon_list, encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if line and not line.startswith("#"):
            anon_names.append(line)
if not anon_names:
    fail(f"anonymization list has no names: {anon_list}")

EMAIL_RE = re.compile(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+')
TEXT_EXTS = {".md", ".json", ".jsonl", ".yaml", ".yml", ".txt"}

ABS_PATH_RE = re.compile(r'(?<![{])(?:/(?:home|Users|var|opt|srv|workspace|root)/[^\s`"\'\n]*|/[a-zA-Z0-9_.\-]+(?:/[a-zA-Z0-9_.\-]+){2,})')

def anonymize(content: str) -> str:
    # Replace absolute paths with {project_path}
    content = ABS_PATH_RE.sub("{project_path}", content)
    content = EMAIL_RE.sub("{email}", content)
    # Replace project names (case-insensitive)
    for name in anon_names:
        if name:
            content = re.sub(re.escape(name), "{project}", content, flags=re.IGNORECASE)
    return content

out_real = os.path.realpath(out_dir)
twin_real = os.path.realpath(twin_dir)

def contained(path, base):
    real = os.path.realpath(path)
    return real == base or real.startswith(base + os.sep)

# Pasada previa: un formato no admitido aborta antes de escribir nada
# (nunca se copia sin inspección).
unsupported = sorted(
    os.path.relpath(os.path.join(r, f), twin_dir)
    for r, _d, fs in os.walk(twin_dir) for f in fs
    if os.path.splitext(f)[1].lower() not in TEXT_EXTS
)
if unsupported:
    fail("formatos no admitidos (no se copian sin anonimizar; solo "
         + ", ".join(sorted(TEXT_EXTS)) + "; los ficheros sin extensión, como .gitkeep, "
         "también se rechazan; quítalos o conviértelos): "
         + ", ".join(unsupported))

os.makedirs(out_dir, exist_ok=True)
count = 0
for root, dirs, files in os.walk(twin_dir):
    rel_root = os.path.relpath(root, twin_dir)
    target_root = os.path.join(out_dir, rel_root) if rel_root != "." else out_dir
    if not contained(target_root, out_real):
        fail(f"output path escapes out_dir (symlink?): {target_root}")
    os.makedirs(target_root, exist_ok=True)
    if not contained(target_root, out_real):
        fail(f"output path escapes out_dir (symlink?): {target_root}")

    for fname in sorted(files):
        src = os.path.join(root, fname)
        dst = os.path.join(target_root, fname)
        if not contained(src, twin_real):
            fail(f"input escapes twin_dir (symlink?): {src}")
        if os.path.islink(dst) or not contained(dst, out_real):
            fail(f"output path escapes out_dir (symlink?): {dst}")
        if os.path.splitext(fname)[1].lower() not in TEXT_EXTS:
            fail(f"unsupported file format cannot be anonymized: {src}")
        with open(src, encoding="utf-8") as fh:
            original = fh.read()
        with open(dst, "w", encoding="utf-8") as fh:
            fh.write(anonymize(original))
        count += 1

print(f"OK: anonymized {count} file(s) → {out_dir}")
PYEOF
