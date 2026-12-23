#!/usr/bin/env bash
# SPEC-154 Slice 2 — validate-spec-frontmatter.sh
# Verifica que toda spec activa tiene los 4 campos consistentes o needs-triage.
# Exit 0: todo OK. Exit 1: hay inconsistencias.
# AC-03: priority_score = (value * urgency) / effort_score ±5%.
set -euo pipefail

SPECS_DIR="${SPECS_DIR:-docs/propuestas}"
TOLERANCE=0.05

PASS=0
FAIL=0
TRIAGE=0
SKIP=0
FAIL_FILES=()

# Los valores vienen del frontmatter (no confiable): se pasan a python como
# argumentos (sys.argv), nunca interpolados en el código. Salida de
# check_consistency / expected_score: 0 ok, 1 incoherente, 2 valor no numérico.
check_consistency() {
    python3 -I -c '
import math, sys
try:
    v, u, e, ps = (float(a) for a in sys.argv[1:5])
    tol = float(sys.argv[5])
except ValueError:
    sys.exit(2)
if not all(math.isfinite(x) for x in (v, u, e, ps)):
    sys.exit(2)
expected = (v * u) / max(1, e)
tolerance = expected * tol + 0.1
sys.exit(0 if abs(ps - expected) <= tolerance else 1)
' "$1" "$2" "$3" "$4" "$TOLERANCE"
}

expected_score() {
    python3 -I -c '
import math, sys
try:
    v, u, e = (float(a) for a in sys.argv[1:4])
except ValueError:
    sys.exit(2)
if not all(math.isfinite(x) for x in (v, u, e)):
    sys.exit(2)
print(round((v * u) / max(1, e), 1))
' "$1" "$2" "$3"
}

get_field() {
    local file="$1" field="$2"
    python3 - "$file" "$field" << 'PYEOF'
import sys, re
path, field = sys.argv[1], sys.argv[2]
with open(path) as f:
    text = f.read()
if not text.startswith("---"):
    sys.exit(0)
end = text.find("\n---", 3)
if end == -1:
    sys.exit(0)
fm = text[3:end]
for line in fm.splitlines():
    m = re.match(r"^(\w[\w_-]*):\s*(.*)", line)
    if m and m.group(1) == field:
        print(m.group(2).strip())
        sys.exit(0)
PYEOF
}

ACTIVE_STATUSES="APPROVED PROPOSED IN_PROGRESS DRAFT ACCEPTED"

printf "%-60s %-20s %s\n" "FILE" "ACTION" "DETAILS"
printf "%s\n" "$(python3 -c "print('-'*100)")"

for spec in "$SPECS_DIR"/*.md; do
    [ -f "$spec" ] || continue
    name=$(basename "$spec")

    status=$(get_field "$spec" "status")
    status_upper=$(echo "$status" | tr '[:lower:]' '[:upper:]')

    # Skip inactive
    found=false
    for s in $ACTIVE_STATUSES; do
        [ "$status_upper" = "$s" ] && found=true && break
    done
    if [ "$found" = "false" ]; then
        SKIP=$((SKIP + 1))
        continue
    fi

    needs_triage=$(get_field "$spec" "needs-triage")
    if [ "$needs_triage" = "true" ]; then
        printf "%-60s %-20s %s\n" "$name" "OK/needs-triage" ""
        TRIAGE=$((TRIAGE + 1))
        continue
    fi

    value=$(get_field "$spec" "value")
    urgency=$(get_field "$spec" "urgency")
    effort_score=$(get_field "$spec" "effort_score")
    priority_score=$(get_field "$spec" "priority_score")

    # All 4 present → check consistency
    if [ -n "$value" ] && [ -n "$urgency" ] && [ -n "$effort_score" ] && [ -n "$priority_score" ]; then
        rc=0
        check_consistency "$value" "$urgency" "$effort_score" "$priority_score" || rc=$?
        if [ "$rc" -eq 0 ]; then
            printf "%-60s %-20s %s\n" "$name" "OK" "V=$value/U=$urgency/E=$effort_score/score=$priority_score"
            PASS=$((PASS + 1))
        elif [ "$rc" -eq 2 ]; then
            printf "%-60s %-20s %s\n" "$name" "FAIL/non-numeric" "value/urgency/effort_score/priority_score must be numbers"
            FAIL=$((FAIL + 1))
            FAIL_FILES+=("$name")
        else
            expected=$(expected_score "$value" "$urgency" "$effort_score") || expected="?"
            printf "%-60s %-20s %s\n" "$name" "FAIL/inconsistent" "found=$priority_score expected≈$expected"
            FAIL=$((FAIL + 1))
            FAIL_FILES+=("$name")
        fi
        continue
    fi

    # Missing metadata without needs-triage → FAIL
    printf "%-60s %-20s %s\n" "$name" "FAIL/missing-metadata" "no V/U/E and no needs-triage"
    FAIL=$((FAIL + 1))
    FAIL_FILES+=("$name")
done

printf "%s\n" "$(python3 -c "print('-'*100)")"
echo "PASS=$PASS  FAIL=$FAIL  NEEDS-TRIAGE=$TRIAGE  SKIPPED=$SKIP"

if [ "${#FAIL_FILES[@]}" -gt 0 ]; then
    echo ""
    echo "FAILED files:"
    for f in "${FAIL_FILES[@]}"; do
        echo "  - $f"
    done
    exit 1
fi

exit 0
