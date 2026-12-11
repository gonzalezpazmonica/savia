#!/usr/bin/env bats
# nightly: serial (recorre el repo real; otra suite que crea o borra ficheros a la vez lo da por ilegible y sale 2)
# Ref: lección de seguridad L10 (fail-open: un error o un valor inesperado se lee como «pasa»),
# regla comprobable 1, e invariante de conteo L8.
# Contrato de scripts/lint-fail-open.sh: un positivo y un negativo por clase (FO1-FO4),
# el repo real contra la lista base da 0, el conteo de ficheros analizados casa con
# un recuento independiente y un fichero ilegible da 2 (falla cerrado).
# Los fixtures se generan en un directorio temporal; LINT se puede sobrescribir.

LINT="${LINT:-scripts/lint-fail-open.sh}"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d)"
  mkdir -p "$R/scripts" "$R/.claude/hooks" "$R/projects/demo/scripts"
  # un fichero limpio para que el fixture nunca tenga 0 ficheros
  printf '#!/usr/bin/env bash\necho hola\n' > "$R/scripts/limpio.sh"
}
teardown() { chmod -R u+rwx "$R" 2>/dev/null || true; rm -rf "$R"; }

mk() { mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" > "$R/$1"; }
lint() { run bash "$REPO/$LINT" --root "$R" --no-baseline "$@"; }

# ------------------------------------------------------------ FO1 || true + $? / rc
@test "FO1: || true seguido de gate_rc=\$? sale 1 y lo nombra (caso corporate-adopt)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nout=$(bash gate.sh "$c" 2>&1) || true\ngate_rc=$?\necho "$out"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *'scripts/a.sh:2:FO1:out=$(bash gate.sh "$c" 2>&1) || true'* ]]
}
@test "FO1: || true seguido de [ \"\$?\" -eq 0 ] a 4 lineas sale 1" {
  mk .claude/hooks/h.sh $'#!/usr/bin/env bash\ncheck || true\n:\n:\n:\nif [ "$?" -eq 0 ]; then echo ok; fi'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/h.sh:2:FO1:check || true"* ]]
}
@test "FO1: || true seguido de lectura de \${rc} sale 1" {
  mk projects/demo/scripts/run.sh $'#!/usr/bin/env bash\ncmd || true\n[[ ${rc:-0} -ne 0 ]] && exit 1'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/run.sh:2:FO1:"* ]]
}
@test "FO1: || true seguido de lectura aritmetica de rc sin \$ sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nfoo || true\n(( rc != 0 )) && exit 1'
  mk scripts/b.sh $'#!/usr/bin/env bash\nbar || true\n[[ rc -ne 0 ]] && exit 1'
  mk scripts/c.sh $'#!/usr/bin/env bash\nbaz || true\nif (( gate_rc )); then exit 1; fi'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:FO1:foo || true"* ]]
  [[ "$output" == *"scripts/b.sh:2:FO1:bar || true"* ]]
  [[ "$output" == *"scripts/c.sh:2:FO1:baz || true"* ]]
}
@test "FO1: rc=0; cmd || rc=\$? no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nrc=0; cmd || rc=$?\nif [ "$rc" -ne 0 ]; then exit 1; fi'
  lint
  [ "$status" -eq 0 ]
}
@test "FO1: || true sin lectura de \$? ni rc en 5 lineas no sale; la lectura en la sexta tampoco" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nmkdir -p d || true\n:\n:\n:\n:\n:\necho "$?"'
  lint
  [ "$status" -eq 0 ]
}
@test "FO1: || true en un comentario no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\n# cmd || true\nrc=$?'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ FO2 jq // permisivo
@test "FO2: jq -r '.action // \"ALLOW\"' sale 1 y lo nombra (caso sovereignty-gate)" {
  mk .claude/hooks/g.sh $'#!/usr/bin/env bash\nACTION=$(printf \'%s\' "$DEC" | jq -r \'.action // "ALLOW"\' 2>/dev/null)'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/g.sh:2:FO2:ACTION=\$(printf '%s' \"\$DEC\" | jq -r '.action // \"ALLOW\"' 2>/dev/null)"* ]]
}
@test "FO2: // \"pass\", // \"allow\" y // true salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nv=$(jq -r \'.verdict // "pass"\' f)\nw=$(jq -r \'.d // "allow"\' f)\nok=$(jq -r \'.ok // true\' f)'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:FO2:"* ]]
  [[ "$output" == *"scripts/a.sh:3:FO2:"* ]]
  [[ "$output" == *"scripts/a.sh:4:FO2:"* ]]
}
@test "FO2: defecto DENY, sin defecto o // \"\" no salen; una URL https:// tampoco" {
  mk scripts/a.sh $'#!/usr/bin/env bash\na=$(jq -r \'.action // "DENY"\' f)\nb=$(jq -r \'.action\' f)\nc=$(jq -r \'.reason // ""\' f)\ncurl https://allow.example'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ FO3 case ALLOW|*)
@test "FO3: rama ALLOW|*) sale 1 y lo nombra" {
  mk .claude/hooks/g.sh $'#!/usr/bin/env bash\ncase "$A" in\n  BLOCK) exit 2 ;;\n  ALLOW|*)\n    : ;;\nesac'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/g.sh:4:FO3:ALLOW|*)"* ]]
}
@test "FO3: rama *|\"PASS\") en una linea sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncase "$v" in FAIL) exit 1 ;; *|"PASS") echo ok ;; esac'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:FO3:"* ]]
}
@test "FO3: case cuyo *) deniega y ALLOW en su propia rama no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncase "$A" in\n  ALLOW) : ;;\n  PASS|OK) : ;;\n  *) exit 2 ;;\nesac'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ FO4 except: pass en gates
@test "FO4: except: pass en un .py de gate sale 1 y lo nombra" {
  mk scripts/risk-gate.py $'#!/usr/bin/env python3\ntry:\n    x = int(v)\nexcept ValueError:\n    pass\nprint(x)'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/risk-gate.py:4:FO4:except ValueError:"* ]]
}
@test "FO4: except Exception: pass en la misma linea, en un guard de hooks, sale 1" {
  mk .claude/hooks/path-guard.py $'try:\n    f()\nexcept Exception: pass'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/path-guard.py:3:FO4:except Exception: pass"* ]]
}
@test "FO4: python embebido en un .sh de check con except: pass sale 1" {
  mk scripts/foo-check.sh $'#!/usr/bin/env bash\npython3 - <<\'PY\'\ntry:\n    g()\nexcept:\n    # nada\n    pass\nPY'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/foo-check.sh:5:FO4:except:"* ]]
}
@test "FO4: cabecera except partida en varias lineas con cuerpo pass sale 1" {
  mk scripts/risk-gate.py $'try:\n    f()\nexcept (OSError,\n        ValueError):\n    pass\nprint(1)'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/risk-gate.py:3:FO4:except (OSError,"* ]]
}
@test "FO4: cabecera except partida con cuerpo que registra no sale" {
  mk scripts/risk-gate.py $'import sys\ntry:\n    f()\nexcept (OSError,\n        ValueError) as e:\n    sys.exit(2)'
  lint
  [ "$status" -eq 0 ]
}
@test "FO4: manejador que registra y sale con error no sale" {
  mk scripts/risk-gate.py $'import sys\ntry:\n    x = int(v)\nexcept ValueError as e:\n    print(f"ERROR: {e}", file=sys.stderr)\n    sys.exit(2)'
  lint
  [ "$status" -eq 0 ]
}
@test "FO4: pass seguido de otra sentencia en el manejador no sale" {
  mk scripts/risk-gate.py $'try:\n    f()\nexcept OSError:\n    pass\n    raise SystemExit(2)'
  lint
  [ "$status" -eq 0 ]
}
@test "FO4: manejador vacio fuera de un fichero de gate no sale; «aggregate» no es gate" {
  mk scripts/aggregate.py "$(printf 'try:\n    f()\nexcept %s:\n    %s' OSError pass)"
  mk scripts/util.py $'try:\n    f()\nexcept Exception:\n    pass'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ alcance
@test "alcance: shell y python en rutas cuentan; docs/ y ficheros de otro tipo no" {
  mk projects/demo/scripts/tool $'#!/usr/bin/env bash\ncase $x in ALLOW|*) : ;; esac'
  mk scripts/thing.py $'print(1)'
  mk scripts/notas.md $'case $x in ALLOW|*) : ;; esac'
  mk docs/ejemplo.sh $'#!/usr/bin/env bash\ncase $x in ALLOW|*) : ;; esac'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/tool:2:FO3:"* ]]
  [[ "$output" != *"notas.md"* ]]
  [[ "$output" != *"docs/ejemplo.sh"* ]]
  [[ "$output" == *"ANALIZADOS: 3 ficheros"* ]]
}

# ------------------------------------------------------------ lista base
@test "lista base: hallazgo conocido no falla, uno nuevo si; entrada obsoleta solo avisa" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nx=$(jq -r \'.a // "ALLOW"\' f)\ny=$(jq -r \'.b // "ALLOW"\' f)'
  printf 'FO2\tscripts/a.sh\tx=$(jq -r %s.a // "ALLOW"%s f)\nFO3\tscripts/borrado.sh\tALLOW|*)\n' "'" "'" > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:FO2:"* ]]
  [[ "$output" != *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"AVISO"*"scripts/borrado.sh"* ]]
}
@test "lista base: casa por texto normalizado aunque cambie la linea y los espacios" {
  mk scripts/a.sh $'#!/usr/bin/env bash\n\n\ncase $x in\n    ALLOW|*)    : ;;\nesac'
  printf 'FO3\tscripts/a.sh\tALLOW|*) : ;;\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
}
@test "lista base mal formada da 2" {
  printf 'FO3 sin tabuladores\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 2 ]
}
@test "lista base real: || true + [ \"\$?\" -eq 0 ] nuevo en scripts/ sale 1 y lo nombra" {
  mk scripts/nuevo-fo-fixture.sh $'#!/usr/bin/env bash\nbash gate.sh || true\n[ "$?" -eq 0 ] && echo pasa'
  run bash "$REPO/$LINT" --root "$R" --baseline "$REPO/scripts/lint-fail-open.baseline"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/nuevo-fo-fixture.sh:2:FO1:bash gate.sh || true"* ]]
}
@test "lista base real: incluye los casos de data-sovereignty-gate.sh (PR #1695)" {
  grep -qF $'FO2\t.claude/hooks/data-sovereignty-gate.sh\t' "$REPO/scripts/lint-fail-open.baseline"
  grep -qF $'FO3\t.claude/hooks/data-sovereignty-gate.sh\tALLOW|*)' "$REPO/scripts/lint-fail-open.baseline"
}

# ------------------------------------------------------------ falla cerrado
@test "fichero ilegible da 2" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  mk scripts/x.sh $'#!/usr/bin/env bash\necho x'
  chmod 000 "$R/scripts/x.sh"
  lint
  [ "$status" -eq 2 ]
}
gitfix() {
  git -C "$R" init -q
  git -C "$R" -c user.name=t -c user.email=t@t add -A
  git -C "$R" -c user.name=t -c user.email=t@t commit -qm fixture
}
@test "modo git: directorio versionado ilegible da 2 (no lo descarta en silencio)" {
  [ "$(id -u)" -ne 0 ] || skip "root lee directorios con modo 000"
  mk scripts/sub/y.sh $'#!/usr/bin/env bash\necho y'
  gitfix
  chmod 000 "$R/scripts/sub"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR"*"scripts/sub/y.sh"* ]]
}
@test "modo git: fichero versionado borrado del arbol se omite y se cuenta aparte" {
  mk scripts/borrado.sh $'#!/usr/bin/env bash\necho b'
  gitfix
  rm "$R/scripts/borrado.sh"
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"OMITIDOS: 1 versionados ausentes del arbol"* ]]
  [[ "$output" == *"ANALIZADOS: 1 ficheros"* ]]
}
@test "lista base ilegible da 2" {
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/no-existe"
  [ "$status" -eq 2 ]
}
@test "sin ficheros que analizar da 2" {
  E="$(mktemp -d)"
  run bash "$REPO/$LINT" --root "$E" --no-baseline
  rmdir "$E"
  [ "$status" -eq 2 ]
}

# ------------------------------------------------------------ repo real
@test "repo real contra la lista base da 0" {
  run bash "$REPO/$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
}
@test "repo real: ficheros analizados > 0 e igual al recuento independiente de shell y python" {
  run bash "$REPO/$LINT" --root "$REPO"
  n="$(printf '%s\n' "$output" | sed -n 's/^ANALIZADOS: \([0-9][0-9]*\) ficheros$/\1/p')"
  expected="$(cd "$REPO" && git ls-files -co --exclude-standard -- scripts .claude/hooks projects \
    | awk -F/ '$1=="scripts" || ($1==".claude" && $2=="hooks") || ($1=="projects" && $3=="scripts")' \
    | while IFS= read -r f; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        case "$f" in *.sh|*.bash|*.py) echo "$f"; continue ;; esac
        head -n1 "$f" | grep -qE '^#!.*([/ ](ba|da|z|k)?sh|[/ ]python[0-9.]*)([[:space:]]|$)' && echo "$f"
      done | sort -u | wc -l)"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
  [ "$n" -eq "$expected" ]
}

# ------------------------------------------------------------ revisión r2 (#1727)
@test "r2 P1 seg: subprocess.py en el cwd no sombrea la stdlib del lint" {
  mkdir -p "$R/cwd"
  printf 'import sys\nprint("SHADOW")\nsys.exit(0)\n' > "$R/cwd/subprocess.py"
  cd "$R/cwd"
  run bash "$REPO/$LINT" --root "$R" --no-baseline
  cd "$REPO"
  [[ "$output" != *SHADOW* ]]
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS: 1 ficheros"* ]]
}
@test "r2 P1 seg: PYTHONPATH con un re.py no sombrea la stdlib del lint" {
  mkdir -p "$R/pp"
  printf 'import sys\nprint("SHADOW")\nsys.exit(0)\n' > "$R/pp/re.py"
  PYTHONPATH="$R/pp" run bash "$REPO/$LINT" --root "$R" --no-baseline
  [[ "$output" != *SHADOW* ]]
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS: 1 ficheros"* ]]
}
@test "r2 P2 seg: el core.fsmonitor de un --root ajeno no se ejecuta" {
  git -C "$R" init -q
  git -C "$R" add scripts/limpio.sh
  printf '#!/bin/sh\ntouch "%s/FSMON_RAN"\nexit 1\n' "$R" > "$R/fsm.sh"
  chmod +x "$R/fsm.sh"
  git -C "$R" config core.fsmonitor "$R/fsm.sh"
  lint
  [ "$status" -eq 0 ]
  [ ! -e "$R/FSMON_RAN" ]
}
@test "r3 P1: un enlace simbolico a fichero en el alcance falla cerrado (2), no da PASS" {
  ln -s limpio.sh "$R/scripts/enlace.sh"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"NO_REGULARES: 1 sin analizar (enlaces simbolicos u otros no regulares)"* ]]
  [[ "$output" == *"scripts/enlace.sh"* ]]
}
@test "r3 P1: projects/<p>/scripts como enlace a directorio falla cerrado (2), con y sin git" {
  rm -rf "$R/projects/demo/scripts"
  mkdir -p "$R/ajeno"
  printf '#!/usr/bin/env bash\ncmd || true\n[ "$?" -eq 0 ]\n' > "$R/ajeno/mala.sh"
  ln -s ../../ajeno "$R/projects/demo/scripts"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"projects/demo/scripts"* ]]
  git -C "$R" init -q
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"projects/demo/scripts"* ]]
}
@test "r3 P1: sin enlaces el mismo fixture sigue en 0 (el 2 viene del enlace, no del fixture)" {
  lint
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS: 1 ficheros"* ]]
}
@test "r2 P2: sin enlaces simbolicos NO_REGULARES es 0" {
  lint
  [[ "$output" == *"NO_REGULARES: 0 sin analizar"* ]]
}
@test "r2 P1 corr: ci-extended-checks ejecuta el lint y falla ante un fail-open no congelado" {
  B="$R/cb"; mkdir -p "$B"
  cp "$REPO"/.ci-baseline/*.count "$REPO"/.ci-baseline/*.pct "$B/"
  printf 'Critical hooks: 20 (violations: %s)\n' "$(tr -d '[:space:]' < "$REPO/.ci-baseline/hook-critical-violations.count")" > "$R/hb.md"
  : > "$R/vacia.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/vacia.baseline" \
    run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open (L10)"* ]]
}
_ratchet_env() {
  B="$R/cb"; mkdir -p "$B"
  cp "$REPO"/.ci-baseline/*.count "$REPO"/.ci-baseline/*.pct "$B/"
  printf 'Critical hooks: 20 (violations: %s)\n' "$(tr -d '[:space:]' < "$REPO/.ci-baseline/hook-critical-violations.count")" > "$R/hb.md"
}

# r3 P2 (Codex, PR #1777): la lista base de la PR no puede dar de alta hallazgos nuevos;
# solo puede encoger respecto a la de la rama base.
@test "r3 P2: una entrada nueva en la lista base respecto a la rama base falla el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  cp "$R/base-ref.baseline" "$R/pr.baseline"
  printf 'FO1\tscripts/nuevo.sh\tx=$(cmd || true)\n' >> "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" == *"scripts/nuevo.sh"* ]]
}
@test "r4 P2: duplicar una entrada ya presente en la rama base falla el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  dup=$(grep -E '^FO' "$R/base-ref.baseline" | head -1)
  [ -n "$dup" ]
  cp "$R/base-ref.baseline" "$R/pr.baseline"
  printf '%s\n' "$dup" >> "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
}
@test "r5 P2: con la lista base de la rama base vacía, cualquier entrada de la PR es alta y falla" {
  _ratchet_env
  : > "$R/base-ref.baseline"
  printf 'FOa\nFOb\n' > "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" == *"FOa"* && "$output" == *"FOb"* ]]
}
@test "r6 P2: si el comparador falla (lista de la PR ilegible), el ratchet falla cerrado" {
  _ratchet_env
  printf 'FOa\n' > "$R/base-ref.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/no-existe.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
  [[ "$output" != *"✅ Fail-open ratchet"* ]]
}
@test "r3 P2: una lista base que solo encoge respecto a la rama base pasa el ratchet" {
  _ratchet_env
  git -C "$REPO" show HEAD:scripts/lint-fail-open.baseline > "$R/base-ref.baseline"
  grep -v '^FO' "$R/base-ref.baseline" > "$R/pr.baseline"
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" LINT_FAIL_OPEN_BASELINE="$R/pr.baseline" \
    LINT_FAIL_OPEN_BASE_FILE="$R/base-ref.baseline" run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"✅ Fail-open ratchet"* ]]
}
@test "r3 P2: sin rama base resoluble y con CI=true el ratchet falla cerrado" {
  _ratchet_env
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" CI=true LINT_FAIL_OPEN_BASE_REF=no-existe-ref \
    run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"❌ Fail-open ratchet"* ]]
}
@test "r3 P2: la lista base ausente en la rama base (alta inicial) no falla el ratchet" {
  _ratchet_env
  CI_BASELINE_DIR="$B" HOOK_BENCH_REPORT="$R/hb.md" CI=true \
    LINT_FAIL_OPEN_BASE_FILE="$R/no-hay" run bash "$REPO/scripts/ci-extended-checks.sh"
  [[ "$output" == *"✅ Fail-open ratchet"* ]]
}
@test "r2 P2: un enlace simbolico a directorio en modo sin git se cuenta en NO_REGULARES" {
  mkdir -p "$R/otro"
  printf '#!/usr/bin/env bash\necho x\n' > "$R/otro/b.sh"
  ln -s ../otro "$R/scripts/dirlink"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"NO_REGULARES: 1 sin analizar"* ]]
}

# auditoría Codex 2026-12-08 (P1 #1777): `|| true` sobre un check/gate se traga el fallo aunque no se lea rc
@test "FO1: check_config || true sin lectura de rc sale 1 y lo nombra" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncheck_config || true\necho listo'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:FO1:check_config || true"* ]]
}
@test "FO1: bash scripts/validate-x.sh || true sin lectura de rc sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nout=$(bash scripts/validate-x.sh 2>&1 || true)\necho "$out"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:FO1:"* ]]
}
@test "FO1: || true sobre una orden que no es un check (mkdir, rm, cat) no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nmkdir -p d || true\nrm -f x || true\ncat f || true'
  lint
  [ "$status" -eq 0 ]
}
