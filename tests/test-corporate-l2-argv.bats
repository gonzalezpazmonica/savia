#!/usr/bin/env bats
# tests/test-corporate-l2-argv.bats — lección L2 en la capa corporativa (quema 2026-11-30)
# corporate-attest.sh, corporate-body-validate.sh y corporate-monotonicity-gate.sh:
# rutas (REPO_ROOT, tarjeta), firma y fecha van a Python por argv o entorno, nunca
# dentro del texto del programa. Una comilla en la ruta no cambia la firma ni el
# veredicto, y no ejecuta código. Hermano de tests/test-corporate-adopt-argv.bats (#1673).

ATTEST="scripts/corporate-attest.sh"
VALIDATE="scripts/corporate-body-validate.sh"
GATE="scripts/corporate-monotonicity-gate.sh"

# Nombres de directorio hostiles: comilla suelta, triple comilla, sustitución de
# orden de shell y una inyección Python que es sintaxis válida dentro de open('…').
EVIL1="q'uno"
EVIL2="tri'''ple"
EVIL3='sub$(touch centinela)'
EVIL4="x'+str(__import__('os').system('touch centinela'))+'"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export LEDGER_DIR="$T/ledger" LEDGER="$T/ledger/m.jsonl"
  export CORPORATE_TRUST_KEY_FILE="$T/trust.key"
  printf 'clave-de-confianza-de-prueba' > "$CORPORATE_TRUST_KEY_FILE"
  cd "$T"
}

teardown() {
  cd /
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T"
}

_no_centinela() {
  [ ! -e "$T/centinela" ]
  [ ! -e "$REPO/centinela" ]
}

_fake_repo() {  # _fake_repo <dir>: REPO_ROOT con versión y declinaciones conocidas
  mkdir -p "$1/.claude" "$1/corporate"
  printf '{"version": "9.8.7"}\n' > "$1/.claude/settings.json"
  printf 'declinations:\n  - id: corp-x\n    reason: "no aplica"\n' > "$1/corporate/declinations.yaml"
}

_valid_card() {  # _valid_card <ruta>
  python3 -c 'import json,sys; json.dump({"body_id":"corp-acme","name":"Acme","version":"1.0.0","issued_by":"cto","engagement_scope":"cliente","issued_at":"2026-11-30T10:00:00Z","signature":"0123456789abcdef0123","entries":[{"id":"CORP-001","ambito":"tecnicas","principio":"tests siempre","dureza":"linea_roja"}]}, open(sys.argv[1],"w"))' "$1"
  python3 "$REPO/tests/helpers/corporate_sign_card.py" "$1" "$CORPORATE_TRUST_KEY_FILE"
}

_invalid_card() {  # versión no semver y ámbito desconocido
  python3 -c 'import json,sys; json.dump({"body_id":"corp-acme","name":"Acme","version":"uno","issued_by":"cto","engagement_scope":"cliente","issued_at":"2026-11-30T10:00:00Z","signature":"0123456789abcdef0123","entries":[{"id":"CORP-001","ambito":"inventado","principio":"p","dureza":"linea_roja"}]}, open(sys.argv[1],"w"))' "$1"
}

# _attest <repo_root>: imprime el fichero de atestación firmado
_attest() {
  local reg="$T/reg-$RANDOM"
  REPO_ROOT="$1" SAVIA_BODY_ID="body-test" run bash "$REPO/$ATTEST" --corp-registry "$reg" --sign
  [ "$status" -eq 0 ]
  local f
  f=$(ls "$reg"/attestations/*.json)
  cat "$f"
}

# _check_attest <fichero>: versión y declinaciones leídas del REPO_ROOT, firma correcta
_check_attest() {
  python3 - "$1" <<'PY'
import hashlib, json, sys
doc = json.load(open(sys.argv[1]))
assert doc["body"]["savia_version"] == "9.8.7", doc["body"]
assert doc["declinations"] == [{"id": "corp-x", "reason": "no aplica"}], doc["declinations"]
sig = doc.pop("signature")
assert sig["algo"] == "sha256"
assert sig["signed_at"] == doc["generated_at"], sig
assert sig["hash"] == hashlib.sha256(json.dumps(doc, indent=2).encode()).hexdigest(), sig
print("OK")
PY
}

@test "attest: con REPO_ROOT normal lee versión y declinaciones y la firma cuadra" {
  _fake_repo "$T/normal"
  _attest "$T/normal" > "$T/a.json"
  run _check_attest "$T/a.json"
  [ "$status" -eq 0 ]
  [ "$output" = "OK" ]
}

@test "attest: REPO_ROOT con comillas y \$(…) da la misma versión, declinaciones y firma, sin ejecutar código" {
  local d
  for d in "$EVIL1" "$EVIL2" "$EVIL3" "$EVIL4"; do
    _fake_repo "$T/$d"
    _attest "$T/$d" > "$T/a.json"
    run _check_attest "$T/a.json"
    [ "$status" -eq 0 ] || { echo "ruta: $d → $output"; return 1; }
    _no_centinela
  done
}

@test "attest: la firma no cambia de fórmula (sha256 del documento sin firmar, indent=2)" {
  _fake_repo "$T/normal"
  _attest "$T/normal" > "$T/a.json"
  run python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sorted(d["signature"]))' "$T/a.json"
  [ "$output" = "['algo', 'hash', 'signed_at']" ]
}

@test "validate: tarjeta válida en ruta normal y en rutas hostiles da VALID, sin ejecutar código" {
  local d
  for d in normal "$EVIL1" "$EVIL2" "$EVIL3" "$EVIL4"; do
    mkdir -p "$T/$d"
    _valid_card "$T/$d/body.card.json"
    run bash "$REPO/$VALIDATE" "$T/$d/body.card.json"
    [ "$status" -eq 0 ] || { echo "ruta: $d → $output"; return 1; }
    [[ "$output" == *"RESULT: VALID"* ]]
    _no_centinela
  done
}

@test "validate: tarjeta inválida en ruta hostil sigue rechazada por sus errores reales" {
  local d
  for d in normal "$EVIL1" "$EVIL4"; do
    mkdir -p "$T/$d"
    _invalid_card "$T/$d/body.card.json"
    run bash "$REPO/$VALIDATE" "$T/$d/body.card.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"BAD_VERSION"* ]]
    [[ "$output" == *"unknown ambito"* ]]
    [[ "$output" == *"RESULT: INVALID"* ]]
    _no_centinela
  done
}

@test "validate: fichero que no es JSON sigue rechazado en ruta hostil" {
  mkdir -p "$T/$EVIL2"
  printf 'no json' > "$T/$EVIL2/body.card.json"
  run bash "$REPO/$VALIDATE" "$T/$EVIL2/body.card.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Not valid JSON"* ]]
}

@test "gate: tarjeta en ruta hostil, «excepción» sigue rechazada y una limpia pasa" {
  local d
  for d in "$EVIL1" "$EVIL3" "$EVIL4"; do
    mkdir -p "$T/$d"
    python3 -c 'import json,sys; json.dump({"body_id":"corp-a","version":"1.0.0","entries":[{"id":"CORP-1","dureza":"linea_roja","principio":"Se permite una EXCEPCIÓN cuando no aplicará"}]}, open(sys.argv[1],"w"), ensure_ascii=False)' "$T/$d/bad.json"
    python3 -c 'import json,sys; json.dump({"body_id":"corp-a","version":"1.0.0","entries":[{"id":"CORP-1","dureza":"linea_roja","principio":"Los tests son obligatorios"}]}, open(sys.argv[1],"w"))' "$T/$d/ok.json"
    run bash "$REPO/$GATE" "$T/$d/bad.json"
    [ "$status" -eq 1 ] || { echo "ruta: $d → $output"; return 1; }
    [[ "$output" == *"relaxation signal"* ]]
    run bash "$REPO/$GATE" "$T/$d/ok.json"
    [ "$status" -eq 0 ]
    _no_centinela
  done
}

@test "estructura: ningún python3 -c de los tres guiones lleva \$ entre comillas dobles" {
  run grep -nE 'python3? -c "[^"]*\$[A-Za-z_{(@*0-9]' "$REPO/$ATTEST" "$REPO/$VALIDATE" "$REPO/$GATE"
  [ "$status" -eq 1 ] || { echo "$output"; return 1; }
}
