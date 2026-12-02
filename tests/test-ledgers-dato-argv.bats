#!/usr/bin/env bats
# tests/test-ledgers-dato-argv.bats — clase L2: un dato nunca forma parte del texto de un programa.
# SCRIPTS: scripts/exchange-ledger.sh, scripts/governance-audit-log.sh
# Problem: ambos libros encadenados por hash construían la entrada con
#   python3 -c "…'$CONTENT'…'$actor'…"; una comilla en el dato cambiaba el
#   programa (claves nuevas, prev_hash falso o código ejecutado).
# Acceptance: valores hostiles vuelven intactos, cada línea es JSON, ningún
#   centinela aparece y verify detecta una entrada con prev_hash alterado.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  EX="$REPO_ROOT/scripts/exchange-ledger.sh"
  GOV="$REPO_ROOT/scripts/governance-audit-log.sh"
  W="$(mktemp -d)"
  SENT="$W/centinela"
  HOSTILE=(
    "a'b\"c\\"
    "'''"
    "x', 'hash': 'f"
    $'linea1\nlinea2'
    "\$(touch $SENT)"
    "x'''+__import__('os').system('touch $SENT')+'''"
    "x'+__import__('os').system('touch $SENT')+'"
    "\\n literal y {llaves} %s"
  )
}

teardown() {
  rm -rf "$W"
}

# Cada línea del fichero es JSON válido y hay exactamente $2 líneas.
_all_lines_json() {
  local f="$1" want="$2" n=0
  while IFS= read -r l; do
    n=$((n + 1))
    jq -e . >/dev/null <<<"$l" || { echo "línea $n no es JSON: $l"; return 1; }
  done < "$f"
  [[ "$n" -eq "$want" ]] || { echo "líneas: $n, esperadas: $want"; return 1; }
}

# Altera prev_hash de la línea 2 y deja el resto igual.
_tamper_line2() {
  local f="$1"
  python3 -I - "$f" <<'PY'
import json, sys
p = sys.argv[1]
lines = open(p, encoding="utf-8").read().splitlines()
d = json.loads(lines[1])
d["prev_hash"] = "f" * 64
lines[1] = json.dumps(d)
open(p, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
}

@test "exchange-ledger: valores hostiles en --type y --content vuelven intactos" {
  local i
  for i in "${!HOSTILE[@]}"; do
    run bash "$EX" append --project "$W" --instance inst --type "${HOSTILE[$i]}" --content "${HOSTILE[$i]}"
    [ "$status" -eq 0 ]
  done
  local f="$W/coordinacion/exchange/inst.jsonl"
  [ ! -e "$SENT" ]
  _all_lines_json "$f" "${#HOSTILE[@]}"
  for i in "${!HOSTILE[@]}"; do
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .content)" = "${HOSTILE[$i]}" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .type)" = "${HOSTILE[$i]}" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .instance)" = "inst" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r 'keys | join(",")')" = "content,hash,instance,prev_hash,ts,type" ]
  done
  run bash "$EX" verify --project "$W" --instance inst
  [ "$status" -eq 0 ]
  [[ "$output" == *"INTACT (${#HOSTILE[@]} entries)"* ]]
}

@test "exchange-ledger: el hash es sha256(ts+instance+type+content+prev) y encadena" {
  bash "$EX" append --project "$W" --instance inst --type t --content "x', 'hash': 'f" >/dev/null
  bash "$EX" append --project "$W" --instance inst --type t --content "dos" >/dev/null
  local f="$W/coordinacion/exchange/inst.jsonl" l1 l2 want
  l1="$(sed -n 1p "$f")"; l2="$(sed -n 2p "$f")"
  [ "$(jq -r .prev_hash <<<"$l1")" = "genesis" ]
  [ "$(jq -r .prev_hash <<<"$l2")" = "$(jq -r .hash <<<"$l1")" ]
  want="$(jq -j '.ts, .instance, .type, .content, .prev_hash' <<<"$l1" | sha256sum | awk '{print $1}')"
  [ "$(jq -r .hash <<<"$l1")" = "$want" ]
}

@test "exchange-ledger: verify detecta una entrada con prev_hash alterado" {
  local i
  for i in 0 1 2; do
    bash "$EX" append --project "$W" --instance inst --type t --content "${HOSTILE[$i]}" >/dev/null
  done
  _tamper_line2 "$W/coordinacion/exchange/inst.jsonl"
  run bash "$EX" verify --project "$W" --instance inst
  [ "$status" -ne 0 ]
  [[ "$output" == *"BROKEN chain at line 2"* ]]
}

@test "governance-audit-log: valores hostiles en actor, action y target vuelven intactos" {
  local i f="$W/output/audit-trail.jsonl"
  for i in "${!HOSTILE[@]}"; do
    CLAUDE_PROJECT_DIR="$W" run bash "$GOV" append --actor "${HOSTILE[$i]}" --action "${HOSTILE[$i]}" --target "${HOSTILE[$i]}"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$SENT" ]
  _all_lines_json "$f" "${#HOSTILE[@]}"
  for i in "${!HOSTILE[@]}"; do
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .actor)" = "${HOSTILE[$i]}" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .action)" = "${HOSTILE[$i]}" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r .target)" = "${HOSTILE[$i]}" ]
    [ "$(sed -n "$((i + 1))p" "$f" | jq -r 'keys | join(",")')" = "action,actor,hash,prev_hash,target,tenant,ts" ]
  done
  CLAUDE_PROJECT_DIR="$W" run bash "$GOV" verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"${#HOSTILE[@]} entries, ${#HOSTILE[@]} valid, 0 broken"* ]]
  CLAUDE_PROJECT_DIR="$W" run bash "$GOV" export --format md
  [ "$status" -eq 0 ]
  [ ! -e "$SENT" ]
  [[ "$output" == *"| 1 | "* ]]
  [[ "$output" == *"Total: ${#HOSTILE[@]} entries"* ]]
}

@test "governance-audit-log: tenant/target vacíos dan null, actor vacío da system, hash sin cambios" {
  CLAUDE_PROJECT_DIR="$W" bash "$GOV" append --action "x', 'hash': 'f" >/dev/null
  CLAUDE_PROJECT_DIR="$W" bash "$GOV" append --action dos >/dev/null
  local f="$W/output/audit-trail.jsonl" l1 l2 want
  l1="$(sed -n 1p "$f")"; l2="$(sed -n 2p "$f")"
  [ "$(jq -r .tenant <<<"$l1")" = "null" ]
  [ "$(jq -r .target <<<"$l1")" = "null" ]
  [ "$(jq -r .actor <<<"$l1")" = "system" ]
  [ "$(jq -r .action <<<"$l1")" = "x', 'hash': 'f" ]
  [ "$(jq -r .prev_hash <<<"$l1")" = "genesis" ]
  [ "$(jq -r .prev_hash <<<"$l2")" = "$(jq -r .hash <<<"$l1")" ]
  # Fórmula original: el actor vacío entra como "" en el hash, no como "system".
  want="$(jq -j '"\(.ts)|||\(.action)||\(.prev_hash)"' <<<"$l1" | sha256sum | awk '{print $1}')"
  [ "$(jq -r .hash <<<"$l1")" = "$want" ]
}

@test "governance-audit-log: verify detecta una entrada con prev_hash alterado" {
  local i
  for i in 0 1 2; do
    CLAUDE_PROJECT_DIR="$W" bash "$GOV" append --actor "${HOSTILE[$i]}" --action a >/dev/null
  done
  _tamper_line2 "$W/output/audit-trail.jsonl"
  CLAUDE_PROJECT_DIR="$W" run bash "$GOV" verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"BREAK at entry 2"* ]]
}

@test "ningún python3 -c de los dos libros lleva un dato del shell en su texto" {
  # Regla L2 sobre el fichero entero: la cadena de -c puede abarcar varias líneas.
  run python3 -I - "$EX" "$GOV" <<'PY'
import re, sys
bad = []
for p in sys.argv[1:]:
    for m in re.finditer(r'python3 -c "[^"]*\$[A-Za-z_{(]', open(p, encoding="utf-8").read()):
        bad.append(p)
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
  [ "$status" -eq 0 ]
}
