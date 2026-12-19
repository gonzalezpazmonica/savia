#!/usr/bin/env bats
# test-cs-veredicto-fusion.bats
#
# A1: validación del veredicto tripartito (disposition + proof_gaps).
# A2: fusión sin pérdida de hallazgos del tribunal por clave de instancia.
# Idea adaptada de openai/codex-security (Apache-2.0); reimplementada aquí.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
VALIDATE="$REPO_ROOT/scripts/security-disposition-validate.py"
MERGE="$REPO_ROOT/scripts/court-findings-merge.py"

setup() {
  TMP="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMP"
}

# ── A1: positivos ────────────────────────────────────────────────────────────

@test "A1: informe con confirmed, needs_review y not_actionable válidos pasa" {
  cat > "$TMP/ok.json" <<'EOF'
{"findings":[
 {"id":"SEC-001","file":"a.sh","line":10,"severity":"high","confidence":"high",
  "disposition":"confirmed","proof_gaps":[],
  "path":{"source":"a.sh:5","control":"a.sh:8","sink":"a.sh:10"}},
 {"id":"SEC-002","file":"b.sh","line":3,"severity":"medium","confidence":"low",
  "disposition":"needs_review","proof_gaps":["no consta si el valor llega sin sanear desde la API"]},
 {"id":"SEC-003","file":"c.sh","line":7,"severity":"low","confidence":"medium",
  "disposition":"not_actionable","counter_evidence":"c.sh:6 valida con allowlist antes del sumidero"}
]}
EOF
  run python3 "$VALIDATE" "$TMP/ok.json"
  [ "$status" -eq 0 ]
}

@test "A1: informe antiguo sin campos nuevos pasa con aviso" {
  cat > "$TMP/old.json" <<'EOF'
{"findings":[{"id":"SEC-001","file":"a.sh","line":1,"severity":"high","confidence":"high"}]}
EOF
  run python3 "$VALIDATE" "$TMP/old.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"aviso"* ]]
}

@test "A1: acepta YAML además de JSON" {
  cat > "$TMP/ok.yaml" <<'EOF'
findings:
  - id: SEC-002
    file: b.sh
    line: 3
    severity: medium
    confidence: low
    disposition: needs_review
    proof_gaps:
      - "falta saber si el cliente controla el parámetro"
EOF
  run python3 "$VALIDATE" "$TMP/ok.yaml"
  [ "$status" -eq 0 ]
}

# ── A1: negativos ────────────────────────────────────────────────────────────

@test "A1: needs_review con proof_gaps vacío falla" {
  echo '{"findings":[{"id":"S1","disposition":"needs_review","proof_gaps":[]}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"proof_gaps"* ]]
}

@test "A1: needs_review con proof_gaps solo en blanco falla" {
  echo '{"findings":[{"id":"S1","disposition":"needs_review","proof_gaps":["  "]}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: needs_review sin el campo proof_gaps falla" {
  echo '{"findings":[{"id":"S1","disposition":"needs_review"}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: confirmed sin ruta fichero:línea falla" {
  echo '{"findings":[{"id":"S1","disposition":"confirmed"}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"fichero:línea"* ]]
}

@test "A1: confirmed con ruta sin número de línea falla" {
  echo '{"findings":[{"id":"S1","disposition":"confirmed","path":{"source":"a.sh","control":"a.sh:8","sink":"a.sh:10"}}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: confirmed con ruta incompleta (sin sumidero) falla" {
  echo '{"findings":[{"id":"S1","disposition":"confirmed","path":{"source":"a.sh:1","control":"a.sh:8"}}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: not_actionable sin contraprueba falla" {
  echo '{"findings":[{"id":"S1","disposition":"not_actionable"}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"counter_evidence"* ]]
}

@test "A1: not_actionable ausente del informe falla (--expect-ids)" {
  echo '{"findings":[{"id":"S1","disposition":"needs_review","proof_gaps":["x concreto"]}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json" --expect-ids S1,S2
  [ "$status" -ne 0 ]
  [[ "$output" == *"S2"* ]]
}

@test "A1: summary.not_actionable no coincide con los hallazgos falla" {
  cat > "$TMP/r.json" <<'EOF'
{"findings":[{"id":"S1","disposition":"not_actionable","counter_evidence":"a.sh:2 control efectivo"}],
 "summary":{"not_actionable":2}}
EOF
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: disposition fuera del conjunto falla" {
  echo '{"findings":[{"id":"S1","disposition":"maybe"}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"maybe"* ]]
}

@test "A1: informe mixto (unos con disposition y otros sin) falla" {
  echo '{"findings":[{"id":"S1","disposition":"needs_review","proof_gaps":["dato concreto"]},{"id":"S2"}]}' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

@test "A1: entrada ilegible falla" {
  echo 'no es json {' > "$TMP/r.json"
  run python3 "$VALIDATE" "$TMP/r.json"
  [ "$status" -ne 0 ]
}

# ── A2: positivos ────────────────────────────────────────────────────────────

mk_dup() {
  cat > "$TMP/dup.json" <<'EOF'
{"findings":[
 {"id":"SEC-001","judge":"security-judge","family":"injection","file":"a.sh","line":10,
  "severity":"medium","confidence":"high","source":"argv","control":"none","sink":"eval"},
 {"id":"AUD-007","judge":"security-auditor","family":"injection","file":"a.sh","line":10,
  "severity":"high","confidence":"medium","source":"argv","control":"none","sink":"eval"}
]}
EOF
}

@test "A2: mismo fichero, línea, familia y sumidero de dos jueces: un hallazgo con ambos ids y gravedad máxima" {
  mk_dup
  run python3 "$MERGE" "$TMP/dup.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import sys, json
d = json.load(sys.stdin)
f = d["findings"]
assert len(f) == 1, f
assert sorted(f[0]["ids"]) == ["AUD-007", "SEC-001"], f
assert f[0]["severity"] == "high", f
assert f[0]["confidence"] == "medium", f
assert sorted(f[0]["judges"]) == ["security-auditor", "security-judge"], f
assert f[0]["locations"] == ["a.sh:10"], f
'
}

@test "A2: entrada sin duplicados sale idéntica" {
  cat > "$TMP/uniq.json" <<'EOF'
{"findings":[
 {"id":"SEC-001","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","sink":"eval"},
 {"id":"SEC-002","family":"auth","file":"b.sh","line":4,"severity":"high","confidence":"low","sink":"x"}
]}
EOF
  run python3 "$MERGE" "$TMP/uniq.json"
  [ "$status" -eq 0 ]
  python3 - "$TMP/uniq.json" "$output" <<'EOF'
import sys, json
assert json.load(open(sys.argv[1])) == json.loads(sys.argv[2])
EOF
}

@test "A2: con la fusión desactivada la salida es idéntica a la entrada" {
  mk_dup
  COURT_FINDINGS_MERGE=off run python3 "$MERGE" "$TMP/dup.json"
  [ "$status" -eq 0 ]
  python3 - "$TMP/dup.json" "$output" <<'EOF'
import sys, json
assert json.load(open(sys.argv[1])) == json.loads(sys.argv[2])
EOF
}

@test "A2: acepta una lista JSON desnuda" {
  mk_dup
  python3 -c 'import json;print(json.dumps(json.load(open("'"$TMP"'/dup.json"))["findings"]))' > "$TMP/list.json"
  run python3 "$MERGE" "$TMP/list.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; d=json.load(sys.stdin); assert isinstance(d,list) and len(d)==1, d'
}

# ── A2: negativos ────────────────────────────────────────────────────────────

@test "A2: misma familia en a.sh:10 y b.sh:10 no se fusionan" {
  cat > "$TMP/f.json" <<'EOF'
{"findings":[
 {"id":"S1","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","sink":"eval"},
 {"id":"S2","family":"injection","file":"b.sh","line":10,"severity":"low","confidence":"high","sink":"eval"}
]}
EOF
  run python3 "$MERGE" "$TMP/f.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; assert len(json.load(sys.stdin)["findings"])==2'
}

@test "A2: misma ubicación con sumidero distinto no se fusionan" {
  cat > "$TMP/s.json" <<'EOF'
{"findings":[
 {"id":"S1","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","sink":"eval"},
 {"id":"S2","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","sink":"curl"}
]}
EOF
  run python3 "$MERGE" "$TMP/s.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; assert len(json.load(sys.stdin)["findings"])==2'
}

@test "A2: misma ubicación con fuente o control distintos no se fusionan" {
  cat > "$TMP/c.json" <<'EOF'
{"findings":[
 {"id":"S1","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","source":"argv","control":"none","sink":"eval"},
 {"id":"S2","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","source":"env","control":"none","sink":"eval"},
 {"id":"S3","family":"injection","file":"a.sh","line":10,"severity":"low","confidence":"high","source":"argv","control":"allowlist","sink":"eval"}
]}
EOF
  run python3 "$MERGE" "$TMP/c.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; assert len(json.load(sys.stdin)["findings"])==3'
}

@test "A2: fusionar gravedad alta y baja nunca da baja (en cualquier orden)" {
  for pair in "low high" "high low"; do
    set -- $pair
    cat > "$TMP/o.json" <<EOF
{"findings":[
 {"id":"S1","family":"auth","file":"a.sh","line":1,"severity":"$1","confidence":"high","sink":"x"},
 {"id":"S2","family":"auth","file":"a.sh","line":1,"severity":"$2","confidence":"high","sink":"x"}
]}
EOF
    run python3 "$MERGE" "$TMP/o.json"
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c 'import sys,json; f=json.load(sys.stdin)["findings"]; assert len(f)==1 and f[0]["severity"]=="high", f'
  done
}

@test "A2: confianza numérica fusiona a la menor" {
  cat > "$TMP/n.json" <<'EOF'
{"findings":[
 {"id":"S1","family":"auth","file":"a.sh","line":1,"severity":"high","confidence":0.9,"sink":"x"},
 {"id":"S2","family":"auth","file":"a.sh","line":1,"severity":"high","confidence":0.4,"sink":"x"}
]}
EOF
  run python3 "$MERGE" "$TMP/n.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; f=json.load(sys.stdin)["findings"]; assert f[0]["confidence"]==0.4, f'
}

@test "A2: fusiona tres y conserva todos los ids sin repetir" {
  cat > "$TMP/t.json" <<'EOF'
{"findings":[
 {"id":"S1","judge":"j1","family":"auth","file":"./a.sh","line":1,"severity":"low","confidence":"high","sink":"x"},
 {"id":"S2","judge":"j2","family":"auth","file":"a.sh","line":1,"severity":"critical","confidence":"high","sink":"x"},
 {"id":"S1","judge":"j3","family":"auth","file":"a.sh","line":1,"severity":"medium","confidence":"low","sink":"x"}
]}
EOF
  run python3 "$MERGE" "$TMP/t.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import sys,json
f=json.load(sys.stdin)["findings"]
assert len(f)==1, f
assert f[0]["ids"]==["S1","S2"], f
assert f[0]["severity"]=="critical" and f[0]["confidence"]=="low", f
'
}

@test "A2: entrada vacía informa error, no sale en silencio" {
  : > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
  [[ "$output" == *"error"* ]]
}

@test "A2: objeto sin findings informa error" {
  echo '{}' > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
}

@test "A2: hallazgo con campos ausentes informa la entrada rota" {
  echo '{"findings":[{"id":"S1","family":"auth","file":"a.sh"}]}' > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
  [[ "$output" == *"line"* ]]
}

@test "A2: gravedad desconocida informa error y no fusiona" {
  echo '{"findings":[{"id":"S1","family":"auth","file":"a.sh","line":1,"severity":"enorme","confidence":"high"}]}' > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
}

@test "A2: confianza de tipos mezclados en un mismo grupo informa error" {
  cat > "$TMP/m.json" <<'EOF'
{"findings":[
 {"id":"S1","family":"auth","file":"a.sh","line":1,"severity":"high","confidence":"high","sink":"x"},
 {"id":"S2","family":"auth","file":"a.sh","line":1,"severity":"high","confidence":0.5,"sink":"x"}
]}
EOF
  run python3 "$MERGE" "$TMP/m.json"
  [ "$status" -eq 3 ]
}

@test "A2: JSON ilegible informa error" {
  echo '{rota' > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
}

# ── Revisión r1: formato real de los jueces ──────────────────

@test "A2 r1: hallazgo con el formato literal de security-judge (YAML, category, sin family ni confidence) se acepta" {
  cat > "$TMP/sec.yaml" <<'EOF'
judge: "security-judge"
reviewed_at: "2026-12-02T10:00:00Z"
files_reviewed: ["a.sh"]
verdict: "fail"
findings:
  - id: "SEC-001"
    file: "a.sh"
    line: 10
    severity: "high"
    category: "injection"
    description: "entrada sin sanear"
    suggestion: "validar"
    auto_fixable: false
    owasp_ref: "A03:2021"
summary:
  total_findings: 1
EOF
  run python3 "$MERGE" "$TMP/sec.yaml"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SEC-001"* ]]
}

@test "A2 r1: category de dos jueces distintos fusiona como familia común y conserva judges" {
  cat > "$TMP/sec.yaml" <<'EOF'
judge: "security-judge"
findings:
  - id: "SEC-001"
    file: "a.sh"
    line: 10
    severity: "medium"
    category: "injection"
EOF
  cat > "$TMP/cor.yaml" <<'EOF'
judge: "correctness-judge"
findings:
  - id: "COR-004"
    file: "./a.sh"
    line: 10
    severity: "high"
    category: "injection"
EOF
  run python3 "$MERGE" "$TMP/sec.yaml" "$TMP/cor.yaml"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
f=d["findings"]
assert len(f)==1, f
assert f[0]["ids"]==["SEC-001","COR-004"], f
assert f[0]["judges"]==["security-judge","correctness-judge"], f
assert f[0]["severity"]=="high", f
assert "confidence" not in f[0], f
'
}

@test "A2 r1: category distinta en la misma ubicación no fusiona" {
  cat > "$TMP/x.json" <<'EOF'
{"findings":[
 {"id":"S1","file":"a.sh","line":1,"severity":"high","category":"injection"},
 {"id":"S2","file":"a.sh","line":1,"severity":"high","category":"crypto"}
]}
EOF
  run python3 "$MERGE" "$TMP/x.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import json,sys; assert len(json.load(sys.stdin)["findings"])==2'
}

@test "A2 r1: sin family ni category sigue siendo entrada rota" {
  echo '{"findings":[{"id":"S1","file":"a.sh","line":1,"severity":"high"}]}' > "$TMP/x.json"
  run python3 "$MERGE" "$TMP/x.json"
  [ "$status" -eq 3 ]
}

@test "A2 r1: confianza declarada se sigue fusionando a la menor aunque otro hallazgo no la declare" {
  cat > "$TMP/x.json" <<'EOF'
{"findings":[
 {"id":"S1","category":"auth","file":"a.sh","line":1,"severity":"high","confidence":"high"},
 {"id":"S2","category":"auth","file":"a.sh","line":1,"severity":"high"},
 {"id":"S3","category":"auth","file":"a.sh","line":1,"severity":"low","confidence":"low"}
]}
EOF
  run python3 "$MERGE" "$TMP/x.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"]
assert len(f)==1 and f[0]["confidence"]=="low", f'
}

# ── Revisión r1: A1 fichero:línea anclado ────────────────────

@test "A1 r1: path.sink con texto libre que contiene x:1 NO cuenta como fichero:línea" {
  cat > "$TMP/bad.json" <<'EOF'
{"findings":[
 {"id":"SEC-001","file":"a.sh","line":10,"severity":"high","disposition":"confirmed",
  "path":{"source":"a.sh:5","control":"a.sh:8","sink":"ver http://host:80 quizá"}}
]}
EOF
  run python3 "$VALIDATE" "$TMP/bad.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"path.sink"* ]]
}

@test "A1 r1: rutas con directorios y guiones siguen valiendo como fichero:línea" {
  cat > "$TMP/ok.json" <<'EOF'
{"findings":[
 {"id":"SEC-001","file":"a.sh","line":10,"severity":"high","disposition":"confirmed",
  "path":{"source":"src/api/v1-x/a.py:5","control":"./b_c.sh:8","sink":"a.sh:10"}}
]}
EOF
  run python3 "$VALIDATE" "$TMP/ok.json"
  [ "$status" -eq 0 ]
}

# ── Revisión r1: conexión del validador y del formato en el orquestador ──

@test "A2 r1: court-orchestrator invoca el validador A1 y describe el formato de entrada de la fusión" {
  f="$REPO_ROOT/.claude/agents/court-orchestrator.md"
  grep -q "security-disposition-validate.py" "$f"
  grep -q "category" "$f"
}

@test "r1: el fragmento de CHANGELOG no dice que los agentes van aparte" {
  ! grep -q "parche aparte" "$REPO_ROOT/CHANGELOG.d/cs-veredicto-fusion.md"
}

# ── Atribución ───────────────────────────────────────────────

@test "los scripts citan el origen openai/codex-security Apache-2.0" {
  grep -q "openai/codex-security" "$VALIDATE"
  grep -q "Apache-2.0" "$VALIDATE"
  grep -q "openai/codex-security" "$MERGE"
  grep -q "Apache-2.0" "$MERGE"
}

# ── Revisión r1 (segunda ronda): veredicto y prueba no se pierden en la fusión ──

mk_disp_reports() {
  cat > "$TMP/sec1.json" <<'EOT'
{"judge":"security-judge","findings":[
 {"id":"SEC-001","category":"injection","file":"a.sh","line":10,"severity":"low",
  "disposition":"not_actionable","counter_evidence":"a.sh:9 valida con allowlist"}]}
EOT
  cat > "$TMP/aud1.json" <<'EOT'
{"judge":"security-auditor","findings":[
 {"id":"AUD-001","category":"injection","file":"a.sh","line":10,"severity":"high",
  "disposition":"confirmed","path":{"source":"a.sh:5","control":"a.sh:8","sink":"a.sh:10"}}]}
EOT
}

@test "A2 r2 P2-A: confirmed gana a not_actionable aunque no vaya primero y conserva su ruta" {
  mk_disp_reports
  run python3 "$MERGE" "$TMP/sec1.json" "$TMP/aud1.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)["findings"]
assert len(d)==1, d
f=d[0]
assert f["disposition"]=="confirmed", f
assert f["path"]["sink"]=="a.sh:10", f
'
}

@test "A2 r2 P2-A: el resultado no depende del orden de los informes" {
  mk_disp_reports
  run python3 "$MERGE" "$TMP/aud1.json" "$TMP/sec1.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["disposition"]=="confirmed", f
assert f["path"]["source"]=="a.sh:5", f
'
}

@test "A2 r2 P2-A: needs_review gana a not_actionable y se unen los proof_gaps" {
  cat > "$TMP/x.json" <<'EOT'
{"findings":[
 {"id":"S1","category":"auth","file":"a.sh","line":1,"severity":"medium","disposition":"not_actionable","counter_evidence":"a.sh:0 control"},
 {"id":"S2","category":"auth","file":"a.sh","line":1,"severity":"medium","disposition":"needs_review","proof_gaps":["falta saber A"]},
 {"id":"S3","category":"auth","file":"a.sh","line":1,"severity":"medium","disposition":"needs_review","proof_gaps":["falta saber B"]}
]}
EOT
  run python3 "$MERGE" "$TMP/x.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["disposition"]=="needs_review", f
assert f["proof_gaps"]==["falta saber A","falta saber B"], f
'
}

@test "A2 r2 P2-A: merged_from conserva la prueba y la descripción de cada id" {
  mk_disp_reports
  run python3 "$MERGE" "$TMP/sec1.json" "$TMP/aud1.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
m={e["id"]:e for e in f["merged_from"]}
assert set(m)=={"SEC-001","AUD-001"}, m
assert m["SEC-001"]["counter_evidence"]=="a.sh:9 valida con allowlist", m
assert m["AUD-001"]["path"]["sink"]=="a.sh:10", m
'
}

# ── P2-B: familia común entre jueces ──

@test "A2 r2 P2-B: categorías equivalentes de jueces distintos (validation / edge-case) se fusionan" {
  cat > "$TMP/s.json" <<'EOT'
{"judge":"security-judge","findings":[{"id":"SEC-1","category":"validation","file":"a.sh","line":4,"severity":"medium"}]}
EOT
  cat > "$TMP/c.json" <<'EOT'
{"judge":"correctness-judge","findings":[{"id":"COR-1","category":"edge-case","file":"a.sh","line":4,"severity":"high"}]}
EOT
  run python3 "$MERGE" "$TMP/s.json" "$TMP/c.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)["findings"]
assert len(d)==1, d
assert d[0]["ids"]==["SEC-1","COR-1"], d
assert d[0]["severity"]=="high", d
'
}

@test "A2 r2 P2-B: categorías sin equivalencia declarada no se fusionan (injection vs logic-error)" {
  cat > "$TMP/s.json" <<'EOT'
{"judge":"security-judge","findings":[{"id":"SEC-1","category":"injection","file":"a.sh","line":4,"severity":"medium"}]}
EOT
  cat > "$TMP/c.json" <<'EOT'
{"judge":"correctness-judge","findings":[{"id":"COR-1","category":"logic-error","file":"a.sh","line":4,"severity":"high"}]}
EOT
  run python3 "$MERGE" "$TMP/s.json" "$TMP/c.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
assert len(json.load(sys.stdin)["findings"])==2
'
}

# ── P2-C: line null no detiene el tribunal ──

@test "A2 r2 P2-C: un hallazgo con line null sale intacto con aviso y sin abortar" {
  cat > "$TMP/n.json" <<'EOT'
{"judge":"spec-judge","findings":[
 {"id":"SPEC-1","category":"missing-criteria","file":"spec.md","line":null,"severity":"medium"},
 {"id":"SPEC-2","category":"missing-criteria","file":"spec.md","line":null,"severity":"low"}]}
EOT
  run python3 "$MERGE" "$TMP/n.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"aviso"* ]]
  [[ "$output" == *"SPEC-1"* ]]
  [[ "$output" == *"SPEC-2"* ]]
}

@test "A2 r2 P2-C: la clave line ausente sigue siendo entrada rota" {
  echo '{"findings":[{"id":"S1","family":"auth","file":"a.sh","severity":"low"}]}' > "$TMP/e.json"
  run python3 "$MERGE" "$TMP/e.json"
  [ "$status" -eq 3 ]
}

# ── P2-D: exit 2 para lectura ──

@test "A1 r2 P2-D: un fichero inexistente devuelve 2 (uso/lectura), no 1 (veredicto inválido)" {
  run python3 "$VALIDATE" "$TMP/no-existe.json"
  [ "$status" -eq 2 ]
}

# ── P2-E: fusión desactivada con varios informes ──

@test "A2 r2 P2-E: COURT_FINDINGS_MERGE=off con varios informes produce un único JSON válido sin fusionar" {
  mk_disp_reports
  COURT_FINDINGS_MERGE=off run python3 "$MERGE" "$TMP/sec1.json" "$TMP/aud1.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)["findings"]
assert [f["id"] for f in d]==["SEC-001","AUD-001"], d
'
}

@test "A2 r2 P2-E: COURT_FINDINGS_MERGE=off con un informe lo devuelve sin tocar" {
  mk_disp_reports
  COURT_FINDINGS_MERGE=off run python3 "$MERGE" "$TMP/sec1.json"
  [ "$status" -eq 0 ]
  [ "$output" == "$(cat "$TMP/sec1.json")" ]
}

# ── r1 tercera pasada: P2-1 atribución y veto de seguridad, P2-3 proof_gaps ──

mk_sec_cor() {
  cat > "$TMP/c.json" <<'EOT'
{"judge":"correctness-judge","findings":[{"id":"COR-001","category":"edge-case","file":"a.py","line":10,"severity":"medium","description":"empty list not handled","auto_fixable":true}]}
EOT
  cat > "$TMP/s.json" <<'EOT'
{"judge":"security-judge","findings":[{"id":"SEC-001","category":"validation","file":"a.py","line":10,"severity":"high","owasp_ref":"A03:2021","description":"input not validated","auto_fixable":false}]}
EOT
}

@test "A2 r3 P2-1: la gravedad alta de security manda en los campos principales, en los dos órdenes" {
  mk_sec_cor
  for order in "$TMP/c.json $TMP/s.json" "$TMP/s.json $TMP/c.json"; do
    run python3 "$MERGE" $order
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["id"]=="SEC-001", f
assert f["judge"]=="security-judge", f
assert f["category"]=="validation", f
assert f["owasp_ref"]=="A03:2021", f
assert f["severity"]=="high", f
'
  done
}

@test "A2 r3 P2-1: merged_from conserva juez, gravedad, categoría, owasp_ref y auto_fixable de cada id" {
  mk_sec_cor
  run python3 "$MERGE" "$TMP/c.json" "$TMP/s.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
m={e["id"]:e for e in f["merged_from"]}
assert m["SEC-001"]["judge"]=="security-judge" and m["SEC-001"]["severity"]=="high", m
assert m["SEC-001"]["owasp_ref"]=="A03:2021" and m["SEC-001"]["category"]=="validation", m
assert m["SEC-001"]["auto_fixable"] is False, m
assert m["COR-001"]["judge"]=="correctness-judge" and m["COR-001"]["severity"]=="medium", m
assert m["COR-001"]["auto_fixable"] is True, m
'
}

@test "A2 r3 P2-1: con gravedad empatada gana security en los campos principales, en los dos órdenes" {
  mk_sec_cor
  sed -i 's/"medium"/"high"/' "$TMP/c.json"
  for order in "$TMP/c.json $TMP/s.json" "$TMP/s.json $TMP/c.json"; do
    run python3 "$MERGE" $order
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["judge"]=="security-judge" and f["id"]=="SEC-001", f
'
  done
}

@test "A2 r3 P2-1: si correctness dice high y security medium, el veto es distinguible por merged_from" {
  mk_sec_cor
  sed -i 's/"medium"/"high"/; ' "$TMP/c.json"
  sed -i 's/"high"/"medium"/' "$TMP/s.json"
  run python3 "$MERGE" "$TMP/s.json" "$TMP/c.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["judge"]=="correctness-judge", f
sec=[e for e in f["merged_from"] if e["judge"]=="security-judge"]
assert len(sec)==1 and sec[0]["severity"]=="medium", f
'
}

@test "A2 r3 P2-1: court-orchestrator evalúa el veto sobre merged_from con judge security-judge" {
  grep -q 'merged_from.*security-judge' "$BATS_TEST_DIRNAME/../.claude/agents/court-orchestrator.md"
}

@test "A2 r3 P2-3: un confirmed fusionado no hereda proof_gaps arriba (quedan en merged_from)" {
  cat > "$TMP/a.json" <<'EOT'
{"judge":"security-judge","findings":[{"id":"SEC-1","category":"injection","file":"a.sh","line":4,"severity":"high","disposition":"confirmed"}]}
EOT
  cat > "$TMP/b.json" <<'EOT'
{"judge":"security-auditor","findings":[{"id":"AUD-1","category":"injection","file":"a.sh","line":4,"severity":"high","disposition":"needs_review","proof_gaps":["falta la entrada real"]}]}
EOT
  for order in "$TMP/a.json $TMP/b.json" "$TMP/b.json $TMP/a.json"; do
    run python3 "$MERGE" $order
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c '
import json,sys
f=json.load(sys.stdin)["findings"][0]
assert f["disposition"]=="confirmed", f
assert "proof_gaps" not in f, f
m={e["id"]:e for e in f["merged_from"]}
assert m["AUD-1"]["proof_gaps"]==["falta la entrada real"], m
'
  done
}

@test "HOLD1779 P1: path.source/control distintos (formato de los jueces) no se fusionan" {
  for campo in source control sink; do
    cat > "$TMP/p.json" <<EOF2
{"findings":[
 {"id":"S1","category":"injection","file":"a.sh","line":10,"severity":"high","disposition":"confirmed",
  "path":{"source":"a.sh:1","control":"a.sh:8","sink":"a.sh:10"}},
 {"id":"S2","category":"injection","file":"a.sh","line":10,"severity":"high","disposition":"confirmed",
  "path":{"source":"a.sh:1","control":"a.sh:8","sink":"a.sh:10","$campo":"b.sh:2"}}
]}
EOF2
    run python3 "$MERGE" "$TMP/p.json"
    [ "$status" -eq 0 ]
    echo "$output" | python3 -c 'import sys,json; f=json.load(sys.stdin)["findings"]; assert len(f)==2, f'
  done
}

@test "HOLD1779 P1: path idéntico sí se fusiona" {
  cat > "$TMP/p.json" <<'EOF2'
{"findings":[
 {"id":"S1","category":"injection","file":"a.sh","line":10,"severity":"high","path":{"source":"a.sh:1","control":"a.sh:8","sink":"a.sh:10"}},
 {"id":"S2","category":"injection","file":"a.sh","line":10,"severity":"low","path":{"source":"a.sh:1","control":"a.sh:8","sink":"a.sh:10"}}
]}
EOF2
  run python3 "$MERGE" "$TMP/p.json"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import sys,json; f=json.load(sys.stdin)["findings"]; assert len(f)==1, f'
}

@test "HOLD1779 P2: campos de tipo inválido dan error estructurado y exit 3, sin traceback" {
  for malo in '"severity":[]' '"severity":{}' '"confidence":[]' '"confidence":{}'; do
    base='{"id":"S1","family":"auth","file":"a.sh","line":1,"severity":"high","confidence":"high"'
    echo "{\"findings\":[$base,${malo}}]}" | sed 's/,"severity":"high"//;s/,"confidence":"high"//' > /dev/null
    case "$malo" in
      *severity*) doc="{\"findings\":[{\"id\":\"S1\",\"family\":\"auth\",\"file\":\"a.sh\",\"line\":1,$malo}]}" ;;
      *) doc="{\"findings\":[{\"id\":\"S1\",\"family\":\"auth\",\"file\":\"a.sh\",\"line\":1,\"severity\":\"high\",$malo}]}" ;;
    esac
    echo "$doc" > "$TMP/e.json"
    run python3 "$MERGE" "$TMP/e.json"
    [ "$status" -eq 3 ]
    [[ "$output" == *"error"* ]]
    [[ "$output" != *"Traceback"* ]]
  done
}
