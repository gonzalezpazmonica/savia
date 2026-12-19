#!/usr/bin/env bats
# SE-376 — iac-security-scanner: comportamiento real de iac-security-scan.sh e
# iac-security-baseline.sh con un trivy y un docker falsos (sin red, sin instalar nada).
# Ref: docs/rules/domain/iac-security-policy.md · docs/propuestas/SE-241-iac-security-scanning.md
# Ref: .claude/skills/iac-security-scanner/SKILL.md
set -uo pipefail

SCRIPT="scripts/iac-security-scan.sh"
BASELINE="scripts/iac-security-baseline.sh"
bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WORK="$(mktemp -d -p "${BATS_TEST_TMPDIR:-/tmp}")"
  # Proyecto aislado: los informes van a $WORK/proj/output/security, nunca al repo real.
  mkdir -p "$WORK/proj/scripts" "$WORK/stub" "$WORK/sys" "$WORK/cwd"
  cp "$REPO_ROOT/$SCRIPT" "$REPO_ROOT/$BASELINE" "$WORK/proj/scripts/"
  mkdir -p "$WORK/proj/.claude/hooks/lib"
  cp "$REPO_ROOT/.claude/hooks/lib/gate-result.sh" "$WORK/proj/.claude/hooks/lib/"
  SCAN="$WORK/proj/scripts/iac-security-scan.sh"
  BASE="$WORK/proj/scripts/iac-security-baseline.sh"
  OUT="$WORK/proj/output/security"
  # PATH controlado: solo utilidades básicas (ni trivy ni docker reales del runner).
  for b in bash python3 find grep xargs mkdir mktemp mv cp rm date cat dirname basename \
           sort head tail wc tr sed awk env ls chmod ln; do
    p="$(command -v "$b")" && ln -sf "$p" "$WORK/sys/$b"
  done
  # trivy falso: apunta argumentos, escribe $TRIVY_JSON (o $TRIVY_RAW) y respeta --exit-code/--output.
  cat > "$WORK/stub/trivy" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
open(os.environ["TRIVY_LOG"], "a").write("\t".join(a) + "\n")
if os.environ.get("TRIVY_FAIL") == "1":
    sys.stderr.write("FATAL: stub failure\n"); sys.exit(1)
raw = os.environ.get("TRIVY_RAW")
txt = raw if raw is not None else open(os.environ["TRIVY_JSON"]).read()
out = a[a.index("--output") + 1] if "--output" in a else None
fmt = a[a.index("--format") + 1] if "--format" in a else "table"
ec = int(a[a.index("--exit-code") + 1]) if "--exit-code" in a else 0
if fmt == "json":
    (open(out, "w").write(txt) if out else sys.stdout.write(txt))
try:
    n = sum(len(r.get("Misconfigurations") or []) for r in json.loads(txt).get("Results") or [])
except Exception as exc:
    sys.stderr.write("stub: %s\n" % exc); n = 0
sys.exit(int(os.environ["TRIVY_EXIT"]) if os.environ.get("TRIVY_EXIT") else (ec if n else 0))
STUB
  chmod +x "$WORK/stub/trivy"
  ORIG_PATH="$PATH"
  export TRIVY_LOG="$WORK/trivy.log" PATH="$WORK/stub:$WORK/sys"
  : > "$TRIVY_LOG"
  INFRA="$WORK/mi proyecto/infra"
  mkdir -p "$INFRA"
  printf 'resource "aws_s3_bucket" "b" { acl = "public-read" }\n' > "$INFRA/main.tf"
  printf 'FROM alpine\n' > "$INFRA/Dockerfile"
  findings_json > "$WORK/findings.json"
  export TRIVY_JSON="$WORK/findings.json"
  cd "$WORK/cwd" || return 1
}

teardown() { export PATH="$ORIG_PATH"; cd "$REPO_ROOT" || true; rm -rf "$WORK"; }

mis() { printf '{"ID":"%s","AVDID":"%s","Title":"%s","Severity":"%s","Status":"%s"}' "$1" "$2" "$3" "$4" "${5:-FAIL}"; }
findings_json() {
  printf '{"SchemaVersion":2,"Results":[{"Target":"main.tf","Misconfigurations":[%s,%s,%s]},' \
    "$(mis AVD-AWS-0089 AVD-AWS-0089 'S3 public ACL' HIGH)" "$(mis AVD-AWS-0057 AVD-AWS-0057 'IAM wildcard' CRITICAL)" \
    "$(mis AVD-AWS-0086 AVD-AWS-0086 'Block public acls' MEDIUM)"
  printf '{"Target":"Dockerfile","Misconfigurations":[%s,%s]}]}' \
    "$(mis DS002 AVD-DS-0002 'Root user' HIGH)" "$(mis DS026 AVD-DS-0026 'No healthcheck' LOW)"
}
only() { printf '{"Results":[{"Target":"main.tf","Misconfigurations":[%s]}]}' "$1" > "$WORK/only.json"; export TRIVY_JSON="$WORK/only.json"; }
report() { ls "$OUT"/iac-scan-*.json; }
jget() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$@"; }

# ── Seguridad del propio script ──────────────────────────────────────────────

@test "safety: ambos scripts declaran set -uo pipefail y pasan bash -n" {
  for s in "$SCRIPT" "$BASELINE"; do
    grep -q "set -uo pipefail" "$REPO_ROOT/$s"
    run bash -n "$REPO_ROOT/$s"
    [ "$status" -eq 0 ]
  done
}

# ── Positivos: severidades y umbrales ────────────────────────────────────────

@test "scan: IaC limpio (Results vacío) ⇒ exit 0, PASS y report JSON válido" {
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS"* ]]
  [ "$(jget "$(report)" 'd["status"]')" = "PASS" ]
}

@test "scan: CRITICAL y HIGH ⇒ exit 1 y el report cuenta 3 bloqueantes" {
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["summary"]["blocking"]')" = "3" ]
  [ "$(jget "$(report)" 'd["status"]')" = "FAIL" ]
}

@test "scan: MEDIUM y LOW se muestran como informativos y no bloquean (exit 0)" {
  printf '{"Results":[{"Target":"main.tf","Misconfigurations":[%s,%s]}]}' \
    "$(mis AVD-AWS-0086 AVD-AWS-0086 'Block public acls' MEDIUM)" "$(mis DS026 AVD-DS-0026 'No healthcheck' LOW)" > "$WORK/ml.json"
  TRIVY_JSON="$WORK/ml.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[INFO] MEDIUM"*"AVD-AWS-0086"* ]]
  [[ "$output" == *"[INFO] LOW"*"DS026"* ]]
}

@test "scan: --severity CRITICAL convierte HIGH en informativo (umbral más permisivo)" {
  only "$(mis DS002 AVD-DS-0002 'Root user' HIGH)"
  run bash "$SCAN" --path "$INFRA" --severity CRITICAL
  [ "$status" -eq 0 ]
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
}

@test "scan: --severity en minúsculas se normaliza (critical,high ⇒ bloquea)" {
  run bash "$SCAN" --path "$INFRA" --severity critical,high
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" '",".join(d["blocking_severities"])')" = "CRITICAL,HIGH" ]
}

@test "scan: trivy se invoca una sola vez, con --exit-code 0 y un ignorefile explícito" {
  run bash "$SCAN" --path "$INFRA"
  [ "$(wc -l < "$TRIVY_LOG")" -eq 1 ]
  grep -q -- $'--exit-code\t0' "$TRIVY_LOG"
  grep -q -- $'--ignorefile\t' "$TRIVY_LOG"
  grep -q -- $'--severity\tUNKNOWN,LOW,MEDIUM,HIGH,CRITICAL' "$TRIVY_LOG"
}

@test "scan: --skip-update en modo config pasa --skip-check-update a trivy" {
  run bash "$SCAN" --path "$INFRA" --skip-update
  grep -q -- '--skip-check-update' "$TRIVY_LOG"
  run grep -q -- '--skip-db-update' "$TRIVY_LOG"
  [ "$status" -ne 0 ]
}

@test "scan: --format json deja en stdout un JSON válido con los hallazgos" {
  run --separate-stderr bash "$SCAN" --path "$INFRA" --format json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d["findings"])==5, d'
}

@test "scan: escribe el summary Markdown con el veredicto FAIL" {
  run bash "$SCAN" --path "$INFRA"
  grep -q "FAIL" "$OUT"/iac-scan-*.md
  grep -q "Bloqueantes: 3" "$OUT"/iac-scan-*.md
}

@test "scan: detecta k8s en .yml, compose en .yaml y rutas con espacios" {
  printf 'apiVersion: v1\nkind: Pod\n' > "$INFRA/pod manifest.yml"
  printf 'services:\n  web:\n    image: x\n' > "$INFRA/docker-compose.prod.yaml"
  run bash "$SCAN" --path "$INFRA"
  [[ "$output" == *"kubernetes"* ]]
  [[ "$output" == *"docker-compose"* ]]
  [[ "$output" == *"terraform"* ]]
}

@test "scan: imagen con CVE CRITICAL ⇒ exit 1 e informe de imagen" {
  printf '{"Results":[{"Target":"img","Vulnerabilities":[{"VulnerabilityID":"CVE-2024-1","PkgName":"openssl","InstalledVersion":"1.0","Severity":"CRITICAL"}]}]}' > "$WORK/img.json"
  TRIVY_JSON="$WORK/img.json" run bash "$SCAN" --image myapp:latest
  [ "$status" -eq 1 ]
  [ "$(jget "$OUT"/iac-image-scan-*.json 'd["findings"][0]["id"]')" = "CVE-2024-1" ]
  grep -q $'^image\t' "$TRIVY_LOG"
}

# ── Fail-closed: herramienta ausente, rota o salida inválida ─────────────────

@test "scan: trivy falla (fatal) ⇒ exit 2 ERROR, sin afirmar hallazgos ni PASS" {
  TRIVY_FAIL=1 run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR"* ]]
  [[ "$output" != *"Hallazgos CRITICAL/HIGH detectados"* ]]
  [[ "$output" != *"PASS"* ]]
}

@test "scan: un fallo posterior sobrescribe el report PASS del mismo día con status ERROR" {
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  TRIVY_FAIL=1 run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [ "$(jget "$(report)" 'd["status"]')" = "ERROR" ]
  grep -q "ERROR" "$OUT"/iac-scan-*.md
}

@test "baseline: hacer source del scan solo carga funciones, no escanea" {
  run bash -c 'source "$1"; declare -F iac_run_trivy iac_evaluate >/dev/null && echo cargado' _ "$SCAN"
  [ "$status" -eq 0 ]
  [ "$output" = "cargado" ]
  [ ! -s "$TRIVY_LOG" ]
}

@test "scan: trivy devuelve JSON inválido ⇒ exit 2 (error, nunca PASS)" {
  TRIVY_RAW='not json' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"JSON"* ]]
}

@test "scan: trivy sale 0 con salida vacía ⇒ exit 2 (empty no es limpio)" {
  TRIVY_RAW='' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
}

@test "scan: sin trivy ni docker ⇒ exit 2 con instrucción de instalación" {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Ni Trivy ni Docker"* ]]
}

@test "scan: fallback docker monta la ruta (con espacios) en /workspace y evalúa su JSON" {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  cat > "$WORK/stub/docker" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$DOCKER_ARGS"
cat "$TRIVY_JSON"
STUB
  chmod +x "$WORK/stub/docker"
  DOCKER_ARGS="$WORK/docker.args" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  grep -qxF "$INFRA:/workspace:ro" "$WORK/docker.args"
  run grep -q -- '^--severity:' "$WORK/docker.args"
  [ "$status" -ne 0 ]
  [ "$(tail -1 "$WORK/docker.args")" = "/workspace" ]
}

@test "scan: fallback docker que falla ⇒ exit 2" {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  printf '#!/usr/bin/env bash\necho "Cannot connect to the Docker daemon" >&2\nexit 125\n' > "$WORK/stub/docker"
  chmod +x "$WORK/stub/docker"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
}

# ── Supresiones (.trivyignore) ───────────────────────────────────────────────

@test "scan: .trivyignore del path (con espacios) suprime y lo informa; CRITICAL suprimido avisa" {
  printf '# justificado\nAVD-AWS-0089\nAVD-AWS-0057\nDS002\n' > "$INFRA/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed"]')" = "3" ]
  [[ "$output" == *"CRITICAL suprimidos"* ]]
  [[ "$output" == *"[SUPRIMIDO]"* ]]
}

@test "scan: un .trivyignore del directorio actual NO suprime a escondidas (reject implícito)" {
  printf 'AVD-AWS-0089\nAVD-AWS-0057\nDS002\n' > "$WORK/cwd/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
}

@test "scan: --ignorefile explícito se aplica; si no existe ⇒ exit 2" {
  printf 'AVD-AWS-0089\nAVD-AWS-0057\nDS002\n' > "$WORK/ignore list"
  run bash "$SCAN" --path "$INFRA" --ignorefile "$WORK/ignore list"
  [ "$status" -eq 0 ]
  run bash "$SCAN" --path "$INFRA" --ignorefile "$WORK/no-existe"
  [ "$status" -eq 2 ]
}

@test "scan: supresión caducada (exp: pasado) no se aplica y se avisa" {
  printf 'AVD-AWS-0089 exp:2020-01-01\nAVD-AWS-0057\nDS002\n' > "$INFRA/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"caducadas"*"AVD-AWS-0089"* ]]
}

@test "scan: supresión por AVDID (AVD-DS-0002) cubre DS002; las no usadas se listan" {
  only "$(mis DS002 AVD-DS-0002 'Root user' HIGH)"
  printf 'AVD-DS-0002\nAVD-AWS-9999\n' > "$INFRA/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sin hallazgo asociado"*"AVD-AWS-9999"* ]]
}

@test "scan: entradas con Status PASS no cuentan como hallazgo" {
  only "$(mis AVD-AWS-0057 AVD-AWS-0057 'IAM wildcard' CRITICAL PASS)"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
}

# ── Argumentos inválidos ─────────────────────────────────────────────────────

@test "scan: severidad inválida o vacía ⇒ exit 2 (invalid, sin llamar a trivy)" {
  run bash "$SCAN" --path "$INFRA" --severity BOGUS
  [ "$status" -eq 2 ]
  run bash "$SCAN" --path "$INFRA" --severity ""
  [ "$status" -eq 2 ]
  [ ! -s "$TRIVY_LOG" ]
}

@test "scan: --format inválido ⇒ exit 2" {
  run bash "$SCAN" --path "$INFRA" --format xml
  [ "$status" -eq 2 ]
}

@test "scan: --path sin valor, path inexistente, argumento desconocido o sin args ⇒ exit 2" {
  run bash "$SCAN" --path
  [ "$status" -eq 2 ]
  [[ "$output" != *"unbound"* && "$output" != *"sin asignar"* ]]
  run bash "$SCAN" --path "$WORK/nope"
  [ "$status" -eq 2 ]
  run bash "$SCAN" --bogus
  [ "$status" -eq 2 ]
  run bash "$SCAN"
  [ "$status" -eq 2 ]
}

# ── Límites ──────────────────────────────────────────────────────────────────

@test "scan: directorio sin IaC (empty) ⇒ exit 0 pero dice NO_IAC, no PASS" {
  mkdir -p "$WORK/vacio"
  printf '{"Results":null}' > "$WORK/null.json"
  TRIVY_JSON="$WORK/null.json" run bash "$SCAN" --path "$WORK/vacio"
  [ "$status" -eq 0 ]
  [[ "$output" == *"NO_IAC"* ]]
  [ "$(jget "$(report)" 'd["status"]')" = "NO_IAC" ]
}

@test "scan: volumen grande (500 hallazgos HIGH) se cuenta exacto" {
  python3 -c 'import json; print(json.dumps({"Results":[{"Target":"f%d.tf"%i,"Misconfigurations":[{"ID":"AVD-X-%04d"%i,"Severity":"HIGH","Status":"FAIL"}]} for i in range(500)]}))' > "$WORK/big.json"
  TRIVY_JSON="$WORK/big.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["summary"]["blocking"]')" = "500" ]
}

# ── Baseline ─────────────────────────────────────────────────────────────────

@test "baseline: genera IDs con severidad y ficheros afectados; exit 0" {
  run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 0 ]
  grep -qx "AVD-AWS-0057" "$WORK/base.ignore"
  grep -qx "DS002" "$WORK/base.ignore"
  grep -q "CRITICAL.*main.tf" "$WORK/base.ignore"
  [ "$(grep -cvE '^(#|$)' "$WORK/base.ignore")" -eq 5 ]
}

@test "baseline: trivy falla ⇒ exit 2 y NO escribe un fichero que diga limpio (fail-open)" {
  TRIVY_FAIL=1 run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 2 ]
  [ ! -e "$WORK/base.ignore" ]
  [[ "$output" != *"limpio"* ]]
}

@test "baseline: JSON inválido ⇒ exit 2 sin fichero" {
  TRIVY_RAW='{"Results": [' run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 2 ]
  [ ! -e "$WORK/base.ignore" ]
}

@test "baseline: no sobrescribe un .trivyignore existente sin --force (block)" {
  printf 'AVD-MANUAL-1  # justificado a mano\n' > "$WORK/base.ignore"
  run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 2 ]
  grep -q "AVD-MANUAL-1" "$WORK/base.ignore"
  run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore" --force
  [ "$status" -eq 0 ]
  grep -qx "DS002" "$WORK/base.ignore"
}

@test "baseline: ignora entradas Status PASS y con IaC limpio escribe cero IDs" {
  only "$(mis AVD-AWS-0057 AVD-AWS-0057 'IAM wildcard' CRITICAL PASS)"
  run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 0 ]
  [ "$(grep -cvE '^(#|$)' "$WORK/base.ignore")" -eq 0 ]
}

@test "baseline: sin trivy ni docker ⇒ exit 2; --path sin valor ⇒ exit 2" {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  run bash "$BASE" --path "$INFRA" --output "$WORK/base.ignore"
  [ "$status" -eq 2 ]
  run bash "$BASE" --path
  [ "$status" -eq 2 ]
}

@test "baseline → scan: el baseline generado deja el gate en exit 0 y todo SUPRIMIDO" {
  run bash "$BASE" --path "$INFRA" --output "$INFRA/.trivyignore"
  [ "$status" -eq 0 ]
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed"]')" = "5" ]
}

@test "baseline → scan: sin --output escribe <path>/.trivyignore y el scan lo aplica (flujo documentado)" {
  run bash "$BASE" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ -f "$INFRA/.trivyignore" ]
  [ ! -e "$WORK/cwd/.trivyignore" ]
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed"]')" = "5" ]
}

@test "scan: exp: con formato inválido (2099/12/01) no se aplica y se avisa (reject)" {
  only "$(mis DS002 AVD-DS-0002 'Root user' HIGH)"
  printf 'DS002 exp:2099/12/01\n' > "$INFRA/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"exp: inválido"*"DS002"* ]]
}

# ── Contrato SE-453: resultado clean / findings / unknown ────────────────────

gate_line() { printf '%s\n' "$output" | tail -1; }

@test "gate-result: limpio ⇒ última línea clean; hallazgos ⇒ findings" {
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ "$(gate_line)" = 'gate-result: {"result":"clean","gaps":[]}' ]
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(gate_line)" = 'gate-result: {"result":"findings","gaps":[]}' ]
}

@test "gate-result: sin trivy ni docker ⇒ unknown con hueco missing_tool, nunca clean" {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [ "$(gate_line)" = 'gate-result: {"result":"unknown","gaps":[{"check":"trivy","reason":"missing_tool"}]}' ]
}

@test "gate-result: trivy roto ⇒ unknown con hueco unreadable del objetivo" {
  TRIVY_FAIL=1 run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [ "$(gate_line)" = 'gate-result: {"result":"unknown","gaps":[{"check":"trivy-config","reason":"unreadable"}]}' ]
}

@test "gate-result: --format json lleva result y gaps dentro del objeto (éxito y error)" {
  run --separate-stderr bash "$SCAN" --path "$INFRA" --format json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["result"]=="findings" and d["gaps"]==[] and len(d["findings"])==5, d'
  TRIVY_FAIL=1 run --separate-stderr bash "$SCAN" --path "$INFRA" --format json
  [ "$status" -eq 2 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d=={"result":"unknown","gaps":[{"check":"trivy-config","reason":"unreadable"}]}, d'
}

@test "gate-result: --format json con fallo al fusionar el report ⇒ exit 2 y unknown, no stdout vacío (revisión #1355)" {
  # python3 que falla solo al escribir `result` en el report (el script que llega por stdin lo asigna).
  local real; real="$(command -p readlink -f "$WORK/sys/python3")"
  rm "$WORK/sys/python3"
  printf '#!/bin/bash\nif [[ "${1:-}" == - ]]; then s=$(cat); [[ "$s" == *"d[\\"result\\"] ="* ]] && exit 1; exec %s "$@" <<<"$s"; fi\nexec %s "$@"\n' "$real" "$real" > "$WORK/sys/python3"
  chmod +x "$WORK/sys/python3"
  run --separate-stderr bash "$SCAN" --path "$INFRA" --format json
  [ "$status" -eq 2 ]
  printf '%s' "$output" | "$real" -c 'import json,sys; d=json.load(sys.stdin); assert d=={"result":"unknown","gaps":[{"check":"report","reason":"unreadable"}]}, d'
}

# Contrato de main (#1385): un error de argumentos es entrada que no se pudo evaluar ⇒ unknown/args, nunca clean.
@test "gate-result: un error de argumentos sale 2 con unknown/args:unreadable" {
  run bash "$SCAN" --format xml --path "$INFRA"
  [ "$status" -eq 2 ]
  [ "$(gate_line)" = 'gate-result: {"result":"unknown","gaps":[{"check":"args","reason":"unreadable"}]}' ]
}

# Revisión #1355 (5.ª, P2): hallazgos en una parte y hueco en la otra colapsaban a unknown y los hallazgos
# se perdían del resultado. Ahora gana findings (exit 1) con los huecos dentro, como prompt-security-scan.
@test "gate-result: hallazgos en --path y trivy roto en --image ⇒ exit 1, findings con el hueco de la imagen" {
  mv "$WORK/stub/trivy" "$WORK/stub/trivy.real"
  printf '#!/bin/bash\n[[ "$1" == image ]] && { echo "FATAL: imagen" >&2; exit 1; }\nexec %s/stub/trivy.real "$@"\n' "$WORK" > "$WORK/stub/trivy"
  chmod +x "$WORK/stub/trivy"
  run bash "$SCAN" --path "$INFRA" --image myapp:latest
  [ "$status" -eq 1 ]
  [ "$(gate_line)" = 'gate-result: {"result":"findings","gaps":[{"check":"trivy-image","reason":"unreadable"}]}' ]
  [[ "$output" == *"Hay partes sin verificar: trivy-image"* ]]
  run --separate-stderr bash "$SCAN" --path "$INFRA" --image myapp:latest --format json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["result"]=="findings" and d["gaps"]==[{"check":"trivy-image","reason":"unreadable"}] and len(d["findings"])==5, d'
}

@test "gate-result: sin python3 ⇒ unknown con hueco python3:missing_tool" {
  mv "$WORK/sys/python3" "$WORK/python3.off"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [ "$(gate_line)" = 'gate-result: {"result":"unknown","gaps":[{"check":"python3","reason":"missing_tool"}]}' ]
}

# Revisión #1355 (6.ª, P1): en --format json el objeto de stdout salía del report de --path aunque los
# hallazgos fueran de --image; con --path roto daba exit 1 y result "unknown" sin los hallazgos.
@test "gate-result: trivy roto en --path y hallazgos en --image ⇒ exit 1 y JSON findings con los hallazgos de la imagen" {
  printf '{"Results":[{"Target":"img","Vulnerabilities":[{"VulnerabilityID":"CVE-2024-1","PkgName":"openssl","InstalledVersion":"1.0","Severity":"CRITICAL"}]}]}' > "$WORK/img.json"
  mv "$WORK/stub/trivy" "$WORK/stub/trivy.real"
  printf '#!/bin/bash\n[[ "$1" == config ]] && { echo "FATAL: config" >&2; exit 1; }\nTRIVY_JSON=%s/img.json exec %s/stub/trivy.real "$@"\n' "$WORK" "$WORK" > "$WORK/stub/trivy"
  chmod +x "$WORK/stub/trivy"
  run bash "$SCAN" --path "$INFRA" --image myapp:latest
  [ "$status" -eq 1 ]
  [ "$(gate_line)" = 'gate-result: {"result":"findings","gaps":[{"check":"trivy-config","reason":"unreadable"}]}' ]
  run --separate-stderr bash "$SCAN" --path "$INFRA" --image myapp:latest --format json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["result"]=="findings" and d["gaps"]==[{"check":"trivy-config","reason":"unreadable"}] and [f["id"] for f in d["findings"]]==["CVE-2024-1"], d'
}

@test "gate-result: --path limpio y hallazgos en --image ⇒ JSON findings con los de la imagen, nunca clean" {
  printf '{"Results":[{"Target":"img","Vulnerabilities":[{"VulnerabilityID":"CVE-2024-1","PkgName":"openssl","InstalledVersion":"1.0","Severity":"CRITICAL"}]}]}' > "$WORK/img.json"
  printf '{"Results":[]}' > "$WORK/clean.json"
  mv "$WORK/stub/trivy" "$WORK/stub/trivy.real"
  printf '#!/bin/bash\nj=%s/clean.json; [[ "$1" == image ]] && j=%s/img.json\nTRIVY_JSON=$j exec %s/stub/trivy.real "$@"\n' "$WORK" "$WORK" "$WORK" > "$WORK/stub/trivy"
  chmod +x "$WORK/stub/trivy"
  run --separate-stderr bash "$SCAN" --path "$INFRA" --image myapp:latest --format json
  [ "$status" -eq 1 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["result"]=="findings" and d["gaps"]==[] and [f["id"] for f in d["findings"]]==["CVE-2024-1"], d'
  # Caso negativo: ambas partes limpias ⇒ exit 0 y clean.
  printf '{"Results":[]}' > "$WORK/img.json"
  run --separate-stderr bash "$SCAN" --path "$INFRA" --image myapp:latest --format json
  [ "$status" -eq 0 ]
  printf '%s' "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["result"]=="clean" and d["gaps"]==[], d'
}

# ── SE-376 S03 g8: huecos que dejaban vivos mutantes del script ─────────────────────────────────

docker_stub() {
  mv "$WORK/stub/trivy" "$WORK/trivy.off"
  cat > "$WORK/stub/docker" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$DOCKER_ARGS"
cat "$TRIVY_JSON"
STUB
  chmod +x "$WORK/stub/docker"
  export DOCKER_ARGS="$WORK/docker.args"
}

@test "g8: --path, --ignorefile y --format con valor vacío o que parece otra opción ⇒ exit 2 'requiere un valor'" {
  run bash "$SCAN" --path ""
  [ "$status" -eq 2 ]
  [[ "$output" == *"--path requiere un valor"* ]]
  run bash "$SCAN" --path --severity CRITICAL
  [ "$status" -eq 2 ]
  [[ "$output" == *"--path requiere un valor"* ]]
  run bash "$SCAN" --path "$INFRA" --ignorefile ""
  [ "$status" -eq 2 ]
  [[ "$output" == *"--ignorefile requiere un valor"* ]]
  [ ! -s "$TRIVY_LOG" ]
}

@test "g8: --severity sin valor al final ⇒ exit 2 (no aborta por variable sin definir)" {
  run bash "$SCAN" --path "$INFRA" --severity
  [ "$status" -eq 2 ]
  [[ "$output" == *"--severity requiere un valor"* ]]
}

@test "g8: --severity con espacios tras la coma se normaliza; un fragmento de severidad no es válido" {
  run bash "$SCAN" --path "$INFRA" --severity "CRITICAL, HIGH"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["summary"]["blocking"]')" = "3" ]
  run bash "$SCAN" --path "$INFRA" --severity IGH
  [ "$status" -eq 2 ]
  [[ "$output" == *"Severidad inválida: 'IGH'"* ]]
  [ "$(wc -l < "$TRIVY_LOG")" -eq 1 ]
}

@test "g8: --skip-update en modo imagen pasa --skip-db-update, nunca --skip-check-update" {
  run bash "$SCAN" --image app:1 --skip-update
  grep -q -- '--skip-db-update' "$TRIVY_LOG"
  run grep -q -- '--skip-check-update' "$TRIVY_LOG"
  [ "$status" -ne 0 ]
}

@test "g8: fallback docker fija un ignorefile vacío (/dev/null) en config y en imagen" {
  docker_stub
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  grep -A1 -x -- '--ignorefile' "$DOCKER_ARGS" | grep -qx '/dev/null'
  : > "$DOCKER_ARGS"
  run bash "$SCAN" --image app:1
  [ "$status" -eq 1 ]
  grep -A1 -x -- '--ignorefile' "$DOCKER_ARGS" | grep -qx '/dev/null'
  grep -qx 'image' "$DOCKER_ARGS"
}

@test "g8: detecta bicep, Dockerfile con sufijo y compose.yml; ningún tipo si no hay IaC" {
  mkdir -p "$WORK/mix"
  printf 'param x string\n' > "$WORK/mix/main.bicep"
  printf 'FROM alpine\n' > "$WORK/mix/Dockerfile.prod"
  printf 'services: {}\n' > "$WORK/mix/compose.yml"
  run bash "$SCAN" --path "$WORK/mix"
  [[ "$output" == *"Tipos detectados: bicep dockerfile docker-compose"* ]]
  mkdir -p "$WORK/vacio"
  printf 'hola\n' > "$WORK/vacio/README.md"
  run bash "$SCAN" --path "$WORK/vacio"
  [[ "$output" == *"Tipos detectados: ninguno"* ]]
}

@test "g8: la detección llega a 5 niveles de profundidad y no a 6" {
  mkdir -p "$WORK/p5/a/b/c/d" "$WORK/p6/a/b/c/d/e"
  printf 'x\n' > "$WORK/p5/a/b/c/d/main.tf"
  printf 'x\n' > "$WORK/p6/a/b/c/d/e/main.tf"
  run bash "$SCAN" --path "$WORK/p5"
  [[ "$output" == *"Tipos detectados: terraform"* ]]
  run bash "$SCAN" --path "$WORK/p6"
  [[ "$output" == *"Tipos detectados: ninguno"* ]]
}

@test "g8: un JSON cuya raíz no es un objeto o con Results que no es lista se rechaza con su motivo (exit 2)" {
  TRIVY_RAW='[]' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"la raíz del JSON no es un objeto"* ]]
  TRIVY_RAW='{"Results":{"a":1}}' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Results no es una lista"* ]]
  TRIVY_RAW='no es json' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"salida JSON de Trivy inválida"* ]]
}

@test "g8: los comentarios del ignorefile no cuentan como supresión ni como supresión sin uso" {
  printf '# nota de la revisora\nAVD-AWS-0089\n' > "$INFRA/.trivyignore"
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["summary"]["unused_ignores"]')" = "[]" ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed"]')" = "1" ]
  [[ "$output" != *"supresiones sin hallazgo"* ]]
}

@test "g8: la severidad en minúsculas del JSON de trivy bloquea igual" {
  printf '{"Results":[{"Target":"main.tf","Misconfigurations":[{"ID":"X1","AVDID":"AVD-X-1","Title":"t","Severity":"high","Status":"FAIL"}]}]}' > "$WORK/low.json"
  TRIVY_JSON="$WORK/low.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["findings"][0]["severity"]')" = "HIGH" ]
}

@test "g8: un hallazgo informativo suprimido cuenta solo como suprimido, y solo CRITICAL avisa" {
  printf '{"Results":[{"Target":"main.tf","Misconfigurations":[%s,%s]}]}' \
    "$(mis AVD-AWS-0086 AVD-AWS-0086 'Block public acls' MEDIUM)" "$(mis DS002 AVD-DS-0002 'Root user' HIGH)" > "$WORK/two.json"
  printf 'AVD-AWS-0086\nDS002\n' > "$INFRA/.trivyignore"
  TRIVY_JSON="$WORK/two.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 0 ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed"]')" = "2" ]
  [ "$(jget "$(report)" 'd["summary"]["informative"]')" = "0" ]
  [ "$(jget "$(report)" 'd["summary"]["suppressed_critical"]')" = "0" ]
  [[ "$output" != *"CRITICAL suprimidos"* ]]
}

@test "g8: salida vacía de trivy se informa como 'no produjo salida JSON', no como JSON inválido" {
  TRIVY_RAW='' run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Trivy no produjo salida JSON"* ]]
  [[ "$output" != *"JSON inválido o ilegible"* ]]
}

@test "g8: sin IaC pero con hallazgos informativos no se declara NO_IAC: el veredicto final es PASS" {
  mkdir -p "$WORK/solo-md"
  printf 'hola\n' > "$WORK/solo-md/README.md"
  printf '{"Results":[{"Target":"x","Misconfigurations":[%s]}]}' "$(mis AVD-AWS-0086 AVD-AWS-0086 'Block public acls' MEDIUM)" > "$WORK/info.json"
  TRIVY_JSON="$WORK/info.json" run bash "$SCAN" --path "$WORK/solo-md"
  [ "$status" -eq 0 ]
  [ "$(jget "$(report)" 'd["status"]')" = "PASS" ]
  [[ "$output" == *"PASS — sin hallazgos"* ]]
  [[ "$output" != *"NO_IAC — no se detectó IaC"* ]]
}

@test "g8: el veredicto NO_IAC solo aparece sin --image; con imagen limpia el veredicto final es PASS" {
  mkdir -p "$WORK/solo-md"
  printf 'hola\n' > "$WORK/solo-md/README.md"
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$WORK/solo-md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"NO_IAC — no se detectó IaC en $WORK/solo-md"* ]]
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$WORK/solo-md" --image app:1
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS — sin hallazgos"* ]]
  [[ "$output" != *"NO_IAC — no se detectó IaC"* ]]
}

# ── SE-376 S03 g8 (2a tanda): supervivientes de la mutación ──────────────────────────────────

@test "g8: el texto del escaneo ordena CRITICAL, HIGH, MEDIUM, LOW por gravedad, no por orden de trivy" {
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  local sev
  sev="$(printf '%s\n' "$output" | grep -oE '^ *\[(BLOQUEA|INFO)\] +[A-Z]+' | awk '{print $NF}' | tr '\n' ' ')"
  [ "$sev" = "CRITICAL HIGH HIGH MEDIUM LOW " ] || { echo "orden: $sev"; return 1; }
}

@test "g8: summary.informative cuenta MEDIUM y LOW no suprimidos, no los bloqueantes" {
  run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  [ "$(jget "$(report)" 'd["summary"]["informative"]')" = "2" ]
  [ "$(jget "$(report)" 'd["summary"]["blocking"]')" = "3" ]
  [[ "$output" == *"Bloqueantes: 3"*"Informativos: 2"* ]]
}

@test "g8: la línea 'Resultado config' dice FAIL con hallazgos y PASS sin ellos, nunca NO_IAC" {
  run bash "$SCAN" --path "$INFRA"
  [[ "$output" == *"Resultado config: FAIL"* ]]
  [[ "$output" != *"NO_IAC"* ]]
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" run bash "$SCAN" --path "$INFRA"
  [[ "$output" == *"Resultado config: PASS"* ]]
  [[ "$output" != *"NO_IAC"* ]]
}

@test "g8: el report final conserva los caracteres no ASCII del título (UTF-8, no \\u escapes)" {
  printf '{"Results":[{"Target":"main.tf","Misconfigurations":[%s]}]}' \
    "$(mis AVD-X-1 AVD-X-1 'Política pública ñandú' HIGH)" > "$WORK/utf.json"
  TRIVY_JSON="$WORK/utf.json" run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 1 ]
  grep -q 'Política pública ñandú' "$(report)"
  ! grep -q '\\u00' "$(report)"
}

@test "g8: trivy que escribe JSON limpio pero sale con código distinto de 0 no se da por PASS" {
  printf '{"Results":[]}' > "$WORK/clean.json"
  TRIVY_JSON="$WORK/clean.json" TRIVY_EXIT=3 run bash "$SCAN" --path "$INFRA"
  [ "$status" -eq 2 ]
  [[ "$output" != *"Resultado config: PASS"* ]]
}
