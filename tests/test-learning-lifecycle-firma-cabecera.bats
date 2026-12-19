#!/usr/bin/env bats
# SE-497 S0-5 — la idempotencia de la firma mira solo la cabecera (defecto D1 de la
# auditoría de mutación de #1667). Una línea «human_trailer: …» citada en el cuerpo
# no debe hacer creer que la lección ya lleva esa firma.
# Ref: docs/specs/SE-497-code-linked-knowledge-drift-and-learning-without-self-authority.spec.md (S0)
# Todo ocurre en el directorio temporal del test: nunca toca output/ ni las cúpulas.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LC="$REPO_ROOT/scripts/learning-lifecycle.sh"
  T="$BATS_TEST_TMPDIR"
  F="$T/LP-9.md"; LED="$T/led/lifecycle.jsonl"
}

rows() { [[ -f "$LED" ]] && wc -l < "$LED" || echo 0; }
head_trailer() {  # valor de human_trailer dentro de la cabecera
  python3 - "$F" <<'PY'
import sys
L = open(sys.argv[1], encoding="utf-8").read().splitlines()
end = L.index("---", 1)
print("".join(l[len("human_trailer: "):] for l in L[1:end] if l.startswith("human_trailer: ")), end="")
PY
}
mk() {  # mk <lifecycle> <linea_trailer_cabecera|""> <cuerpo>
  { printf -- '---\nid: LP-9\nlifecycle: %s\nprovenance: human_authored\ncreated_utc: 2026-11-01T00:00:00Z\n' "$1"
    [[ -n "$2" ]] && printf '%s\n' "$2"
    printf -- '---\n%s\n' "$3"; } > "$F"
}
act() { run bash "$LC" --file "$F" --to active --actor operadora --ledger "$LED" --human-trailer "$1"; }

@test "D1-a: activa con firma vieja y la nueva citada en el cuerpo se vuelve a firmar" {
  mk active "human_trailer: se488:viejo" $'Ejemplo de firma:\nhuman_trailer: se488:nuevo'
  act "se488:nuevo"
  [ "$status" -eq 0 ]
  [[ "$output" != *"SIN CAMBIO"* ]]
  [ "$(head_trailer)" = "se488:nuevo" ]
  [ "$(rows)" -eq 1 ]
  grep -q '"to":"active"' "$LED"
  # el cuerpo se conserva tal cual
  [ "$(tail -n1 "$F")" = "human_trailer: se488:nuevo" ]
}

@test "D1-b: la misma firma ya en la cabecera sigue siendo SIN CAMBIO y no registra" {
  mk active "human_trailer: se488:nuevo" $'Cuerpo.\nhuman_trailer: se488:nuevo'
  before="$(sha256sum "$F")"
  act "se488:nuevo"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SIN CAMBIO"* ]]
  [ "$(rows)" -eq 0 ]
  [ "$(sha256sum "$F")" = "$before" ]
}

@test "D1-b2: la misma firma en cabecera sin nada en el cuerpo sigue siendo SIN CAMBIO" {
  mk active "human_trailer: se488:nuevo" 'Cuerpo.'
  act "se488:nuevo"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SIN CAMBIO"* ]]
  [ "$(rows)" -eq 0 ]
}

@test "D1-c: cabecera sin trailer y la línea solo en el cuerpo se firma" {
  mk active "" $'Cuerpo.\nhuman_trailer: se488:nuevo'
  act "se488:nuevo"
  [ "$status" -eq 0 ]
  [[ "$output" != *"SIN CAMBIO"* ]]
  [ "$(head_trailer)" = "se488:nuevo" ]
  [ "$(rows)" -eq 1 ]
}
