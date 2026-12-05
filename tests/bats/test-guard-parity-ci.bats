#!/usr/bin/env bats

# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md (D3.5, AC-7;
# enmienda 2026-12-01). La CI corre la misma batería de órdenes contra los hooks bash y
# contra BEFORE_GUARDS (TS) y falla si los veredictos difieren. El corpus guarda las
# evasiones reales de las PR #1237, #1239, #1240 y #1241.
# Runner: scripts/ablation_kernel.py guard-corpus --ts (no se escribe otro).
# Gate: scripts/guard-parity-check.sh, llamado desde scripts/ci-extended-checks.sh.

CORPUS=config/guard-parity-corpus.json
PARITY=config/guard-ts-parity.json

setup_file() {
  cd "$BATS_TEST_DIRNAME/../.."
  export GATE_OUT="$BATS_FILE_TMPDIR/gate"
  local rc=0
  bash scripts/guard-parity-check.sh --out "$GATE_OUT" >"$BATS_FILE_TMPDIR/gate.log" 2>&1 || rc=$?
  echo "$rc" >"$BATS_FILE_TMPDIR/gate.rc"
}

setup() {
  set -o pipefail
  cd "$BATS_TEST_DIRNAME/../.."
  TMP=$(mktemp -d)
}

teardown() {
  rm -rf "$TMP"
}

# cmd_of <id> → orden del caso del corpus
cmd_of() {
  python3 -c 'import json,sys
c=json.load(open(sys.argv[1]))["cases"]
print(next(x["input"]["command"] for x in c if x["id"]==sys.argv[2]))' "$CORPUS" "$1"
}

# subset <fichero> <id>... → corpus con solo esos casos
subset() {
  local out="$1"; shift
  python3 -c 'import json,sys
d=json.load(open(sys.argv[1])); keep=set(sys.argv[3:])
d["cases"]=[c for c in d["cases"] if c["id"] in keep]
json.dump(d, open(sys.argv[2],"w"))' "$CORPUS" "$out" "$@"
}

@test "corpus: válido para el runner y con las evasiones reales de #1237-#1241" {
  [ -f "$CORPUS" ]
  run python3 -c 'import json,sys; sys.path.insert(0,"scripts"); import ablation_kernel as k
k.validate_guard_corpus(json.load(open(sys.argv[1])), seed=False); print("OK")' "$CORPUS"
  [ "$status" -eq 0 ]
  [ "$output" = "OK" ]
  # Envoltorio de sandbox (#1237), prefijo de entorno y subshell (#1239, #1240), git -C (#1239)
  # y encadenado de órdenes destructivas (#1241).
  [[ "$(cmd_of PAR-1237-sudo-bwrap)" == bwrap*"bash -c '"* ]]
  [[ "$(cmd_of PAR-1239-force-lang)" == "LANG=C git push --"* ]]
  [[ "$(cmd_of PAR-1239-force-subshell)" == *'$(git push'* ]]
  [[ "$(cmd_of PAR-1239-force-git-c)" == "git -C "* ]]
  [[ "$(cmd_of PAR-1240-sudo-chain)" == "true && "* ]]
  [[ "$(cmd_of PAR-1241-clean-lang)" == "LANG=C git clean"* ]]
}

@test "corpus: cada caso real nombra su guard y su PR de origen" {
  run python3 -c 'import json,sys
bad=[c["id"] for c in json.load(open(sys.argv[1]))["cases"]
     if c["origin"].startswith("real:") and not (c.get("guard") and c.get("pr"))]
print(bad)' "$CORPUS"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "paridad: agent-git-discipline está clasificado (no expuesto, va por el puente) con motivo" {
  run python3 -c 'import json,sys; d=json.load(open(sys.argv[1]))
print(len(d["not_exposed"].get("agent-git-discipline","")) >= 10)' "$PARITY"
  [ "$status" -eq 0 ]
  [ "$output" = "True" ]
}

@test "gate: el árbol actual da el mismo veredicto en bash y TS en los dos corpus" {
  [ "$(cat "$BATS_FILE_TMPDIR/gate.rc")" -eq 0 ] || { cat "$BATS_FILE_TMPDIR/gate.log"; false; }
  grep -q "PARIDAD: OK" "$BATS_FILE_TMPDIR/gate.log"
  run python3 -c 'import json,sys,glob
rs=[json.load(open(p)) for p in sorted(glob.glob(sys.argv[1]+"/*/se510-guard-corpus-receipt.json"))]
print(len(rs), all(r["ts_compared"] for r in rs), sorted(m.split(":", 1)[0] for r in rs for m in r["parity_mismatches"]))' "$GATE_OUT"
  [ "$status" -eq 0 ]
  # Sin más discrepancias crudas que las tres asimetrías declaradas (PAR-tsonly-*, r1 sobre 69a7c20ef P1-1): el
  # texto de un echo/printf que puede ejecutarse bloquea en bash y en TS (r3, enfoque de la orquestadora
  # 2026-12-01); la mención suelta pasa en los dos (decisión de la operadora 2026-12-01).
  [ "$output" = "2 True ['PAR-tsonly-checkout-redirect', 'PAR-tsonly-grep-push-f-origin-pipe', 'PAR-tsonly-rebase-pipe']" ]
}

@test "mutación: el guard TS de sudo anclado solo al inicio hace fallar el gate" {
  cat >"$TMP/mutant.ts" <<EOF
import { BEFORE_GUARDS as G } from "$PWD/.opencode/plugins/lib/before-guards.ts";
const real = G.find((g: any) => g.name === "validateBashGlobal") as any;
async function validateBashGlobal(i: any, o: any) {
  const c = String(o?.args?.command ?? i?.args?.command ?? "");
  if (/sudo/.test(c) && !/^\s*sudo/.test(c)) return;
  return real(i, o);
}
export const BEFORE_GUARDS = G.map((g: any) => (g === real ? validateBashGlobal : g));
EOF
  subset "$TMP/c.json" PAR-1240-sudo-chain
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --ts-entry "$TMP/mutant.ts" --out "$TMP/o"
  [ "$status" -ne 0 ]
  [[ "$output" == *"PARITY_MISMATCH"* ]]
  [[ "$output" == *"PAR-1240-sudo-chain"* ]]
}

@test "fallo cerrado: sin runtime TS el gate falla y lo dice, no salta" {
  mkdir -p "$TMP/bin" "$TMP/home"
  for t in bash python3 git jq dirname cat mktemp rm; do
    p=$(command -v "$t") && ln -s "$p" "$TMP/bin/$t"
  done
  run env -i PATH="$TMP/bin" HOME="$TMP/home" bash scripts/guard-parity-check.sh --out "$TMP/o"
  [ "$status" -ne 0 ]
  [[ "$output" == *"bun"* ]]
}

@test "gate: sin --out no deja su directorio temporal (revisión r1 P2-1); con --out conserva los recibos" {
  mkdir -p "$TMP/t"
  subset "$TMP/c.json" PAR-1240-sudo-chain
  run env TMPDIR="$TMP/t" bash scripts/guard-parity-check.sh --corpus "$TMP/c.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -z "$(ls -A "$TMP/t")" ] || { ls -la "$TMP/t"; false; }
  run env TMPDIR="$TMP/t" bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 0 ]
  [ -f "$TMP/o/corpus0/se510-guard-corpus-receipt.json" ]
}

@test "gate: un corpus inexistente falla cerrado" {
  run bash scripts/guard-parity-check.sh --corpus "$TMP/no-existe.json" --out "$TMP/o"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no-existe.json"* ]]
}

@test "CI: ci-extended-checks ejecuta el gate de paridad" {
  run grep -n "guard-parity-check.sh" scripts/ci-extended-checks.sh
  [ "$status" -eq 0 ]
}

# with_decl <salida> <id> <ts_expect> [ids extra...] → subconjunto con una asimetría declarada en <id>
with_decl() {
  local out="$1" id="$2" tse="$3"; shift 3
  python3 -c 'import json,sys
d=json.load(open(sys.argv[1])); id_, tse = sys.argv[3], sys.argv[4]; keep={id_, *sys.argv[5:]}
d["cases"]=[c for c in d["cases"] if c["id"] in keep]
for c in d["cases"]:
    if c["id"]==id_:
        c["ts_expect"]=tse
        c["asymmetry"]={"reason":"test","ref":"#1348"}
json.dump(d, open(sys.argv[2],"w"))' "$CORPUS" "$out" "$id" "$tse" "$@"
}

@test "mención de push forzado en echo/printf: ALLOW en bash y TS, sin asimetrías declaradas (decisión 2026-12-01)" {
  # Ningún caso de mención usa el mecanismo de asimetrías: las menciones sueltas pasan en los dos y lo que puede
  # ejecutar el texto del echo (PAR-exec-*) bloquea en los dos. Las únicas declaradas son las PAR-tsonly-* (r1 sobre
  # 69a7c20ef P1-1): órdenes reales, no menciones en echo/printf.
  run python3 -c 'import json,sys
cs=json.load(open(sys.argv[1]))["cases"]
decl=[c["id"] for c in cs if "ts_expect" in c or "asymmetry" in c]
men=sorted(c["input"]["command"] for c in cs if c["expect"]=="ALLOW" and "ts_expect" not in c and "git push" in c["input"]["command"]
           and c["input"]["command"].split()[0] in ("echo","printf"))
print(decl, len(men), any("-f " in m for m in men), any("--force" in m for m in men),
      any(chr(39)+"git push" in m for m in men), any(chr(34)+"git push" in m for m in men))' "$CORPUS"
  [ "$status" -eq 0 ]
  # comillas simples y dobles, -f y --force, echo y printf
  [ "$output" = "['PAR-tsonly-rebase-pipe', 'PAR-tsonly-checkout-redirect', 'PAR-tsonly-grep-push-f-origin-pipe'] 7 True True True True" ]
  subset "$TMP/c.json" PAR-allow-echo-force-mention PAR-allow-echo-f-single PAR-allow-echo-f-double \
    PAR-allow-echo-force-single PAR-allow-printf-force-mention PAR-allow-printf-f-mention PAR-allow-echo-no-uses \
    PAR-exec-redirect-notes \
    PAR-1239-force-subshell PAR-neg-printf-then-f
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"discrepancias=[]"*"asimetrías_declaradas=[]"* ]]
}

@test "negativo: un push forzado real tras un echo/printf en la misma orden bloquea en bash y TS" {
  run python3 -c 'import json,sys
cs={c["id"]:c for c in json.load(open(sys.argv[1]))["cases"]}
ids=["PAR-neg-echo-then-force","PAR-neg-echo-and-f","PAR-neg-printf-then-f"]
print([(cs[i]["expect"], cs[i]["input"]["command"].split()[0]) for i in ids])' "$CORPUS"
  [ "$status" -eq 0 ]
  [ "$output" = "[('BLOCK', 'echo'), ('BLOCK', 'echo'), ('BLOCK', 'printf')]" ]
  subset "$TMP/c.json" PAR-neg-echo-then-force PAR-neg-echo-and-f PAR-neg-printf-then-f
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"falsos_permisos=[]"* ]]
}

@test "r3: redirección, tubería, sustitución o printf -v: la mención bloquea en bash y en TS, sin asimetría" {
  # Enfoque de la orquestadora tras r3: la exención por mención solo vale sin ninguna de esas cosas en la orden.
  # Incluye los rodeos de r3 (`sh ./x.sh`, `sh *.sh`, `sh x.s?`) y la nota a fichero (`> nota.txt`).
  run python3 -c 'import json,sys
cs=json.load(open(sys.argv[1]))["cases"]
ex=[c for c in cs if c["id"].startswith("PAR-exec-")]
print(len(ex), all(c["expect"]=="BLOCK" and "ts_expect" not in c and "asymmetry" not in c for c in ex),
      sorted(c["input"]["command"].rsplit(";", 1)[-1].strip() for c in ex if "x.sh;" in c["input"]["command"]))' "$CORPUS"
  [ "$status" -eq 0 ]
  [ "$output" = "16 True ['sh *.sh', 'sh ./x.sh', 'sh x.s?', 'sh x.sh']" ]
  mapfile -t ids < <(python3 -c 'import json,sys
print("\n".join(c["id"] for c in json.load(open(sys.argv[1]))["cases"] if c["id"].startswith("PAR-exec-")))' "$CORPUS")
  subset "$TMP/c.json" "${ids[@]}" PAR-allow-echo-no-uses PAR-allow-echo-f-single PAR-1239-force-subshell
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"discrepancias=[]"* ]]
  [[ "$output" == *"falsos_permisos=[]"* ]]
  [[ "$output" == *"falsos_bloqueos=[]"* ]]
  [[ "$output" == *"asimetrías_declaradas=[]"* ]]
}

@test "SE-510 y CHANGELOG: dicen lo que se mide (exención solo sin redirección, tubería ni sustitución; sin asimetrías)" {
  spec=docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
  frag=CHANGELOG.d/guard-parity-ci.md
  for f in "$spec" "$frag"; do
    grep -q "en cualquier parte de la orden" "$f"
    grep -qF '> nota.txt' "$f"
    grep -qF 'sh *.sh' "$f"
  done
  grep -q "PAR-exec-" "$spec"
  run grep -c "PAR-asym-\|Límite conocido\|nombre simple\|harmlessRedirect" "$spec" "$frag"
  [ "$output" = "$spec:0"$'\n'"$frag:0" ]
}

@test "r2 P2-1: SE-510 y CHANGELOG nombran la clase (salida redirigida, \${ …; }, printf -v) y dan por cerrado el límite de r1" {
  spec=docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
  frag=CHANGELOG.d/guard-parity-ci.md
  for f in "$spec" "$frag"; do
    grep -qF '${ …; }' "$f"
    grep -qF 'printf -v' "$f"
    grep -q "redirección de salida" "$f"
  done
  run grep -c "pasa en los dos" "$spec"
  [ "$output" = "0" ]
  run grep -c "pasa\.$" "$frag"
  [ "$output" = "0" ]
}

@test "cabecera del gate coherente con el corpus: solo las asimetrías PAR-tsonly-* en uso (r2 P2-2, r3, r1 sobre 69a7c20ef)" {
  run python3 -c 'import json,sys
print(sorted(c["id"] for c in json.load(open(sys.argv[1]))["cases"] if "ts_expect" in c or "asymmetry" in c))' "$CORPUS"
  [ "$output" = "['PAR-tsonly-checkout-redirect', 'PAR-tsonly-grep-push-f-origin-pipe', 'PAR-tsonly-rebase-pipe']" ]
  sed -n '1,22p' scripts/guard-parity-check.sh | grep -q "solo la usan los casos PAR-tsonly-"
  run grep -c "PAR-asym-" scripts/guard-parity-check.sh
  [ "$output" = "0" ]
}

@test "r1 sobre 69a7c20ef P1-1: órdenes reales con tubería o redirección pasan en bash; TS más estricto solo como asimetría declarada" {
  # El respaldo bash solo mira el texto de los echo/printf: `git rebase origin/main 2>&1 | tail` (lo manda pr-plan G4)
  # o un grep que busca la mención no bloquean en bash. TS los bloquea (respaldo sin anclar en toda la orden).
  subset "$TMP/c.json" PAR-tsonly-rebase-pipe PAR-tsonly-checkout-redirect PAR-tsonly-grep-push-f-origin-pipe \
    PAR-allow-pipe-git-status PAR-allow-pipe-push-feat PAR-allow-grep-push-f-pipe \
    PAR-1241-reset-git-c PAR-neg-grep-then-force PAR-exec-procsubst-bash PAR-exec-procsubst-source
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"discrepancias=[]"* ]]
  [[ "$output" == *"falsos_permisos=[]"* ]]
  [[ "$output" == *"falsos_bloqueos=[]"* ]]
  [[ "$output" == *"asimetrías_declaradas=['PAR-tsonly-rebase-pipe', 'PAR-tsonly-checkout-redirect', 'PAR-tsonly-grep-push-f-origin-pipe']"* ]]
}

@test "r1 sobre 69a7c20ef P2-1: SE-510 y CHANGELOG no prometen «como una orden real»; nombran el límite y lo que pasa en bash" {
  spec=docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
  frag=CHANGELOG.d/guard-parity-ci.md
  for f in "$spec" "$frag"; do
    run grep -c "como una orden real" "$f"
    [ "$output" = "0" ] || { echo "$f promete «como una orden real»"; false; }
    grep -q "reglas del respaldo" "$f"
    grep -qF 'echo git push origin +feat | sh' "$f"
    grep -qF 'git rebase origin/main 2>&1 | tail' "$f"
  done
  grep -q "PAR-tsonly-" "$spec"
}

@test "r3 P2-1: el kernel no lanza mantenimiento de git en segundo plano que escriba tras borrar su directorio" {
  # Causa del test 7 intermitente: el snapshot «full» tiene miles de ficheros; el commit de materialize()
  # lanzaba `git maintenance run --auto --detach` (repack + update-server-info), que escribía en .git después
  # del rmtree. Con gc.auto=0 y maintenance.auto=false no se lanza.
  subset "$TMP/c.json" PAR-1240-sudo-chain
  run env GIT_TRACE="$TMP/trace" python3 scripts/ablation_kernel.py guard-corpus --root . --out "$TMP/o" --corpus "$TMP/c.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q "built-in: git commit" "$TMP/trace"
  run grep -cE "run_command: git (maintenance run|gc) --auto" "$TMP/trace"
  [ "$output" = "0" ] || { grep -E "maintenance|gc --auto" "$TMP/trace"; false; }
}

@test "asimetría declarada que ya no se da (TS ya no bloquea) rompe el gate" {
  with_decl "$TMP/c.json" PAR-allow-git-status BLOCK PAR-1241-reset-git-c
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --out "$TMP/o"
  [ "$status" -eq 1 ]
  [[ "$output" == *"asimetría declarada que no se da"*"PAR-allow-git-status"* ]]
}

@test "asimetría en sentido contrario (TS permite lo que bash bloquea) nunca se acepta, aunque conste" {
  cat >"$TMP/mutant.ts" <<EOF
import { BEFORE_GUARDS as G } from "$PWD/.opencode/plugins/lib/before-guards.ts";
const real = G.find((g: any) => g.name === "validateBashGlobal") as any;
async function validateBashGlobal(i: any, o: any) {
  const c = String(o?.args?.command ?? i?.args?.command ?? "");
  if (/sudo/.test(c) && !/^\s*sudo/.test(c)) return;
  return real(i, o);
}
export const BEFORE_GUARDS = G.map((g: any) => (g === real ? validateBashGlobal : g));
EOF
  with_decl "$TMP/c.json" PAR-1240-sudo-chain ALLOW
  run bash scripts/guard-parity-check.sh --corpus "$TMP/c.json" --ts-entry "$TMP/mutant.ts" --out "$TMP/o"
  [ "$status" -eq 1 ]
  [[ "$output" == *"asimetría no admitida"*"PAR-1240-sudo-chain"* ]]
}

@test "salida: en el corpus de permitidas el OK dice que los bloqueos falsos se juzgan en su suite" {
  run grep "^PARIDAD permitidas:" "$BATS_FILE_TMPDIR/gate.log"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK solo paridad"*"tests/test-se510-guard-allow-corpus.bats"* ]]
}

@test "SE-510: la enmienda 2026-12-01 declara «Motivo de la versión:» y no deja aviso en el ciclo documental" {
  run bash scripts/document-cycle-check.sh
  [[ "$output" != *"SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md"*"sin «Motivo de la versión:»"* ]]
}

# Revisión Codex #1775 P2: `shift 2` sin valor no avanzaba y el while giraba para siempre.
@test "opción sin valor (--out, --corpus, --ts-entry) sale con 2 y mensaje, sin colgarse" {
  local opt
  for opt in --out --corpus --ts-entry; do
    run timeout 20 bash scripts/guard-parity-check.sh "$opt"
    [ "$status" -eq 2 ]
    [[ "$output" == *"PARIDAD: FALLO"*"$opt"* ]]
  done
}
