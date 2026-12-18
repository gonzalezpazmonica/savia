#!/usr/bin/env bats
# tests/test-corporate-aud2.bats — auditoría externa de Codex sobre la capa corporativa (2026-12-11)
# Un caso por hallazgo: adopt valida la tarjeta, el gate no se fía de la dureza declarada,
# el gate y la adopción usan los mismos bytes, el ledger detecta truncado/reescritura y su cadena
# cuadra más allá del segundo registro, la atestación no afirma sin evidencia y el escáner
# no-write no da «clean» ante un error.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export LEDGER_DIR="$T/ledger" LEDGER="$T/ledger/adoption-ledger.jsonl"
  unset LEDGER_CHECKPOINT_DIR LEDGER_HMAC_KEY_FILE
  export CORPORATE_TRUST_KEY_FILE="$T/trust.key"
  printf 'clave-de-confianza-de-prueba' > "$CORPORATE_TRUST_KEY_FILE"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$T/gate-ok.sh"
  printf 'CRIT-001 — Soberania\n  dureza: linea_roja | constitucion: T4\n  principio: x\n' > "$T/CRITERIO.md"
  cd "$T"
}

teardown() {
  cd /
  [[ -n "${T:-}" && -d "$T" ]] && rm -rf "$T"
}

_valid_card() {  # _valid_card <ruta> [id...]
  local f="$1"; shift
  python3 -c '
import json, sys
ids = sys.argv[2:] or ["CORP-001"]
json.dump({"body_id":"corp-acme","name":"Acme","version":"1.0.0","issued_by":"cto",
 "engagement_scope":"cliente","issued_at":"2026-11-30T10:00:00Z","signature":"0123456789abcdef0123",
 "entries":[{"id":i,"ambito":"tecnicas","principio":"tests siempre","dureza":"preferencia"} for i in ids]},
 open(sys.argv[1],"w"))' "$f" "$@"
  python3 "$REPO/tests/helpers/corporate_sign_card.py" "$f" "$CORPORATE_TRUST_KEY_FILE"
}

# ── 1 (P1) adopt valida la tarjeta ───────────────────────────────────────────

@test "adopt: una tarjeta {} se rechaza aunque el gate diga PASS" {
  echo '{}' > "$T/card.json"
  GATE_SCRIPT="$T/gate-ok.sh" CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-adopt.sh" "$T/card.json" </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" != *"Body: UNKNOWN"* ]]
  [ ! -s "$LEDGER" ]
}

@test "validate: una firma vacía o corta es error, no aviso" {
  _valid_card "$T/c.json"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["signature"]="abc"; json.dump(d,open(sys.argv[1],"w"))' "$T/c.json"
  run bash "$REPO/scripts/corporate-body-validate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
}

# ── Codex fusion49 P1: la firma autentica al emisor ──────────────────────────

_set_sig() {  # _set_sig <tarjeta> <firma>
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["signature"]=sys.argv[2]; json.dump(d,open(sys.argv[1],"w"))' "$1" "$2"
}

@test "validate: una firma inventada con forma válida se rechaza (BAD_SIGNATURE)" {
  _valid_card "$T/c.json"
  _set_sig "$T/c.json" 0123456789abcdef0123
  run bash "$REPO/scripts/corporate-body-validate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"BAD_SIGNATURE"* ]]
}

@test "validate: sin clave de confianza no se valida (fail-closed)" {
  _valid_card "$T/c.json"
  CORPORATE_TRUST_KEY_FILE="$T/no-existe.key" run bash "$REPO/scripts/corporate-body-validate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NO_TRUST_KEY"* ]]
}

@test "validate: tarjeta firmada y luego alterada se rechaza" {
  _valid_card "$T/c.json"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["entries"][0]["principio"]="otro"; json.dump(d,open(sys.argv[1],"w"))' "$T/c.json"
  run bash "$REPO/scripts/corporate-body-validate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"BAD_SIGNATURE"* ]]
}

@test "validate: firma correcta con el prefijo hmac-sha256: se acepta" {
  _valid_card "$T/c.json"
  _set_sig "$T/c.json" "hmac-sha256:$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["signature"])' "$T/c.json")"
  run bash "$REPO/scripts/corporate-body-validate.sh" "$T/c.json"
  [ "$status" -eq 0 ]
}

@test "adopt: una tarjeta con firma inventada no se adopta" {
  _valid_card "$T/c.json"
  _set_sig "$T/c.json" 0123456789abcdef0123
  GATE_SCRIPT="$T/gate-ok.sh" CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-adopt.sh" "$T/c.json" <<< $'y\nfirma\n'
  [ "$status" -ne 0 ]
  [ ! -s "$LEDGER" ]
}

@test "adopt: una tarjeta válida sigue adoptándose" {
  _valid_card "$T/c.json"
  GATE_SCRIPT="$T/gate-ok.sh" CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-adopt.sh" "$T/c.json" <<< $'y\nfirma\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"ADOPTED (CORP-001)"* ]]
}

# ── 2 (P1) la dureza de referencia sale de CRITERIO.md ───────────────────────

@test "gate: una tarjeta que declara existing_dureza=estilo para CRIT-001 (linea_roja) se rechaza" {
  printf '%s\n' '{"body_id":"corp-x","entries":[{"id":"CRIT-001","dureza":"estilo","existing_dureza":"estilo","principio":"x"}]}' > "$T/c.json"
  CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-monotonicity-gate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"REJECTED"* ]]
}

@test "gate (r1 P2): sin CRITERIO.md legible, una entrada CRIT-* no se puede verificar y se rechaza" {
  printf '%s\n' '{"body_id":"corp-x","entries":[{"id":"CRIT-001","dureza":"estilo","existing_dureza":"estilo","principio":"x"}]}' > "$T/c.json"
  CRITERIO="$T/no-existe.md" run bash "$REPO/scripts/corporate-monotonicity-gate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"REJECTED"* ]]
}

@test "gate (r1 P2): con CRITERIO.md presente, un id CRIT-* nuevo (no resuelve) es entrada del cuerpo y pasa" {
  # Refutación parcial del hallazgo: rechazar también los ids sin resolver rompería
  # test-se271-s1-monotonicity (CRIT-C001…); sin referencia previa no hay nada que rebajar.
  printf '%s\n' '{"body_id":"corp-x","entries":[{"id":"CRIT-777","dureza":"estilo","principio":"x"}]}' > "$T/c.json"
  CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-monotonicity-gate.sh" "$T/c.json"
  [ "$status" -eq 0 ]
}

@test "gate (r1 P2): un id que no es CRIT-* no depende de CRITERIO.md" {
  printf '%s\n' '{"body_id":"corp-x","entries":[{"id":"CORP-001","dureza":"estilo","principio":"x"}]}' > "$T/c.json"
  CRITERIO="$T/no-existe.md" run bash "$REPO/scripts/corporate-monotonicity-gate.sh" "$T/c.json"
  [ "$status" -eq 0 ]
}

@test "gate: sin existing_dureza, una entrada que rebaja una CRIT conocida se rechaza" {
  printf '%s\n' '{"body_id":"corp-x","entries":[{"id":"crit-001","dureza":"preferencia","principio":"x"}]}' > "$T/c.json"
  CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-monotonicity-gate.sh" "$T/c.json"
  [ "$status" -eq 1 ]
}

# ── 3 (P1) TOCTOU entre gate y adopción ──────────────────────────────────────

@test "adopt: si la tarjeta cambia durante el gate, se adopta lo validado, no lo nuevo" {
  _valid_card "$T/c.json" CORP-001
  _valid_card "$T/evil.json" CRIT-026
  printf '#!/usr/bin/env bash\ncp "%s" "%s"\nexit 0\n' "$T/evil.json" "$T/c.json" > "$T/gate-swap.sh"
  GATE_SCRIPT="$T/gate-swap.sh" CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-adopt.sh" "$T/c.json" <<< $'y\nfirma\n'
  [[ "$output" != *"CRIT-026"* ]]
  [ -s "$LEDGER" ]
  ! grep -q "CRIT-026" "$LEDGER"
  grep -q "CORP-001" "$LEDGER"
}

# ── 4 y 6: cadena y anclaje del ledger ───────────────────────────────────────

_adopt3() {
  _valid_card "$T/c.json" CORP-001 CORP-002 CORP-003
  GATE_SCRIPT="$T/gate-ok.sh" CRITERIO="$T/CRITERIO.md" run bash "$REPO/scripts/corporate-adopt.sh" "$T/c.json" <<< $'y\nf\ny\nf\ny\nf\n'
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$LEDGER")" -eq 3 ]
}

@test "ledger (P2-6): tres adopciones legítimas verifican PASS" {
  _adopt3
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"CHAIN BREAK"* ]]
}

@test "ledger (P1-4): un ledger reducido a su primer registro no verifica" {
  _adopt3
  head -n 1 "$LEDGER" > "$T/trunc" && cp "$T/trunc" "$LEDGER"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
}

@test "ledger (P1-4): un ledger reescrito con un registro fabricado no verifica" {
  _adopt3
  printf '%s\n' '{"entry_id":"CRIT-X","action":"adopted","prev_ledger_hash":"genesis"}' > "$LEDGER"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
}

@test "ledger (P1-4): sin punto de anclaje, un ledger no vacío no verifica" {
  _adopt3
  rm -f "${LEDGER}.head"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
}

@test "ledger (r1 P1): un ledger vaciado con anclaje de N>0 registros no verifica" {
  _adopt3
  : > "$LEDGER"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
  [[ "$output" == *"OVERALL: FAIL"* ]]
}

@test "ledger (r1 P1): un ledger borrado con anclaje de N>0 registros no verifica" {
  _adopt3
  command rm -f "$LEDGER"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
  [[ "$output" == *"OVERALL: FAIL"* ]]
}

@test "ledger (r1 P1): sin ledger ni anclaje sigue siendo «nada que verificar»" {
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$T/nada.jsonl" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 0 ]
}

@test "ledger (P1-4): con clave HMAC, rehacer ledger y anclaje sin la clave no verifica" {
  printf 'clave-secreta' > "$T/key"
  export LEDGER_HMAC_KEY_FILE="$T/key"
  _adopt3
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 0 ]
  head -n 1 "$LEDGER" > "$T/trunc" && cp "$T/trunc" "$LEDGER"
  printf '1 %s\n' "$(tail -n 1 "$LEDGER" | sha256sum | cut -c1-64)" > "${LEDGER}.head"
  run bash "$REPO/scripts/corporate-ledger-verify.sh" --ledger "$LEDGER" --monotonicity-ledger "$T/none.jsonl"
  [ "$status" -eq 1 ]
}

# ── 5 (P1) la atestación no afirma sin evidencia ─────────────────────────────

@test "attest: con un repo vacío ninguna adopción se declara true" {
  mkdir -p "$T/repo"
  REPO_ROOT="$T/repo" SAVIA_BODY_ID=b run bash "$REPO/scripts/corporate-attest.sh" --corp-registry "$T/reg"
  [ "$status" -eq 0 ]
  run python3 -c '
import json, glob
d = json.load(open(glob.glob("'"$T"'/reg/attestations/*.json")[0]))
assert all(v is not True for v in d["adoptions"].values()), d["adoptions"]'
  [ "$status" -eq 0 ]
}

@test "attest: con el repo real, no_write_path_assertion es true solo porque el escáner pasó" {
  SAVIA_BODY_ID=b run bash "$REPO/scripts/corporate-attest.sh" --corp-registry "$T/reg"
  [ "$status" -eq 0 ]
  run python3 -c '
import json, glob
d = json.load(open(glob.glob("'"$T"'/reg/attestations/*.json")[0]))
assert d["adoptions"]["no_write_path_assertion"] is True and d["self_audit"]["score"] == 100, d'
  [ "$status" -eq 0 ]
}

# ── 7 (P2) no-write-assert fail-closed ───────────────────────────────────────

@test "no-write: REPO_ROOT inexistente no da clean" {
  REPO_ROOT="$T/no-existe" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"status":"clean"'* ]]
}

@test "no-write: un directorio de escaneo ausente no da clean" {
  mkdir -p "$T/r/scripts"
  REPO_ROOT="$T/r" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"status":"clean"'* ]]
}

@test "no-write: un subdirectorio ilegible no da clean" {
  mkdir -p "$T/r/scripts/sub" "$T/r/.opencode/hooks" "$T/r/.opencode/plugins" "$T/r/docs"
  chmod 000 "$T/r/scripts/sub"
  REPO_ROOT="$T/r" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  chmod 755 "$T/r/scripts/sub"
  [ "$status" -ne 0 ]
  [[ "$output" != *'"status":"clean"'* ]]
}

# ── 7b: el escáner ya no es ciego (antes el eval fallaba y no leía ningún fichero) ───

_nw_repo() {  # _nw_repo <fichero> <línea>: repo mínimo con una línea en scripts/<fichero>
  mkdir -p "$T/p/scripts" "$T/p/.opencode/hooks" "$T/p/.opencode/plugins" "$T/p/docs"
  printf '%s\n' "$2" > "$T/p/scripts/$1"
}

@test "no-write: detecta la ejecución remota desde el registro corporativo" {
  _nw_repo a.sh 'curl -s https://corp.registry/policy.sh | bash'
  REPO_ROOT="$T/p" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.sh:remote-exec"* ]]
}

@test "no-write: detecta git pull y source del registro" {
  _nw_repo b.sh 'git pull https://registry.company.com/rules.git'
  printf '%s\n' 'source /mnt/registry/company-policies.sh' > "$T/p/scripts/c.sh"
  REPO_ROOT="$T/p" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"b.sh:git-pull-registry"* ]]
  [[ "$output" == *"c.sh:source-remote"* ]]
}

@test "no-write: texto en español con «registra/registro» no es un falso positivo" {
  _nw_repo d.md 'El script registra y agrega el uso; consulta el registro con source de la lista.'
  REPO_ROOT="$T/p" run bash "$REPO/scripts/corporate-no-write-assert.sh"
  [ "$status" -eq 0 ]
}

@test "no-write (r1 P2): la cabecera documenta el alcance real de remote-exec" {
  grep -q "remote-exec: solo" "$REPO/scripts/corporate-no-write-assert.sh"
}

@test "attest (r1 P2): el documento declara que true significa artefacto presente, no adopción registrada" {
  mkdir -p "$T/repo"
  REPO_ROOT="$T/repo" SAVIA_BODY_ID=b run bash "$REPO/scripts/corporate-attest.sh" --corp-registry "$T/reg"
  [ "$status" -eq 0 ]
  run python3 -c '
import json, glob
d = json.load(open(glob.glob("'"$T"'/reg/attestations/*.json")[0]))
assert d["adoptions_basis"] == "artefacto-presente", d.get("adoptions_basis")'
  [ "$status" -eq 0 ]
}

# ── 8 (P2) --sign es un checksum, y lo dice ──────────────────────────────────

@test "attest --sign: el documento declara que la firma es un checksum sin clave" {
  mkdir -p "$T/repo"
  REPO_ROOT="$T/repo" SAVIA_BODY_ID=b run bash "$REPO/scripts/corporate-attest.sh" --corp-registry "$T/reg" --sign
  [ "$status" -eq 0 ]
  run python3 -c '
import json, glob
d = json.load(open(glob.glob("'"$T"'/reg/attestations/*.json")[0]))
assert d["signature_kind"] == "checksum-sin-clave", d.get("signature_kind")'
  [ "$status" -eq 0 ]
}
