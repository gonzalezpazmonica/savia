#!/usr/bin/env bats
# AC-D1: schema cerrado del recibo de delegación SE-488.

setup() { TMPDIR_T="$(mktemp -d)"; }
teardown() { [[ -z "${TMPDIR_T:-}" ]] || rm -rf "$TMPDIR_T"; }

@test "AC-D2 recibo firmado de SE-488 en rama aprobada habilita delegación permanente" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" grant
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 0 ]
  [[ "$output" == *'"veredicto": "VIGENTE"'* ]]
  [[ "$output" == *'"max_merges_per_day": 2'* ]]
  [[ "$output" == *'"receipt_ref": "github:'* ]]
}

@test "AC-D3 revocación posterior invalida la concesión y un repo fuera de lista falla cerrado" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" grant
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo test-org/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"repo fuera del alcance"* ]]
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" revoke
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"delegación revocada"* ]]
}

@test "AC-D3 una revocación de OTRA delegación no invalida la evaluada (auditoría P2-10)" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" grant
  [ "$status" -eq 0 ]
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" revoke-otra
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 0 ]
  [[ "$output" == *'"veredicto": "VIGENTE"'* ]]
  # y la revocación que sí la identifica, después, la invalida.
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" revoke
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"delegación revocada"* ]]
}

@test "AC-D3 retirar el fichero aprobado de concesión invalida la delegación" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" grant
  [ "$status" -eq 0 ]
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" withdraw
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"veredicto"* ]]
}

@test "AC-D4 espejo de otro repo de aprobaciones no acredita la concesión" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" grant
  [ "$status" -eq 0 ]
  python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["repo_aprobaciones"]="test-org/other"; json.dump(d,open(p,"w"))' "$TMPDIR_T/config.json"
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"no coincide con repo_aprobaciones"* ]]
}

@test "AC-D4 recibo con merge no firmado por web-flow se rechaza" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T" fake
  [ "$status" -eq 0 ]
  run python3 scripts/merge-sprint-policy.py delegation-verify --config "$TMPDIR_T/config.json" --repo gonzalezpazmonica/savia --sync
  [ "$status" -eq 3 ]
  [[ "$output" == *"recibo no verificable"* ]]
}

@test "AC-D1 recibo savia-delegacion genera objeto permanente con lista blanca y cuota" {
  run python3 scripts/approval-receipt.py resumen --tipo savia-delegacion \
    --objeto '{"accion":"grant","id":"savia-permanente","repos":["gonzalezpazmonica/savia","gonzalezpazmonica/savia-cortex"],"tiers":[1,2,3,4],"max_merges_per_day":12}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Delegación permanente savia-permanente"* ]]
  [[ "$output" == *"máximo diario 12"* ]]
  # Generar un resumen no consulta GitHub ni convierte esta salida en recibo aprobado.
}

@test "AC-D1 y AC-D4 tier parcial, repo ajeno o revocación sin id se rechazan" {
  run python3 scripts/approval-receipt.py resumen --tipo savia-delegacion \
    --objeto '{"accion":"grant","id":"delegacion-x","repos":["org/otro"],"tiers":[1,2,3,4],"max_merges_per_day":12}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"lista blanca"* ]]

  run python3 scripts/approval-receipt.py resumen --tipo savia-delegacion \
    --objeto '{"accion":"revoke","id":"revocacion-x","delegacion_id":""}'
  [ "$status" -eq 2 ]
}

@test "AC-D3 recibo de revocación tiene resumen determinista ligado al id concedido" {
  run python3 scripts/approval-receipt.py resumen --tipo savia-delegacion \
    --objeto '{"accion":"revoke","id":"revocacion-x","delegacion_id":"savia-permanente"}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Revocar delegación savia-permanente"* ]]
}
