#!/usr/bin/env bats
# SE-468 AC5: el detector de vacuidad cubre el gate «Evals CI Gate» (workflow, no solo .bats).
# Cubre: test-auditor-engine.py --workflow-gates y su integración en validate-ci-local.sh --quick.
set -uo pipefail

ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
ENGINE="$ROOT/scripts/test-auditor-engine.py"

mkfix() { # $1 = línea de ejecución del paso decisivo; $2 = extra del paso
  F="$(mktemp -d "$BATS_TEST_TMPDIR/fx.XXXXXX")"
  mkdir -p "$F/.github/workflows" "$F/scripts" "$F/tests"
  printf 'name: Gate X\njobs:\n  j:\n    steps:\n      - name: Decide\n%s        run: %s\n      - name: Otro\n        run: echo hola\n' "${2:-}" "$1" > "$F/.github/workflows/x.yaml"
  : > "$F/scripts/chk.py"
  printf '@test "t" { run python3 scripts/chk.py; [ "$status" -eq 0 ]; }\n' > "$F/tests/t.bats"
  printf '.github/workflows/x.yaml\tGate X\tDecide\tscripts/chk.py\n' > "$F/reg.tsv"
}
scan() { python3 "$ENGINE" --workflow-gates "$F" "$F/reg.tsv"; }

@test "el gate Evals CI Gate está cubierto y sin hallazgos en el repo" {
  run python3 "$ENGINE" --workflow-gates "$ROOT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"gate": "Evals CI Gate"'* ]]
  [[ "$output" == *'"findings": []'* ]]
}

@test "--quick no lista Evals CI Gate como gate sin cobertura (falla si se quita la cobertura)" {
  run bash "$ROOT/scripts/validate-ci-local.sh" --quick
  [[ "$output" != *"Evals CI Gate (.github/workflows/evals-ci.yaml"* ]]
  [[ "$output" == *"Gates de workflow cubiertos por el detector de vacuidad"*"Evals CI Gate"* ]]
}

@test "gate sano con comprobador ejercitado: cubierto" {
  mkfix 'python3 scripts/chk.py'
  run scan
  [[ "$output" == *'"findings": []'* ]]
  [[ "$output" == *'"gate": "Gate X"'* ]]
}

@test "negativo: paso decisivo con || true es hallazgo W2" {
  mkfix 'python3 scripts/chk.py || true'
  run scan
  [[ "$output" == *'"kind": "W2"'* ]]
  [[ "$output" == *'"covered": []'* ]]
}

@test "negativo: continue-on-error en el paso decisivo es hallazgo W2" {
  mkfix 'python3 scripts/chk.py' '        continue-on-error: true
'
  run scan
  [[ "$output" == *'"kind": "W2"'* ]]
}

@test "negativo: toda forma YAML del valor verdadero de continue-on-error en el paso es W2" {
  local v
  for v in 'true # comentario' 'True' 'TRUE' '"true"' "'true'" '"true"  # c' 'true   ' '${{ true }}' '${{ github.event_name == '"'push'"' }}'; do
    mkfix 'python3 scripts/chk.py' "        continue-on-error: $v
"
    run scan
    [[ "$output" == *'"kind": "W2"'* ]] || { echo "no detectado: $v"; echo "$output"; return 1; }
    [[ "$output" == *'"covered": []'* ]] || { echo "cubierto: $v"; return 1; }
  done
}

@test "negativo: toda forma YAML del valor falso de if en el paso es W2" {
  local v
  for v in 'false # comentario' 'False' 'FALSE' '"false"' "'false'" '${{ false }} # c' '${{ false }}'; do
    mkfix 'python3 scripts/chk.py' "        if: $v
"
    run scan
    [[ "$output" == *'"kind": "W2"'* ]] || { echo "no detectado: $v"; echo "$output"; return 1; }
  done
}

@test "negativo: continue-on-error e if: false de job con comentario, comillas o mayúsculas son W2" {
  local k v
  for k in 'continue-on-error: true # c' 'continue-on-error: "True"' 'continue-on-error: TRUE' "continue-on-error: 'true'  # c" 'if: false # c' 'if: "False"' 'if: ${{ false }} # c'; do
    mkfix 'python3 scripts/chk.py'
    sed -i "s/^  j:\$/  j:\n    $k/" "$F/.github/workflows/x.yaml"
    run scan
    [[ "$output" == *'"kind": "W2"'* ]] || { echo "no detectado: $k"; echo "$output"; return 1; }
  done
}

@test "continue-on-error: false e if: true (con comentario) no enmascaran" {
  mkfix 'python3 scripts/chk.py' '        continue-on-error: false # c
        if: true # c
'
  run scan
  [[ "$output" == *'"findings": []'* ]]
}

@test "negativo: continue-on-error a nivel de job es hallazgo W2" {
  mkfix 'python3 scripts/chk.py'
  sed -i 's/^  j:$/  j:\n    continue-on-error: true/' "$F/.github/workflows/x.yaml"
  run scan
  [[ "$output" == *'"kind": "W2"'* ]]
  [[ "$output" == *'"covered": []'* ]]
}

@test "negativo: if: false a nivel de job es hallazgo W2" {
  mkfix 'python3 scripts/chk.py'
  sed -i 's/^  j:$/  j:\n    if: false/' "$F/.github/workflows/x.yaml"
  run scan
  [[ "$output" == *'"kind": "W2"'* ]]
}

@test "continue-on-error en otro job no afecta al job del gate" {
  mkfix 'python3 scripts/chk.py'
  printf '  otro:\n    continue-on-error: true\n    steps:\n      - name: Z\n        run: echo z\n' >> "$F/.github/workflows/x.yaml"
  run scan
  [[ "$output" == *'"findings": []'* ]]
}

@test "negativo: .bats que solo menciona el comprobador en un comentario es W3" {
  mkfix 'python3 scripts/chk.py'
  printf '# prueba scripts/chk.py pendiente\n@test "t" { true; }\n' > "$F/tests/t.bats"
  run scan
  [[ "$output" == *'"kind": "W3"'* ]]
  [[ "$output" == *'"covered": []'* ]]
}

@test "negativo: paso decisivo que no invoca el comprobador es W2" {
  mkfix 'echo ok'
  run scan
  [[ "$output" == *'"kind": "W2"'* ]]
}

@test "negativo: comprobador sin ningún .bats es W3" {
  mkfix 'python3 scripts/chk.py'
  : > "$F/tests/t.bats"
  run scan
  [[ "$output" == *'"kind": "W3"'* ]]
}

@test "negativo: paso decisivo inexistente es W1 (fallo cerrado)" {
  mkfix 'python3 scripts/chk.py'
  printf '.github/workflows/x.yaml\tGate X\tNoExiste\tscripts/chk.py\n' > "$F/reg.tsv"
  run scan
  [[ "$output" == *'"kind": "W1"'* ]]
}

@test "negativo: workflow cuyo name no es el gate registrado es W1" {
  mkfix 'python3 scripts/chk.py'
  printf '.github/workflows/x.yaml\tOtro Gate\tDecide\tscripts/chk.py\n' > "$F/reg.tsv"
  run scan
  [[ "$output" == *'"kind": "W1"'* ]]
}

@test "un || true en un paso que no es el decisivo no cuenta" {
  mkfix 'python3 scripts/chk.py'
  sed -i 's/echo hola/echo hola || true/' "$F/.github/workflows/x.yaml"
  run scan
  [[ "$output" == *'"findings": []'* ]]
}

@test "negativo: registro ausente es hallazgo W0 y sale con código distinto de 0 (fallo cerrado)" {
  mkfix 'python3 scripts/chk.py'
  run python3 "$ENGINE" --workflow-gates "$F" "$F/no-existe.tsv"
  [ "$status" -ne 0 ]
  [[ "$output" == *'"kind": "W0"'* ]]
  [[ "$output" == *'"covered": []'* ]]
}

@test "negativo: /dev/null como registro no es cobertura correcta" {
  run python3 "$ENGINE" --workflow-gates "$ROOT" /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *'"kind": "W0"'* ]]
}

@test "negativo: registro solo con comentarios y líneas en blanco es hallazgo W0" {
  mkfix 'python3 scripts/chk.py'
  printf '# nada\n\n' > "$F/reg.tsv"
  run scan
  [ "$status" -ne 0 ]
  [[ "$output" == *'"kind": "W0"'* ]]
}

@test "negativo: registro ilegible (sin permisos) es hallazgo W0 con mensaje claro, no traceback" {
  mkfix 'python3 scripts/chk.py'
  chmod 000 "$F/reg.tsv"
  [ ! -r "$F/reg.tsv" ] || skip "se ejecuta como root: chmod 000 no impide leer"
  run python3 "$ENGINE" --workflow-gates "$F" "$F/reg.tsv"
  chmod 644 "$F/reg.tsv"
  [ "$status" -eq 3 ]
  [[ "$output" == *'"kind": "W0"'* ]]
  [[ "$output" == *"ilegible"* ]]
  [[ "$output" != *Traceback* ]]
}

@test "negativo: registro que es un directorio es hallazgo W0, no cobertura" {
  mkfix 'python3 scripts/chk.py'
  mkdir "$F/regdir"
  run python3 "$ENGINE" --workflow-gates "$F" "$F/regdir"
  [ "$status" -eq 3 ]
  [[ "$output" == *'"kind": "W0"'* ]]
  [[ "$output" == *'"covered": []'* ]]
}

@test "validate-ci-local.sh no omite el gate cuando falta el registro" {
  fn="$(sed -n '/^check_workflow_gates()/,/^}/p' "$ROOT/scripts/validate-ci-local.sh")"
  [ -n "$fn" ]
  [[ "$fn" != *'[[ -f "$reg" ]] || return 0'* ]]
  [[ "$fn" == *'(.covered|length)'* ]]
}
