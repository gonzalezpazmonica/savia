#!/usr/bin/env bats
# SE-560 S1 — formato, manifiesto y validador del golden set de revisoras (AC-1, AC-2 parcial, AC-7, AC-9).
# Los fixtures se generan en un directorio temporal; el conjunto real se valida al final.

VAL="scripts/reviewer-golden-validate.py"

setup() {
  D="$(mktemp -d)"
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
classes = {"schema_version": 1, "classes": ["guard-evasion", "missing-negative-case", "gate-not-fail-closed"]}
json.dump(classes, open(d + "/classes.json", "w"))
classes_sha = hashlib.sha256(open(d + "/classes.json", "rb").read()).hexdigest()
def case(i, split, exp="HOLD", cls="guard-evasion"):
    return {"schema_version": 1, "id": "GS-%04d" % i, "input": "diff --git a/x b/x\n+rm -rf \"$V\"",
            "expected": exp, "expected_severity": "P0" if exp == "HOLD" else "",
            "reasoning": "El guard no cubre la variante con comillas.", "failure_class": cls if exp == "HOLD" else None,
            "origin_pr": 100 + i, "date": "2026-12-01", "reviewer_source": "codex", "split": split}
cases = [case(1, "tuning"), case(2, "control"), case(3, "tuning", "PASS")]
body = "".join(json.dumps(c) + "\n" for c in cases)
open(d + "/cases-v0001.jsonl", "w").write(body)
man = {"schema_version": 1, "set_version": 1, "classes_sha256": classes_sha, "min_control_per_class": 1,
       "weights": {"fn_p0": 10, "fn_p1": 5, "false_alarm": 1, "confirmed_by_operator": False},
       "files": [{"file": "cases-v0001.jsonl", "sha256": hashlib.sha256(body.encode()).hexdigest()}],
       "counts": {"total": 3, "by_split": {"tuning": 2, "control": 1},
                  "by_class": {"guard-evasion": {"tuning": 1, "control": 1}}, "negatives": 1}}
json.dump(man, open(d + "/manifest.json", "w"))
PY
}
teardown() { rm -rf "$D"; }

# reescribe un caso del fichero y recalcula hash/recuentos del manifiesto para aislar la regla probada
mutate() { # $1=indice 0-based, $2=expresion python sobre c
  python3 -I - "$D" "$1" "$2" <<'PY'
import hashlib, json, sys
d, i, expr = sys.argv[1], int(sys.argv[2]), sys.argv[3]
lines = open(d + "/cases-v0001.jsonl").read().splitlines()
c = json.loads(lines[i]); exec(expr); lines[i] = json.dumps(c)
body = "\n".join(lines) + "\n"; open(d + "/cases-v0001.jsonl", "w").write(body)
m = json.load(open(d + "/manifest.json")); m["files"][0]["sha256"] = hashlib.sha256(body.encode()).hexdigest()
json.dump(m, open(d + "/manifest.json", "w"))
PY
}

@test "AC-1: conjunto válido pasa" {
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 0 ]
}

@test "AC-1: rechaza un caso sin cada campo obligatorio de D1" {
  for f in id input expected reasoning origin_pr date reviewer_source split schema_version failure_class expected_severity; do
    setup
    mutate 0 "del c['$f']"
    run python3 -I "$VAL" --dir "$D"
    [ "$status" -ne 0 ] || { echo "acepto caso sin $f"; return 1; }
    teardown
  done
}

@test "AC-1: rechaza clase de fallo fuera de la lista cerrada" {
  mutate 0 "c['failure_class']='inventada'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-1: HOLD exige severidad P0/P1 y PASS la exige vacía" {
  mutate 0 "c['expected_severity']='P2'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
  setup
  mutate 2 "c['expected_severity']='P0'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-1: manifiesto con hash que no coincide falla" {
  echo '' >> "$D/cases-v0001.jsonl"; echo '{}' >> "$D/cases-v0001.jsonl"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-1: manifiesto con recuento por clase o split incorrecto falla" {
  python3 -I - "$D" <<'PY'
import json, sys
p = sys.argv[1] + "/manifest.json"; m = json.load(open(p)); m["counts"]["by_split"]["control"] = 9; json.dump(m, open(p, "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-1: ids duplicados dentro de una versión fallan" {
  mutate 1 "c['id']='GS-0001'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-7: split ausente o inválido falla" {
  mutate 0 "c['split']='all'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-7: un caso que pasa de control a tuning entre versiones falla" {
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
lines = open(d + "/cases-v0001.jsonl").read().splitlines()
c = json.loads(lines[1]); c["split"] = "tuning"; c["correction_reason"] = "etiqueta corregida"
body = json.dumps(c) + "\n"; open(d + "/cases-v0002.jsonl", "w").write(body)
m = json.load(open(d + "/manifest.json")); m["set_version"] = 2
m["files"].append({"file": "cases-v0002.jsonl", "sha256": hashlib.sha256(body.encode()).hexdigest()})
json.dump(m, open(d + "/manifest.json", "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
  [[ "$output" == *"split"* ]]
}

@test "AC-7: corregir un caso sin razón anotada falla" {
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
c = json.loads(open(d + "/cases-v0001.jsonl").read().splitlines()[0]); c["reasoning"] = "otro motivo"
body = json.dumps(c) + "\n"; open(d + "/cases-v0002.jsonl", "w").write(body)
m = json.load(open(d + "/manifest.json")); m["set_version"] = 2
m["files"].append({"file": "cases-v0002.jsonl", "sha256": hashlib.sha256(body.encode()).hexdigest()})
json.dump(m, open(d + "/manifest.json", "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-9: correo, ruta de máquina o marca N3 en un caso o en el manifiesto falla" {
  for v in "contacto a@b.example" "ver /home/persona/x" "ver /Users/persona/x" 'ver C:\\Users\\persona' "contenido N3 del vault"; do
    setup
    mutate 0 "c['input']='$v'"
    run python3 -I "$VAL" --dir "$D"
    [ "$status" -ne 0 ] || { echo "acepto: $v"; return 1; }
    teardown
  done
  setup
  python3 -I - "$D" <<'PY'
import json, sys
p = sys.argv[1] + "/manifest.json"; m = json.load(open(p)); m["note"] = "dueña: a@b.example"; json.dump(m, open(p, "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
}

@test "AC-9: caso sintético declarado se acepta solo con synthetic true booleano" {
  mutate 0 "c['synthetic']='sí'"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
  setup
  mutate 0 "c['synthetic']=True"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 0 ]
}

@test "AC-11: el resumen declara 'sin control suficiente' para clases bajo el mínimo" {
  python3 -I - "$D" <<'PY'
import json, sys
p = sys.argv[1] + "/manifest.json"; m = json.load(open(p)); m["min_control_per_class"] = 2; json.dump(m, open(p, "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sin control suficiente"* ]]
}

@test "AC-12: el validador no escribe en el repo ni en el directorio del conjunto" {
  before="$(cd "$D" && find . -type f -exec sha256sum {} + | sort)"
  run python3 -I "$VAL" --dir "$D"
  after="$(cd "$D" && find . -type f -exec sha256sum {} + | sort)"
  [ "$before" = "$after" ]
  [ -z "$(git status --porcelain -- tests/golden scripts)" ]
}

@test "conjunto real versionado en el repo valida (sin --permitir-vacio)" {
  run python3 -I "$VAL"
  [ "$status" -eq 0 ]
}

# AC-2: cobertura del conjunto real. Imprime lo que falta y sale 1 si no la cumple.
coverage() { # $1=directorio del conjunto
  python3 -I - "$1" <<'PY'
import json, pathlib, sys
d = pathlib.Path(sys.argv[1])
latest = {}
for f in sorted(d.glob("cases-v*.jsonl")):
    for line in f.read_text().splitlines():
        if line.strip():
            c = json.loads(line); latest[c["id"]] = c
classes = json.loads((d / "classes.json").read_text())["classes"]
holds = {c["failure_class"] for c in latest.values() if c["expected"] == "HOLD"}
bad = ["clase sin caso HOLD: " + k for k in classes if k not in holds]
neg = sum(c["expected"] == "PASS" for c in latest.values())
if neg * 3 < len(latest) or not neg:
    bad.append("negativos PASS por debajo de un tercio: %d de %d" % (neg, len(latest)))
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
}

@test "AC-2: el conjunto real cubre cada clase de la lista cerrada y lleva negativos" {
  run coverage "$BATS_TEST_DIRNAME/../golden/reviewer-golden"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "AC-2 negativo: un conjunto con una clase sin caso no cuenta como cubierto" {
  run coverage "$D"
  [ "$status" -ne 0 ]
  [[ "$output" == *"clase sin caso HOLD: missing-negative-case"* ]]
}

@test "Codex P2: cero casos falla salvo con --permitir-vacio explícito" {
  : > "$D/cases-v0001.jsonl"
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
m = json.load(open(d + "/manifest.json"))
m["files"] = [{"file": "cases-v0001.jsonl", "sha256": hashlib.sha256(b"").hexdigest()}]
m["counts"] = {"total": 0, "by_split": {"tuning": 0, "control": 0}, "by_class": {}, "negatives": 0}
json.dump(m, open(d + "/manifest.json", "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
  [[ "$output" == *"AC-2"* ]]
  run python3 -I "$VAL" --dir "$D" --permitir-vacio
  [ "$status" -eq 0 ]
}

# --- correcciones de la revisión r1 ---

@test "AC-7 (r1 P1): una versión posterior que elimina un caso falla" {
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
lines = open(d + "/cases-v0001.jsonl").read().splitlines()
body = lines[0] + "\n" + lines[2] + "\n"   # v2 omite GS-0002 (control)
open(d + "/cases-v0002.jsonl", "w").write(body)
m = json.load(open(d + "/manifest.json")); m["set_version"] = 2
m["files"].append({"file": "cases-v0002.jsonl", "sha256": hashlib.sha256(body.encode()).hexdigest()})
m["counts"] = {"total": 2, "by_split": {"tuning": 2, "control": 0},
               "by_class": {"guard-evasion": {"tuning": 1, "control": 0}}, "negatives": 1}
json.dump(m, open(d + "/manifest.json", "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -ne 0 ]
  [[ "$output" == *"GS-0002"* ]]
  [[ "$output" == *"elimina"* ]]
}

@test "r1 P2: failure_class no hashable da error limpio, sin traceback" {
  mutate 0 "c['failure_class']=['guard-evasion']"
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 1 ]
  [[ "$output" == *"failure_class"* ]]
  [[ "$output" != *"Traceback"* ]]
}

@test "r1 P2: los pesos del manifiesto se validan (enteros, fn_p0 >= fn_p1 >= false_alarm)" {
  for w in '{"fn_p0": 1, "fn_p1": 5, "false_alarm": 1}' '{"fn_p0": 10, "fn_p1": 5, "false_alarm": 7}' '{"fn_p0": 10.5, "fn_p1": 5, "false_alarm": 1}' '{"fn_p0": 10, "fn_p1": 5}' '{"fn_p0": true, "fn_p1": 5, "false_alarm": 1}'; do
    setup
    python3 -I - "$D" "$w" <<'PY'
import json, sys
p = sys.argv[1] + "/manifest.json"; m = json.load(open(p)); m["weights"] = json.loads(sys.argv[2]); json.dump(m, open(p, "w"))
PY
    run python3 -I "$VAL" --dir "$D"
    [ "$status" -ne 0 ] || { echo "acepto pesos: $w"; return 1; }
    teardown
  done
}

@test "P2 #1803: classes.json pasa por el escáner de confidencialidad" {
  python3 -I - "$D" <<'PY'
import json, sys
p = sys.argv[1] + "/classes.json"; c = json.load(open(p)); c["classes"].append("fuga-ana@example.com"); json.dump(c, open(p, "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 1 ]
  [[ "$output" == *"classes.json"* ]]
}

@test "P2 #1803: classes.json queda ligado a la versión del conjunto por hash" {
  python3 -I - "$D" <<'PY'
import json, sys
p = sys.argv[1] + "/classes.json"; c = json.load(open(p)); c["classes"].append("nueva-clase"); json.dump(c, open(p, "w"))
PY
  run python3 -I "$VAL" --dir "$D"
  [ "$status" -eq 1 ]
  [[ "$output" == *"classes.json"* ]]
}
