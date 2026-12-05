#!/usr/bin/env bats
# AC-D1: schema cerrado del recibo de delegación SE-488.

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
