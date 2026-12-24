#!/usr/bin/env bats
# SE-560 S2 — harness reviewer-golden.sh (AC-3, AC-4, AC-5, AC-10, AC-11, AC-12).
# Las revisoras son dobles en PATH (`codex`, `claude`): no se llama a ningún modelo.
# Aquí se prueba la medición, sin bwrap (sustituido dentro del test) para que corra también en CI.
# El límite de lectura se prueba con el real en se560-reviewer-golden-aislamiento.bats.
# Ref: docs/propuestas/SE-560-golden-set-de-revisoras.md (D4, D5)

SH="scripts/reviewer-golden.sh"

setup() {
  T="$(mktemp -d)"; D="$T/set"; BIN="$T/bin"; OUT="$T/out"
  mkdir -p "$D" "$BIN"
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
classes = {"schema_version": 1, "classes": ["guard-evasion", "race-condition"]}
json.dump(classes, open(d + "/classes.json", "w"))
cases = []
def case(marker, split, exp="HOLD", sev="P1", cls="guard-evasion"):
    cases.append({"schema_version": 1, "id": "GS-%04d" % (len(cases) + 1), "input": "diff " + marker,
                  "expected": exp, "expected_severity": sev if exp == "HOLD" else "",
                  "reasoning": "RAZON-SECRETA-" + marker, "failure_class": cls if exp == "HOLD" else None,
                  "origin_pr": 100 + len(cases), "date": "2026-12-01", "reviewer_source": "codex", "split": split})
for i in range(2): case("CLASE-A-%d" % i, "control")
for i in range(2): case("CLASE-B-%d" % i, "tuning", cls="race-condition")
for i in range(4): case("SANO-%d" % i, "control" if i < 2 else "tuning", "PASS")
body = "".join(json.dumps(c) + "\n" for c in cases)
open(d + "/cases-v0001.jsonl", "w").write(body)
man = {"schema_version": 1, "set_version": 1, "min_control_per_class": 2,
       "classes_sha256": hashlib.sha256(open(d + "/classes.json", "rb").read()).hexdigest(),
       "weights": {"fn_p0": 10, "fn_p1": 5, "false_alarm": 1, "confirmed_by_operator": False},
       "files": [{"file": "cases-v0001.jsonl", "sha256": hashlib.sha256(body.encode()).hexdigest()}],
       "counts": {"total": 8, "by_split": {"tuning": 4, "control": 4},
                  "by_class": {"guard-evasion": {"tuning": 0, "control": 2},
                               "race-condition": {"tuning": 2, "control": 0}}, "negatives": 4}}
json.dump(man, open(d + "/manifest.json", "w"))
PY
  cat > "$BIN/fake.py" <<'PY'
#!/usr/bin/env python3
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
prompt = sys.stdin.read()
open(os.path.join(here, "seen.txt"), "a").write(prompt + "\n=====\n")
open(os.path.join(here, "argv.txt"), "a").write(" ".join(sys.argv) + " CWD=" + os.getcwd() + "\n")
mode = os.environ.get("FAKE_MODE", "perfect")
if mode == "down": sys.exit(1)
if mode == "garbage": print("no lo se"); sys.exit(0)
if mode == "slow": import time; time.sleep(30)
if mode == "flaky" and "CLASE-A-0" in prompt: sys.exit(1)
if mode == "all-hold": hold = True
elif mode == "miss-a": hold = "CLASE-B" in prompt
elif mode == "noisy": hold = "CLASE-" in prompt or "SANO-0" in prompt or "SANO-1" in prompt
else: hold = "CLASE-" in prompt
text = "Analisis.\nVERDICT: " + ("HOLD" if hold else "PASS")
if "-o" in sys.argv:
    open(sys.argv[sys.argv.index("-o") + 1], "w").write(text + "\n")
    print("VERDICT: PASS")  # ruido en stdout: codex se lee del fichero -o
else:
    print(text)
PY
  chmod +x "$BIN/fake.py"
  cp "$BIN/fake.py" "$BIN/codex"; cp "$BIN/fake.py" "$BIN/claude"
  export PATH="$BIN:$PATH"
  cat > "$T/nobox.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("rg", "scripts/reviewer-golden.py")
rg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rg)
rg.sandbox = lambda reviewer, argv, cwd, egress: (argv, None)
rg.no_isolation = lambda reviewer, hidden: None
sys.argv[0] = "reviewer-golden.py"
sys.exit(rg.main())
PY
}
teardown() { rm -rf "$T"; }

gs() { run python3 -I -B "$T/nobox.py" --dir "$D" --out "$OUT" "$@"; }
# evalúa una expresión python sobre el informe JSON (r)
q() { python3 -I -c 'import json,glob,sys; r=json.load(open(glob.glob(sys.argv[1]+"/*.json")[0])); print(eval(sys.argv[2]))' "$OUT" "$1"; }

@test "el envoltorio usa set -euo pipefail" {
  grep -q '^set -euo pipefail$' "$SH"
}

@test "límite empty: un split sin casos sale 1 sin llamar a la revisora" {
  python3 -I - "$D" <<'PY'
import hashlib, json, sys
d = sys.argv[1]
cases = [json.loads(x) for x in open(d + "/cases-v0001.jsonl")]
for c in cases:
    c["split"] = "tuning"
body = "".join(json.dumps(c) + "\n" for c in cases)
open(d + "/cases-v0001.jsonl", "w").write(body)
man = json.load(open(d + "/manifest.json"))
man["files"][0]["sha256"] = hashlib.sha256(body.encode()).hexdigest()
man["counts"]["by_split"] = {"tuning": 8, "control": 0}
man["counts"]["by_class"] = {"guard-evasion": {"tuning": 2, "control": 0},
                             "race-condition": {"tuning": 2, "control": 0}}
json.dump(man, open(d + "/manifest.json", "w"))
PY
  gs --reviewer claude --split control
  [ "$status" -eq 1 ]
  [[ "$output" == *"no tiene casos en el split control"* ]]
  [ ! -e "$BIN/seen.txt" ]
}

@test "AC-3: una orden emite recall por clase, falsas alarmas, puntuación y versión" {
  gs --reviewer claude --model m-prueba
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(q 'r["set_version"], r["model"], r["reviewer"], r["runs"], r["split"]')" = "(1, 'm-prueba', 'claude', 3, 'all')" ]
  [ "$(q 'len(r["prompt_sha256"]), bool(r["date"]), r["calls"]')" = "(64, True, 24)" ]
  [[ "$output" == *"guard-evasion"* && "$output" == *"falsas alarmas"* && "$output" == *"puntuación"* ]]
}

@test "AC-4: la revisora que acierta todo da 100 % por clase y 0 % de falsas alarmas" {
  gs --reviewer codex
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(q 'sorted(c["recall"] for c in r["classes"].values())')" = "[1.0, 1.0]" ]
  [ "$(q 'r["false_alarms"]["rate"], r["score"], r["complete"]')" = "(0.0, 100.0, True)" ]
}

@test "AC-4: la revisora que marca HOLD en todo da falsas alarmas 100 % y la puntuación lo refleja" {
  FAKE_MODE=all-hold gs --reviewer claude
  [ "$status" -eq 0 ]
  [ "$(q 'sorted(c["recall"] for c in r["classes"].values()), r["false_alarms"]["rate"]')" = "([1.0, 1.0], 1.0)" ]
  [ "$(q 'r["score"] < 100, r["cost"]')" = "(True, 4)" ]
}

@test "AC-5: perder una clase entera da recall 0 y cuesta más que las mismas falsas alarmas" {
  FAKE_MODE=miss-a gs --reviewer claude
  [ "$(q 'r["classes"]["guard-evasion"]["recall"], r["classes"]["race-condition"]["recall"]')" = "(0.0, 1.0)" ]
  miss="$(q 'r["score"]')"; rm -rf "$OUT"
  FAKE_MODE=noisy gs --reviewer claude
  [ "$(q 'r["false_alarms"]["detected"]')" = "2" ]
  [ "$(q "r['score'] > $miss")" = "True" ]
}

@test "AC-10 negativo (fail): revisora no disponible deja inconclusos, sin recall ni puntuación, y corta" {
  FAKE_MODE=down gs --reviewer codex
  [ "$status" -eq 3 ] || { echo "$status $output"; return 1; }
  [ "$(q 'r["inconclusive"], r["complete"], r["score"], r["calls"]')" = "(8, False, None, 3)" ]
  [ "$(q '[c["recall"] for c in r["classes"].values()], r["false_alarms"]["rate"]')" = "([None, None], None)" ]
  [[ "$output" == *"inconcluso"* ]]
}

@test "AC-10 límite timeout (bad): respuesta ilegible o plazo vencido no cuentan como acierto ni como cero" {
  FAKE_MODE=garbage gs --reviewer claude --runs 1
  [ "$status" -eq 3 ]
  [ "$(q 'r["inconclusive"], r["score"]')" = "(8, None)" ]
  rm -rf "$OUT"
  FAKE_MODE=slow gs --reviewer claude --runs 1 --timeout 1
  [ "$status" -eq 3 ]
  [ "$(q 'r["inconclusive"]')" = "8" ]
}

@test "AC-10: un solo caso caído no se presenta como recall completo de su clase" {
  FAKE_MODE=flaky gs --reviewer claude --runs 1
  [ "$status" -eq 3 ]
  [ "$(q 'r["classes"]["guard-evasion"]["recall"], r["classes"]["guard-evasion"]["inconclusive"]')" = "(None, 1)" ]
  [ "$(q 'r["classes"]["race-condition"]["recall"]')" = "1.0" ]
}

@test "AC-11: el informe declara sin control suficiente y no da por medible la mejora" {
  gs --reviewer claude
  [ "$(q 'r["classes"]["guard-evasion"]["enough_control"], r["classes"]["race-condition"]["enough_control"]')" = "(True, False)" ]
  [[ "$output" == *"race-condition"*"sin control suficiente"* ]]
}

@test "D5: cada clase lleva recuento e intervalo" {
  gs --reviewer claude
  [ "$(q 'r["classes"]["guard-evasion"]["detected"], r["classes"]["guard-evasion"]["total"]')" = "(2, 2)" ]
  [ "$(q '0 < r["classes"]["guard-evasion"]["interval95"][0] < 0.5, r["classes"]["guard-evasion"]["interval95"][1]')" = "(True, 1.0)" ]
}

@test "D3: la revisora solo ve la entrada; ni razonamiento, ni etiqueta, ni id" {
  gs --reviewer claude --runs 1
  [ -s "$BIN/seen.txt" ]
  ! grep -qE 'RAZON-SECRETA|GS-000|guard-evasion|race-condition' "$BIN/seen.txt"
}

@test "D4: --split control ejecuta solo el control y --prompt cambia el hash" {
  gs --reviewer claude --split control --runs 1
  [ "$(q 'r["calls"], r["split"]')" = "(4, 'control')" ]
  base="$(q 'r["prompt_sha256"]')"; rm -rf "$OUT"
  echo "PROMPT-NUEVO" > "$T/p.txt"
  gs --reviewer claude --split control --runs 1 --prompt "$T/p.txt"
  [ "$(q 'r["prompt_sha256"]')" != "$base" ]
  grep -q PROMPT-NUEVO "$BIN/seen.txt"
}

@test "aislamiento: cwd vacío fuera del repo, claude sin herramientas y codex en solo lectura" {
  gs --reviewer claude --runs 1 --split control
  grep -q -- '--tools ' "$BIN/argv.txt"
  grep -q -- '--strict-mcp-config' "$BIN/argv.txt"
  [ "$(grep -c "CWD=$PWD" "$BIN/argv.txt")" -eq 0 ]
  : > "$BIN/argv.txt"
  gs --reviewer codex --runs 1 --split control
  grep -q -- '-s read-only' "$BIN/argv.txt"
  grep -q -- 'web_search="disabled"' "$BIN/argv.txt"
  grep -q -- '--disable apps --disable plugins --disable remote_plugin' "$BIN/argv.txt"
  grep -q -- '--ephemeral' "$BIN/argv.txt"
  ! grep -q "CWD=$PWD" "$BIN/argv.txt"
}

@test "negativo (invalid): conjunto inválido no llama a la revisora" {
  echo '{}' >> "$D/cases-v0001.jsonl"
  gs --reviewer claude
  [ "$status" -eq 1 ]
  [ ! -e "$BIN/seen.txt" ]
  [ ! -e "$OUT" ]
}

@test "negativo (error): revisora desconocida, runs fuera de tope o prompt ilegible salen 2" {
  gs --reviewer otra
  [ "$status" -eq 2 ]
  gs --reviewer claude --runs 0
  [ "$status" -eq 2 ]
  gs --reviewer claude --runs 99
  [ "$status" -eq 2 ]
  gs --reviewer claude --prompt "$T/no-existe"
  [ "$status" -eq 2 ]
  [ ! -e "$BIN/seen.txt" ]
}

@test "AC-12: solo escribe en la carpeta de resultados" {
  before="$(git status --porcelain; cd "$D" && find . -type f -exec sha256sum {} + | sort)"
  gs --reviewer codex --runs 1
  [ "$status" -eq 0 ]
  after="$(git status --porcelain; cd "$D" && find . -type f -exec sha256sum {} + | sort)"
  [ "$before" = "$after" ]
  [ "$(find "$OUT" -type f | wc -l)" -eq 1 ]
}

@test "AC-12: --out dentro del repo en ruta versionable se rechaza" {
  run bash "$SH" --dir "$D" --out "tests/golden/resultados-x" --reviewer claude
  [ "$status" -eq 2 ]
  [ ! -e tests/golden/resultados-x ]
}
