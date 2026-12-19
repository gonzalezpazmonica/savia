#!/usr/bin/env bats
# tests/test-journal-prune-dato-argv.bats — L2 «un dato nunca forma parte del
# texto de un programa» en scripts/agent-journal.sh y scripts/memory-prune.sh.
# Datos hostiles (comillas, triple comilla, $(...), código Python) deben llegar
# intactos y nunca ejecutarse; umbrales y días no válidos fallan cerrado sin
# tocar el almacén. Todo ocurre en un directorio temporal: nunca la memoria real.
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  # Copia del diario en un repo falso: escribe en <repo>/output/agent-runs.
  FAKE="$BATS_TEST_TMPDIR/fake-repo"
  mkdir -p "$FAKE/scripts"
  cp "$REPO_ROOT/scripts/agent-journal.sh" "$FAKE/scripts/agent-journal.sh"
  JOURNAL="$FAKE/output/agent-runs/$(date +%Y%m%d)/journal.jsonl"
  # Carga ejecutable relativa al directorio actual: si se ejecuta, deja centinela.
  PY_EXEC="'+__import__(\"os\").system(\"touch centinela\")+'"
}

journal() { bash "$FAKE/scripts/agent-journal.sh" append "$@"; }

last_field() {
  python3 -I -c 'import json,sys; d=json.loads(open(sys.argv[1]).read().splitlines()[-1]); v=d[sys.argv[2]]; print(v if isinstance(v,str) else json.dumps(v, ensure_ascii=False), end="")' "$JOURNAL" "$1"
}

make_store() {
  local dir="$1"
  mkdir -p "$dir/output"
  {
    printf '%s\n' '{"topic_key":"old","title":"vieja","confidence":0.1,"ts":"2020-01-01T00:00:00Z"}'
    printf '%s\n' '{"topic_key":"mid","title":"media","confidence":0.5,"ts":"2020-01-01T00:00:00Z"}'
    printf '%s\n' '{"topic_key":"new","title":"nueva","confidence":0.9,"ts":"2026-11-01T00:00:00Z"}'
  } > "$dir/output/.memory-store.jsonl"
}

store_hash() { sha256sum "$1/output/.memory-store.jsonl" | cut -d' ' -f1; }

# ── agent-journal.sh ─────────────────────────────────────────────────────────

@test "journal: actor con comilla no falsea el actor del diario" {
  run journal --actor "x', 'actor': 'operadora" --action ev
  [ "$status" -eq 0 ]
  [ "$(last_field actor)" = "x', 'actor': 'operadora" ]
}

@test "journal: target/result/action hostiles llegan intactos y no ejecutan" {
  local v
  for v in "a'b" "'''" '$(touch centinela)' "$PY_EXEC" 'x\ny"z'; do
    run journal --actor ag --action "$v" --target "$v" --result "$v"
    [ "$status" -eq 0 ]
    [ "$(last_field action)" = "$v" ]
    [ "$(last_field target)" = "$v" ]
    [ "$(last_field result)" = "$v" ]
  done
  [ ! -e centinela ]
  [ ! -e "$FAKE/scripts/centinela" ]
  # Todas las líneas son JSON válido.
  python3 -I -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$JOURNAL"
  [ "$(wc -l < "$JOURNAL")" -eq 5 ]
}

@test "journal: meta JSON con cadenas hostiles se conserva tal cual" {
  local meta='{"k":"a'"'"'b '"'''"' $(touch centinela)","n":[1,2]}'
  run journal --actor ag --action ev --meta "$meta"
  [ "$status" -eq 0 ]
  [ "$(last_field meta)" = "$(python3 -I -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1]), ensure_ascii=False), end="")' "$meta")" ]
  [ ! -e centinela ]
}

@test "journal: meta que rompe la triple comilla no ejecuta y falla cerrado" {
  local meta="{}''');__import__(\"os\").system(\"touch centinela\");('''"
  run journal --actor ag --action ev --meta "$meta"
  [ "$status" -ne 0 ]
  [ ! -e centinela ]
  [ ! -s "$JOURNAL" ]
}

@test "journal: entrada normal conserva formato y orden de claves" {
  run journal --actor "agent/overnight" --action pr_created --target "AB#456" --result "PR#587 draft" --meta '{"a":1}'
  [ "$status" -eq 0 ]
  [[ "$output" == "LOGGED pr_created → "* ]]
  local line
  line=$(tail -n1 "$JOURNAL")
  [[ "$line" =~ ^\{\"ts\":\ \"[0-9T:-]+Z\",\ \"actor\":\ \"agent/overnight\",\ \"action\":\ \"pr_created\",\ \"target\":\ \"AB#456\",\ \"result\":\ \"PR#587\ draft\",\ \"meta\":\ \{\"a\":\ 1\}\}$ ]]
}

# ── memory-prune.sh ──────────────────────────────────────────────────────────

@test "prune: umbral con código no ejecuta, falla y deja el almacén intacto" {
  make_store "$WORK/s"
  local before; before=$(store_hash "$WORK/s")
  run env PROJECT_ROOT="$WORK/s" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" \
    --apply --quiet --confidence-threshold '0 or __import__("os").system("touch centinela")'
  [ "$status" -ne 0 ]
  [ ! -e centinela ]
  [ "$before" = "$(store_hash "$WORK/s")" ]
  [ ! -e "$WORK/s/output/.memory-tombstone.jsonl" ]
}

@test "prune: umbrales no numéricos o fuera de 0-1 fallan cerrado sin podar" {
  local t
  for t in abc 1.5 2 -0.1 nan inf 1e0 "" " 0.3" "0.3x" "0x1"; do
    make_store "$WORK/s"
    local before; before=$(store_hash "$WORK/s")
    run env PROJECT_ROOT="$WORK/s" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" \
      --apply --quiet --confidence-threshold "$t"
    [ "$status" -ne 0 ] || { echo "umbral aceptado: [$t]"; false; }
    [ "$before" = "$(store_hash "$WORK/s")" ] || { echo "podó con umbral [$t]"; false; }
    [ ! -e "$WORK/s/output/.memory-tombstone.jsonl" ]
  done
}

@test "prune: umbral hostil por entorno también falla cerrado" {
  make_store "$WORK/s"
  local before; before=$(store_hash "$WORK/s")
  run env PROJECT_ROOT="$WORK/s" SAVIA_TEST_MODE=true MEMORY_PRUNE_CONFIDENCE='5' \
    bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet
  [ "$status" -ne 0 ]
  [ "$before" = "$(store_hash "$WORK/s")" ]
}

@test "prune: días no enteros, negativos o con código fallan cerrado sin podar" {
  local d
  for d in abc -1 1.5 9e9 "" "0 or 1" '0 or __import__("os").system("touch centinela")'; do
    make_store "$WORK/s"
    local before; before=$(store_hash "$WORK/s")
    run env PROJECT_ROOT="$WORK/s" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" \
      --apply --quiet --age-days "$d"
    [ "$status" -ne 0 ] || { echo "días aceptados: [$d]"; false; }
    [ "$before" = "$(store_hash "$WORK/s")" ] || { echo "podó con días [$d]"; false; }
  done
  [ ! -e centinela ]
}

@test "prune: ruta del almacén con comilla y código llega intacta al informe" {
  local dir="$WORK/a${PY_EXEC}"
  make_store "$dir"
  run env PROJECT_ROOT="$dir" bash "$REPO_ROOT/scripts/memory-prune.sh" --dry-run
  [ "$status" -eq 0 ]
  [ ! -e centinela ]
  local rep; rep=$(ls "$dir"/output/memory-prune-reports/prune-*.json)
  python3 -I -c '
import json, sys
r = json.load(open(sys.argv[1]))
assert r["store_file"] == sys.argv[2] + "/output/.memory-store.jsonl", r
assert r["stats"]["total"] == 3, r
' "$rep" "$dir"
}

@test "prune: entradas normales dan el mismo informe y podan lo mismo" {
  make_store "$WORK/s"
  run env PROJECT_ROOT="$WORK/s" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" \
    --apply --quiet --confidence-threshold 0.3 --age-days 90
  [ "$status" -eq 0 ]
  python3 -I -c '
import json, sys
r = json.load(open(sys.argv[1]))
assert r["config"] == {"confidence_threshold": 0.3, "age_days": 90, "mode": "live"}, r
assert r["stats"]["total"] == 3 and r["stats"]["pruned"] == 1 and r["stats"]["kept"] == 2, r
assert list(r) == ["ts", "store_file", "tombstone_file", "config", "stats"], r
' "$(ls "$WORK"/s/output/memory-prune-reports/prune-*.json)"
  grep -q '"old"' "$WORK/s/output/.memory-tombstone.jsonl"
  ! grep -q '"old"' "$WORK/s/output/.memory-store.jsonl"
  # Umbral 1 y 0 son válidos (extremos del intervalo).
  run env PROJECT_ROOT="$WORK/s" bash "$REPO_ROOT/scripts/memory-prune.sh" --quiet --confidence-threshold 1 --age-days 0
  [ "$status" -eq 0 ]
  run env PROJECT_ROOT="$WORK/s" bash "$REPO_ROOT/scripts/memory-prune.sh" --quiet --confidence-threshold 0
  [ "$status" -eq 0 ]
}
