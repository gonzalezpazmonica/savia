#!/usr/bin/env bats
# Regresion de la auditoria Codex sobre bc04e00: el proxy Shield falla cerrado
# con cuerpos no JSON y enmascara tools[].description y metadata.
# SCRIPT=scripts/savia-shield-proxy.py

CHECK="tests/shield_proxy_coverage_check.py"

@test "cuerpo no JSON: process_request_body falla cerrado" {
  run python3 -I "$CHECK" nonjson_unit
  [ "$status" -eq 0 ]
}

@test "cuerpo no JSON: el handler responde error y no reenvia nada" {
  run python3 -I "$CHECK" nonjson_e2e
  [ "$status" -eq 0 ]
}

@test "tools[].description y metadata se enmascaran con el mismo detector" {
  run python3 -I "$CHECK" tools_metadata
  [ "$status" -eq 0 ]
}
