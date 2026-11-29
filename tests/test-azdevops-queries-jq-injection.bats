#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-interpolacion.md (scripts/azdevops-queries.sh:241).
# update_workitem metía campo y valor dentro del filtro de jq ('…"'$field'"…'). Un valor como
# «",fuga:$ENV.AZURE_DEVOPS_EXT_PAT,x:"» cambiaba el filtro y sacaba el PAT por la salida
# (sin espacios: iba sin comillas y la shell lo partía). Con espacios, jq fallaba tras escribir en Azure.
# Reutiliza el az/curl dobles de la suite principal (sin red).

eval "$(awk '/^@test/{exit} {print}' "$BATS_TEST_DIRNAME/test-azure-devops-queries.bats")"

@test "inyección: valor con \$ENV en update no saca el PAT por la salida" {
  run_q update Demo 1234 "System.Title" '",fuga:$ENV.AZURE_DEVOPS_EXT_PAT,x:"'
  [[ "$output" != *"$PAT"* ]]
  [ "$status" -eq 0 ]
  [[ "$output" == *'"nuevoValor": "\",fuga:$ENV.AZURE_DEVOPS_EXT_PAT,x:\""'* ]]
}

@test "inyección: campo con \$ENV en update no saca el PAT por la salida" {
  run_q update Demo 1234 'System.Title",f:$ENV.AZURE_DEVOPS_EXT_PAT,y:"' 4
  [[ "$output" != *"$PAT"* ]]
}

@test "positivo: valor con espacios sale literal en nuevoValor" {
  run_q update Demo 1234 "System.Title" "Título con espacios"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"nuevoValor": "Título con espacios"'* ]]
  [[ "$output" == *'"campo": "System.Title"'* ]]
}
