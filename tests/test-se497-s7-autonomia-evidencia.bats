#!/usr/bin/env bats
# SE-497 S7 — Enmienda 2026-12-01 (decisión D4): autonomía por evidencia
# combinada, con histéresis, caducidad y fail-closed. Ninguna cifra suelta
# concede L2/L3. Cada umbral tiene un par de casos frontera (uno a cada lado)
# para que mutar la constante ponga un test en rojo.
# Ref: docs/specs/SE-497-code-linked-knowledge-drift-and-learning-without-self-authority.spec.md

set -uo pipefail

NOW="2026-12-01T12:00:00Z"

setup_file() {
  REPO_ROOT="$(git rev-parse --show-toplevel)"
  export REPO_ROOT
}

setup() {
  # LA_AUT permite ejecutar la suite contra una copia mutada (auditoría de mutación)
  AUT="${LA_AUT:-$REPO_ROOT/scripts/learning-autonomy.sh}"
  GEN="$BATS_TEST_TMPDIR/gen.py"
  cat > "$GEN" <<'PY'
import datetime as dt, json, sys
NOW = dt.datetime(2026, 12, 1, 12, tzinfo=dt.timezone.utc)
a = {"n": 60, "holds": 0, "holds_p2": 0, "merged": 30, "regr": 0, "cov": 0.9,
     "mut": 0.9, "inc": 0, "inc_p0": 0, "p": 0.95, "age_v": 0, "age_m": 0,
     "age_t": 0, "age_i": 0, "age_p": 0, "item_age": 1, "drop": "", "indep": 1,
     "nosha": 0, "dup": 0, "out": "", "raw": "", "maker": "maker-a",
     "extra_v": "[]", "extra_i": "[]"}
STR = ("drop", "out", "raw", "maker", "extra_v", "extra_i")
for kv in sys.argv[1:]:
    k, v = kv.split("=", 1)
    a[k] = v if k in STR else float(v)
iso = lambda d: (NOW - dt.timedelta(days=float(d))).strftime("%Y-%m-%dT%H:%M:%SZ")
if a["raw"]:
    open(a["out"], "w").write(a["raw"]); sys.exit(0)
items = []
n, h, h2 = int(a["n"]), int(a["holds"]), int(a["holds_p2"])
for i in range(n):
    v, s = ("HOLD", "P1") if i < h else (("HOLD", "P2") if i < h + h2 else ("APPROVE", "none"))
    it = {"sha": "%040x" % (0 if a["dup"] else i + 1), "verdict": v, "severity": s,
          "maker": a["maker"], "reviewer": "maker-a" if not a["indep"] else "revisora-b",
          "ts": iso(a["item_age"])}
    if a["nosha"]: del it["sha"]
    if a["maker"] == "__none__": del it["maker"]
    items.append(it)
items += json.loads(a["extra_v"])
inc = [{"ts": iso(1), "severity": "P1", "ref": "memoria-x"} for _ in range(int(a["inc"]))]
inc += [{"ts": iso(1), "severity": "P0", "ref": "memoria-y"} for _ in range(int(a["inc_p0"]))]
inc += json.loads(a["extra_i"])
ev = {"area": "fixture",
      "verdicts": {"as_of": iso(a["age_v"]), "items": items},
      "merges": {"as_of": iso(a["age_m"]), "merged": int(a["merged"]), "regressions": int(a["regr"])},
      "tests": {"as_of": iso(a["age_t"]), "coverage": a["cov"], "mutation": a["mut"]},
      "incidents": {"as_of": iso(a["age_i"]), "items": inc},
      "p_consistent": {"as_of": iso(a["age_p"]), "value": a["p"]}}
for d in filter(None, a["drop"].split(",")):
    ev.pop(d, None)
json.dump(ev, open(a["out"], "w"))
PY
}

# ev [k=v ...] → ruta de un fichero de evidencia (por defecto: evidencia de L3)
ev() { local f="$BATS_TEST_TMPDIR/ev-$RANDOM$RANDOM.json"; python3 "$GEN" "out=$f" "$@"; echo "$f"; }
# st LEVEL SINCE_DAYS EVAL_DAYS → fichero de estado previo
st() {
  local f="$BATS_TEST_TMPDIR/st-$RANDOM$RANDOM.json"
  python3 - "$f" "$1" "$2" "$3" <<'PY'
import datetime as dt, json, sys
NOW = dt.datetime(2026, 12, 1, 12, tzinfo=dt.timezone.utc)
iso = lambda d: (NOW - dt.timedelta(days=float(d))).strftime("%Y-%m-%dT%H:%M:%SZ")
json.dump({"level": sys.argv[2], "since": iso(sys.argv[3]), "evaluated_at": iso(sys.argv[4])}, open(sys.argv[1], "w"))
PY
  echo "$f"
}
# lvl EVIDENCE [STATE] → nivel permitido
lvl() {
  local e="$1" s="${2:-}"
  if [[ -n "$s" ]]; then bash "$AUT" --evidence "$e" --state "$s" --now "$NOW" --json
  else bash "$AUT" --evidence "$e" --now "$NOW" --json; fi \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["allowed"])'
}
# chk ESPERADO ESTADO(L|-) SINCE EVAL k=v... → falla con el caso si no coincide
chk() {
  local want="$1" sl="$2" since="$3" evd="$4"; shift 4
  local s="" got
  [[ "$sl" == "-" ]] || s="$(st "$sl" "$since" "$evd")"
  got="$(lvl "$(ev "$@")" "$s")"
  [[ "$got" == "$want" ]] || { echo "caso [$sl $* ] esperaba $want y dio $got"; return 1; }
}

# ── AC-17 (enmendado): ninguna cifra suelta concede L2/L3 ────────────────────

@test "AC-17a: p=0.9 sin evidencia → L1 como máximo; pedir L2 se deniega" {
  run bash "$AUT" --p-consistent 0.9 --requested L2
  [ "$status" -eq 1 ]
  [[ "$output" == *"nivel permitido: L1"* ]]
  [[ "$output" == *"DENIED"* ]]
}

@test "AC-17b: --history-ok y --human-ok declarados no suben nada (no son evidencia)" {
  run bash "$AUT" --p-consistent 0.99 --requested L3 --history-ok --human-ok --json
  [ "$status" -eq 1 ]
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["allowed"]=="L1" and d["criterion"]=="p_only", d' "${lines[-1]}"
  [[ "$output" == *"no conceden nada"* ]]
}

@test "AC-17c: evidencia de L3 sin estado previo sube un solo escalón (L0→L1)" {
  [ "$(lvl "$(ev)")" = "L1" ]
}

@test "AC-17d: un único éxito no sube: un veredicto APPROVE con todo lo demás perfecto → L0" {
  chk L0 - 0 0 n=1
  chk L0 L1 5 1 n=1
}

@test "AC-17e: subida escalonada con permanencia L1→L2 (1 día) y L2→L3 (14 días)" {
  chk L2 L1 1 0.5
  chk L1 L1 0.5 0.5
  chk L3 L2 14 1
  chk L2 L2 13 1
}

# ── Fail-closed: fuente ausente, ilegible o vieja → el nivel baja ────────────

@test "FC-1: fuente caída → nivel bajo (cada fuente requerida para L2 tira a L1)" {
  for src in merges tests incidents p_consistent; do
    chk L1 L2 20 1 "drop=$src"
  done
  chk L0 L2 20 1 drop=verdicts
}

@test "FC-2: evidencia ilegible, no JSON o vacía → L0 y exit por denegación, sin traza de Python" {
  local e="$BATS_TEST_TMPDIR/roto.json"
  python3 "$GEN" "out=$e" "raw={no es json"
  run bash "$AUT" --evidence "$e" --state "$(st L3 30 1)" --now "$NOW" --requested L1
  [ "$status" -eq 1 ]
  [[ "$output" == *"nivel permitido: L0"* ]]
  [[ "$output" != *"Traceback"* ]]
  run bash "$AUT" --evidence "$BATS_TEST_TMPDIR/no-existe.json" --now "$NOW" --json
  [[ "$output" == *'"allowed":"L0"'* ]]
  python3 "$GEN" "out=$e" "raw=[]"
  [ "$(lvl "$e" "$(st L3 30 1)")" = "L0" ]
}

@test "FC-3: dato viejo → decae (frontera de antigüedad por fuente)" {
  chk L3 L2 20 1 age_v=7;  chk L0 L2 20 1 age_v=8
  chk L3 L2 20 1 age_m=7;  chk L1 L2 20 1 age_m=8
  chk L3 L2 20 1 age_t=14; chk L1 L2 20 1 age_t=15
  chk L3 L2 20 1 age_i=7;  chk L1 L2 20 1 age_i=8
  chk L3 L2 20 1 age_p=14; chk L1 L2 20 1 age_p=15
}

@test "FC-4: veredictos fuera de ventana (30 días) no cuentan: el nivel caduca" {
  chk L3 L2 20 1 item_age=30
  chk L0 L2 20 1 item_age=31
}

@test "FC-5: estado previo caducado (>30 días sin evaluar) o corrupto se ignora → arranca en L0" {
  chk L3 L2 40 30
  chk L1 L2 40 31
  local s="$BATS_TEST_TMPDIR/st-roto.json"; printf 'basura' > "$s"
  [ "$(lvl "$(ev)" "$s")" = "L1" ]
  printf '{"level":"L9","since":"x","evaluated_at":"y"}' > "$s"
  [ "$(lvl "$(ev)" "$s")" = "L1" ]
}

@test "FC-6: fecha futura en as_of o en un veredicto no cuenta como fresca" {
  chk L0 L2 20 1 age_v=-2
  chk L0 L2 20 1 item_age=-2
}

# ── Veredictos: independientes y ligados a SHA ──────────────────────────────

@test "VS-1: veredictos sin SHA, autorrevisados o duplicados por SHA no cuentan" {
  chk L0 L2 20 1 nosha=1
  chk L0 L2 20 1 indep=0
  chk L0 L2 20 1 dup=1
}

@test "VS-2: un HOLD por P2 no cuenta como HOLD P0/P1; uno por P1 sí" {
  chk L3 L2 20 1 n=52 holds_p2=1
  chk L2 L2 20 1 n=52 holds=1
}

# ── Umbrales de entrada (frontera a cada lado) ───────────────────────────────

@test "TH-L1: n mínimo 5 y Wilson HOLD ≤ 0.50" {
  chk L0 - 0 0 n=4;  chk L1 - 0 0 n=5
  chk L1 - 0 0 n=8 holds=1;  chk L0 - 0 0 n=7 holds=1
  chk L1 - 0 0 n=21 holds=6; chk L0 - 0 0 n=13 holds=3   # 0.4996 / 0.5026
}

@test "TH-L2: Wilson HOLD ≤ 0.25" {
  chk L2 L1 2 1 n=19 holds=1;  chk L1 L1 2 1 n=18 holds=1
}

@test "TH-L2: regresiones tras fusión Wilson ≤ 0.45" {
  chk L2 L1 2 1 merged=5;  chk L1 L1 2 1 merged=4
  chk L2 L1 2 1 merged=9 regr=1;  chk L1 L1 2 1 merged=8 regr=1
  chk L2 L1 2 1 merged=12 regr=2; chk L1 L1 2 1 merged=21 regr=5   # 0.4480 / 0.4509
}

@test "TH-L2: cobertura ≥ 0.70, mutación ≥ 0.70, p ≥ 0.70" {
  chk L2 L1 2 1 cov=0.70; chk L1 L1 2 1 cov=0.69
  chk L2 L1 2 1 mut=0.70; chk L1 L1 2 1 mut=0.69
  chk L2 L1 2 1 p=0.70;   chk L1 L1 2 1 p=0.69
}

@test "TH-L2: incidentes ≤ 1 en 30 días y ninguno P0" {
  chk L2 L1 2 1 inc=1; chk L1 L1 2 1 inc=2
  chk L1 L1 2 1 inc_p0=1
}

@test "TH-L3: Wilson HOLD ≤ 0.10, regresiones ≤ 0.20, cobertura ≥ 0.80, mutación ≥ 0.85, p ≥ 0.85, cero incidentes" {
  chk L3 L2 20 1 n=53 holds=1; chk L2 L2 20 1 n=52 holds=1
  chk L3 L2 20 1 merged=16;    chk L2 L2 20 1 merged=15
  chk L3 L2 20 1 cov=0.80;     chk L2 L2 20 1 cov=0.79
  chk L3 L2 20 1 mut=0.85;     chk L2 L2 20 1 mut=0.84
  chk L3 L2 20 1 p=0.85;       chk L2 L2 20 1 p=0.84
  chk L2 L2 20 1 inc=1
  chk L2 L3 20 1 inc=1   # mantener L3 tampoco admite incidentes
}

# ── Histéresis: mantener exige menos que entrar, pero no relaja fail-closed ─

@test "HY-1: L1 se mantiene con Wilson ≤ 0.55 (entraría con 0.50)" {
  chk L1 L1 5 1 n=7 holds=1; chk L0 L1 5 1 n=6 holds=1
  chk L1 L1 5 1 n=9 holds=2; chk L0 L1 5 1 n=23 holds=8   # 0.5474 / 0.5511
}

@test "HY-2: L2 se mantiene con HOLD ≤ 0.30, regresión ≤ 0.50, cobertura/mutación/p ≥ 0.65" {
  chk L2 L2 2 1 n=15 holds=1;  chk L1 L2 2 1 n=14 holds=1
  chk L2 L2 2 1 n=25 holds=3;  chk L1 L2 2 1 n=20 holds=2   # 0.2996 / 0.3010
  chk L2 L2 2 1 merged=4;      chk L1 L2 2 1 merged=7 regr=1
  chk L2 L2 2 1 merged=21 regr=6; chk L1 L2 2 1 merged=13 regr=3   # 0.4996 / 0.5026
  chk L2 L2 2 1 inc=1;         chk L1 L2 2 1 inc=2
  chk L2 L2 2 1 cov=0.65;      chk L1 L2 2 1 cov=0.64
  chk L2 L2 2 1 mut=0.65;      chk L1 L2 2 1 mut=0.64
  chk L2 L2 2 1 p=0.65;        chk L1 L2 2 1 p=0.64
}

@test "HY-3: L3 se mantiene con HOLD ≤ 0.12, regresión ≤ 0.25, cobertura ≥ 0.75, mutación ≥ 0.80, p ≥ 0.80" {
  chk L3 L3 20 1 n=44 holds=1;    chk L2 L3 20 1 n=43 holds=1
  chk L3 L3 20 1 merged=19 regr=1; chk L2 L3 20 1 merged=18 regr=1
  chk L3 L3 20 1 cov=0.75;        chk L2 L3 20 1 cov=0.74
  chk L3 L3 20 1 mut=0.80;        chk L2 L3 20 1 mut=0.79
  chk L3 L3 20 1 p=0.80;          chk L2 L3 20 1 p=0.79
}

@test "HY-4: sin oscilación: con evidencia entre mantener y entrar, el nivel no cambia en evaluaciones seguidas" {
  local s e
  s="$(st L2 2 1)"; e="$(ev n=15 holds=1)"
  [ "$(lvl "$e" "$s")" = "L2" ]
  [ "$(lvl "$e" "$s")" = "L2" ]
  s="$(st L1 2 1)"
  [ "$(lvl "$e" "$s")" = "L1" ]
  [ "$(lvl "$e" "$s")" = "L1" ]
}

@test "HY-5: la bajada es inmediata y puede saltar varios escalones" {
  chk L0 L3 20 1 n=3
}

# ── Estado, salida e integración ─────────────────────────────────────────────

@test "ST-1: --state se reescribe con nivel, desde cuándo y última evaluación; 'since' solo cambia al cambiar de nivel" {
  local s e
  s="$(st L1 3 1)"; e="$(ev)"
  bash "$AUT" --evidence "$e" --state "$s" --now "$NOW" --json >/dev/null
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["level"]=="L2" and d["since"]=="2026-12-01T12:00:00Z" and d["evaluated_at"]=="2026-12-01T12:00:00Z", d' "$s"
  s="$(st L1 0.5 0.1)"
  bash "$AUT" --evidence "$e" --state "$s" --now "$NOW" --json >/dev/null
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["level"]=="L1" and d["since"]=="2026-12-01T00:00:00Z", d' "$s"
}

@test "OUT-1: el JSON declara criterio, fuentes, métricas y motivos; nada se llama aprobación" {
  run bash "$AUT" --evidence "$(ev drop=tests)" --state "$(st L2 20 1)" --now "$NOW" --requested L2 --json
  [ "$status" -eq 1 ]
  python3 - "$output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["criterion"] == "evidence" and d["allowed"] == "L1" and d["previous"] == "L2", d
assert d["sources"]["tests"]["status"] == "missing", d
assert d["sources"]["verdicts"]["status"] == "ok", d
assert d["metrics"]["verdicts_independent"] == 60 and d["metrics"]["hold_p01"] == 0, d
assert any("tests" in r for r in d["reasons"]), d
assert d["informative"] is True, d
flat = json.dumps(d).lower()
assert "approved" not in flat and "human_ok" not in flat, d
PY
}

@test "OUT-2: texto: la última línea es el veredicto (el orquestador lee tail -1)" {
  run bash "$AUT" --evidence "$(ev)" --now "$NOW" --requested L1
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "veredicto: GRANTED" ]
  [[ "$output" == *"criterio: evidencia"* ]]
}

@test "OUT-3: --now inválido es uso (exit 2); sin --p-consistent ni --evidence, uso" {
  run bash "$AUT" --evidence "$(ev)" --now "ayer"
  [ "$status" -eq 2 ]
  run bash "$AUT" --requested L1
  [ "$status" -eq 2 ]
}

@test "ORQ-1: el orquestador, sin evidencia, informa L1 y DENIED para L2 con p=0.7" {
  export SCL_PROPOSALS_DIR="$BATS_TEST_TMPDIR/lp"; mkdir -p "$SCL_PROPOSALS_DIR"
  cd "$REPO_ROOT"
  run bash scripts/savia-orchestrator.sh --task "fixture d4" --iterations 1 --p-consistent 0.7
  [[ "$output" == *"veredicto: DENIED"* ]]
  [[ "$output" == *"[ajustar] informativo"* ]]
}

@test "ORQ-2: el orquestador pasa la evidencia y el estado de SAGI_AUTONOMY_*" {
  export SCL_PROPOSALS_DIR="$BATS_TEST_TMPDIR/lp"; mkdir -p "$SCL_PROPOSALS_DIR"
  cd "$REPO_ROOT"
  local s; s="$(st L1 3 1)"
  SAGI_AUTONOMY_EVIDENCE="$(ev)" SAGI_AUTONOMY_STATE="$s" SAGI_AUTONOMY_NOW="$NOW" \
    run bash scripts/savia-orchestrator.sh --task "fixture d4" --iterations 1 --p-consistent 0.7
  [[ "$output" == *"veredicto: GRANTED"* ]]
  python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["level"]=="L2"' "$s"
}

@test "FC-7: si falta el criterio, falla cerrado (L0, denegado), no sale como uso" {
  local d="$BATS_TEST_TMPDIR/sin-criterio"; mkdir -p "$d"
  cp "$AUT" "$d/learning-autonomy.sh"
  run bash "$d/learning-autonomy.sh" --evidence "$(ev)" --now "$NOW" --requested L1
  [ "$status" -eq 1 ]
  [[ "$output" == *"nivel permitido: L0"* ]]
  [[ "$output" == *"criterio no evaluable"* ]]
}

# ── Revisión r1: fail-closed en campos de los ítems (P1-1..3) y fronteras (P2) ─

@test "P1-1: un HOLD sin severidad o con severidad no reconocida cuenta como HOLD P0/P1" {
  # n=51 base + 1 HOLD extra → n=52, k=1 → L2 (si contara como P2, L3)
  local x='"sha":"%s","verdict":"HOLD","maker":"maker-a","reviewer":"revisora-b","ts":"2026-11-30T12:00:00Z"'
  local sha="ffffffffffffffffffffffffffffffffffffffff"
  chk L2 L2 20 1 n=51 "extra_v=[{$(printf "$x" "$sha")}]"
  for sev in '"p0"' '"p1"' '"P2 "' '"none"' '""' 'null' '1'; do
    chk L2 L2 20 1 n=51 "extra_v=[{$(printf "$x" "$sha"),\"severity\":$sev}]"
  done
  chk L3 L2 20 1 n=51 "extra_v=[{$(printf "$x" "$sha"),\"severity\":\"P2\"}]"
  chk L3 L2 20 1 n=51 "extra_v=[{$(printf "$x" "$sha"),\"severity\":\"P3\"}]"
}

@test "P1-2: un incidente con fecha ausente, ilegible o futura invalida la fuente (no se descarta en silencio)" {
  chk L1 L2 20 1 'extra_i=[{"ts":"2026-11-30T12:00:00Z","severity":"P0"}]'
  chk L1 L2 20 1 'extra_i=[{"severity":"P0"}]'
  chk L1 L2 20 1 'extra_i=[{"ts":"basura","severity":"P0"}]'
  chk L1 L2 20 1 'extra_i=[{"ts":"2026-12-03T12:00:00Z","severity":"P0"}]'
  chk L1 L2 20 1 'extra_i=["no-es-objeto"]'
  # un incidente antiguo y bien fechado, fuera de la ventana, sí puede no contar
  chk L3 L2 20 1 'extra_i=[{"ts":"2026-10-01T12:00:00Z","severity":"P0"}]'
}

@test "P1-3: sin maker verificable, o maker igual a la revisora tras normalizar, el veredicto no es independiente" {
  chk L0 L2 20 1 maker=__none__
  chk L0 L2 20 1 maker=
  chk L0 L2 20 1 "maker=  "
  chk L0 L2 20 1 "maker=Revisora-B "
  chk L3 L2 20 1 maker=otra-autora
}

@test "P2-1: frontera de 5 minutos de reloj en fechas futuras (4 min cuenta, 6 no)" {
  chk L3 L2 20 1 item_age=-0.0027778; chk L0 L2 20 1 item_age=-0.0041667
  chk L3 L2 20 1 age_v=-0.0027778;    chk L0 L2 20 1 age_v=-0.0041667
}

@test "P2-2: con varios veredictos del mismo SHA cuenta el más reciente por fecha, no por posición" {
  local h='{"sha":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","verdict":"HOLD","severity":"P1","maker":"maker-a","reviewer":"revisora-b","ts":"%s"}'
  local a='{"sha":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee","verdict":"APPROVE","severity":"none","maker":"maker-a","reviewer":"revisora-b","ts":"%s"}'
  local old="2026-11-28T12:00:00Z" new="2026-11-29T12:00:00Z"
  chk L3 L2 20 1 n=51 "extra_v=[$(printf "$h" "$old"),$(printf "$a" "$new")]"
  chk L3 L2 20 1 n=51 "extra_v=[$(printf "$a" "$new"),$(printf "$h" "$old")]"
  chk L2 L2 20 1 n=51 "extra_v=[$(printf "$a" "$old"),$(printf "$h" "$new")]"
  chk L2 L2 20 1 n=51 "extra_v=[$(printf "$h" "$new"),$(printf "$a" "$old")]"
}

@test "P2-3: con --evidence, el --p-consistent de la CLI no se publica como p_consistent usado" {
  run bash "$AUT" --evidence "$(ev)" --now "$NOW" --p-consistent 0.3 --json
  python3 - "${lines[-1]}" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert "p_consistent" not in d, d
assert d["p_consistent_cli_ignored"] == 0.3, d
assert d["metrics"]["p_consistent"] == 0.95, d
PY
  run bash "$AUT" --evidence "$(ev)" --now "$NOW" --p-consistent 0.3
  [[ "$output" != *$'\n'"p_consistent: 0.3"* && "${lines[0]}" != "p_consistent: 0.3" ]]
  [[ "$output" == *"ignorado con --evidence"* ]]
}

# ── Revisión r2: un HOLD mal formado no puede desaparecer y subir el nivel ───

# holds10 DEFECTO → 10 HOLD P0 (SHA distintos) con un defecto aplicado a cada uno
holds10() {
  python3 - "$1" <<'PY'
import json, sys
d = sys.argv[1]
out = []
for i in range(10):
    it = {"sha": "%040x" % (0xa000 + i), "verdict": "HOLD", "severity": "P0",
          "maker": "maker-a", "reviewer": "revisora-b", "ts": "2026-11-30T12:00:00Z"}
    if d == "nomaker": del it["maker"]
    elif d == "noreviewer": del it["reviewer"]
    elif d == "ts": it["ts"] = "basura"
    elif d == "nots": del it["ts"]
    elif d == "verdict": it["verdict"] = "hold"
    elif d == "sha": it["sha"] = "abc"
    elif d == "self": it["reviewer"] = "maker-a"
    out.append(it)
if d == "noobj": out[0] = "no-es-objeto"
print(json.dumps(out))
PY
}

@test "P1-A: un HOLD mal formado deja verdicts ilegible; 40 APPROVE + 10 HOLD defectuosos nunca suben de L1" {
  chk L1 L2 30 1 n=40 "extra_v=$(holds10 ok)"
  for d in nomaker noreviewer ts nots verdict sha noobj; do
    chk L0 L2 30 1 n=40 "extra_v=$(holds10 "$d")" || { echo "defecto $d"; return 1; }
  done
  run bash "$AUT" --evidence "$(ev n=40 "extra_v=$(holds10 nomaker)")" --now "$NOW" --json
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["sources"]["verdicts"]["status"]=="unreadable", d' "${lines[-1]}"
}

@test "P1-A: la autorrevisión solo descarta APPROVE; un HOLD de la propia autora cuenta como evidencia negativa" {
  chk L1 L2 30 1 n=40 "extra_v=$(holds10 self)"
  run bash "$AUT" --evidence "$(ev n=40 "extra_v=$(holds10 self)")" --now "$NOW" --json
  python3 -c 'import json,sys; m=json.loads(sys.argv[1])["metrics"]; assert (m["verdicts_independent"], m["hold_p01"]) == (50, 10), m' "${lines[-1]}"
}

@test "P2-A: un incidente sin severidad o con severidad no reconocida cuenta como P0" {
  for sev in '"p0"' '"P0 "' 'null' '"none"' '1'; do
    chk L1 L1 2 1 "extra_i=[{\"ts\":\"2026-11-30T12:00:00Z\",\"severity\":$sev}]" || { echo "severidad $sev"; return 1; }
  done
  chk L1 L1 2 1 'extra_i=[{"ts":"2026-11-30T12:00:00Z"}]'
  for sev in P1 P2 P3; do
    chk L2 L1 2 1 "extra_i=[{\"ts\":\"2026-11-30T12:00:00Z\",\"severity\":\"$sev\"}]"
  done
}
