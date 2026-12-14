#!/usr/bin/env bats
# vault-validate.py: la inferencia de proyecto y la exclusión de N1 valen para las dos
# estructuras de vault (projects/{slug}_main/... y projects/{slug}/vault/...).
# Hallazgo P1-4 de la auditoría externa dome-guard-adb.

VALIDATOR="scripts/vault-validate.py"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
}

note() {  # note <confidentiality> <project>
  printf -- '---\nconfidentiality: %s\nproject: %s\nentity_type: inbox\ntitle: x\ncreated: 2026-01-01\nupdated: 2026-01-01\n---\nbody' "$1" "$2"
}

check() {  # check <path>   (nota por stdin)
  python3 "$VALIDATOR" --check-text - --path "$1" --quiet
}

@test "estructura _main: N1 dentro del vault se rechaza" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N1 alpha | check projects/alpha_main/alpha-m/vault/nota.md"
  [ "$status" -eq 2 ]
}

@test "estructura projects/<slug>/vault: N1 dentro del vault se rechaza" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N1 alpha | check projects/alpha/vault/nota.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"N1"* ]]
}

@test "estructura projects/<slug>/vault: otro proyecto se rechaza" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N2 beta | check projects/alpha/vault/nota.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"mismatch"* ]]
}

@test "estructura projects/<slug>/vault: nota correcta N2 pasa" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N2 alpha | check projects/alpha/vault/nota.md"
  [ "$status" -eq 0 ]
}

@test "ruta absoluta bajo projects/<slug>/vault: N1 se rechaza" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N1 alpha | check /home/x/repo/projects/alpha/vault/10-PBIs/n.md"
  [ "$status" -eq 2 ]
}

@test "N1 fuera de cualquier vault no se rechaza por esa regla" {
  run bash -c "$(declare -f note check); VALIDATOR=$VALIDATOR; note N1 alpha | check docs/nota.md"
  [ "$status" -eq 0 ]
}
