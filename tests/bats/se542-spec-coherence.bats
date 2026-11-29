#!/usr/bin/env bats
# SE-542 — coherencia de la spec de egreso controlado tras la revisión en HOLD.
# Ref: docs/specs/SE-542-egreso-controlado.spec.md
# Comprobador: tests/se542_spec_check.py. Caso positivo (la spec real pasa) y, por cada
# hallazgo de la revisión, una copia mutada que deshace el arreglo y falla con su etiqueta.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SPEC="$REPO_ROOT/docs/specs/SE-542-egreso-controlado.spec.md"
CHECK="$REPO_ROOT/tests/se542_spec_check.py"

setup() {
  MS="$BATS_TEST_TMPDIR/spec.md"
  cp "$SPEC" "$MS"
}

# mutate <fichero> <viejo> <nuevo>: sustituye todas las apariciones; falla si no hay ninguna.
mutate() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if old not in s:
    sys.exit("mutación sin efecto: " + old[:60])
open(p, "w", encoding="utf-8").write(s.replace(old, new))
PY
}

# fails_with <etiqueta>: el comprobador sobre la copia mutada sale 1 con ese hallazgo.
fails_with() {
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$1"* ]]
}

@test "real: coherente" {
  run python3 -I "$CHECK" "$SPEC" "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "uso: sin argumentos sale 2" {
  run python3 -I "$CHECK"
  [ "$status" -eq 2 ]
}

@test "fichero ausente sale 2" {
  run python3 -I "$CHECK" "$BATS_TEST_TMPDIR/no-existe.md" "$REPO_ROOT"
  [ "$status" -eq 2 ]
}

@test "referencia fichero:línea fuera de rango falla" {
  mutate "$MS" '`scripts/operator-grant.sh:418-422`' '`scripts/operator-grant.sh:418-99999`'
  fails_with "fuera de rango"
}

@test "P1-1: sin hook pre-push falla" {
  mutate "$MS" '`pre-push`' 'previo'
  fails_with "P1-1"
}

@test "P1-1: sin residuo declarado del guion falla" {
  mutate "$MS" '**Residuo declarado: texto de PR puesto desde un guion.**' '**Otro riesgo.**'
  fails_with "P1-1"
}

@test "P1-1: sin caso de guion escrito con Write falla" {
  mutate "$MS" 'guion escrito con Write' 'guion'
  fails_with "P1-1"
}

@test "P1-2: sin canonizar la URL de origin falla" {
  mutate "$MS" 'nameWithOwner' 'nombre'
  fails_with "P1-2"
}

@test "P1-2: sin caso de remoto renombrado falla" {
  mutate "$MS" 'remoto renombrado' 'remoto'
  fails_with "P1-2"
}

@test "P1-3: allow-once sin caso de excepción ya usada falla" {
  mutate "$MS" 'ya usada' 'usada'
  fails_with "P1-3"
}

@test "P1-3: allow-once sin sufijo engañoso falla" {
  mutate "$MS" '`ejemplo.net.evil`' '`otro.net`'
  fails_with "P1-3"
}

@test "P1-4: volver a atribuir los envoltorios a operator-grant falla" {
  printf '\nAnaliza con la normalización que ya usa `operator-grant.sh guard` (ANSI-C, llaves, envoltorios `env`).\n' >> "$MS"
  fails_with "P1-4"
}

@test "P1-4: sin la normalización como trabajo de S2 falla" {
  mutate "$MS" 'normalización de envoltorios' 'normalización'
  fails_with "P1-4"
}

@test "P2-1: sin el caso de egress.yaml ilegible falla" {
  mutate "$MS" '`~/.savia/egress.yaml` presente pero ilegible' 'otra cosa'
  fails_with "P2-1"
}

@test "P2-1: volver a la regla contradictoria de D2 falla" {
  printf '\nEl guard falla cerrado: lista ilegible o inexistente → bloqueo de toda orden con red en modo autónomo.\n' >> "$MS"
  fails_with "P2-1"
}

@test "P2-2: grant de merge sin recurso falla" {
  mutate "$MS" '--resource pr:<n>' ''
  fails_with "P2-2"
}

@test "P2-2: consulta sin --resource reintroducida falla" {
  printf '\nsalvo grant (`operator-grant.sh check --scope merge`, SE-343).\n' >> "$MS"
  fails_with "P2-2"
}

@test "P2-3: sin la medida de la regex de rama falla" {
  mutate "$MS" '2 de las 437' 'algunas'
  fails_with "P2-3"
}

@test "P2-4: sin fetch de remoto configurado como lectura falla" {
  mutate "$MS" 'remoto ya configurado' 'remoto'
  fails_with "P2-4"
}

@test "P2-5: sin el control de pypi falla" {
  mutate "$MS" '`curl https://pypi.org/simple/x`' '`curl`'
  fails_with "P2-5"
}

@test "P2-6: sin guion de medición falla" {
  mutate "$MS" 'scripts/egress-measure.py' 'un guion'
  fails_with "P2-6"
}

@test "P2-7: sin medir el ruido de D2.5 falla" {
  mutate "$MS" 'ruido de D2.5' 'ruido'
  fails_with "P2-7"
}

@test "P2-8: citar SE-540 falla" {
  printf '\nigual que el interruptor de SE-540.\n' >> "$MS"
  fails_with "P2-8"
}

@test "P2-9: nombre operativo interno en la spec falla" {
  printf '\nlos trabajadores de la que''ma.\n' >> "$MS"
  fails_with "P2-9"
}

@test "NOTA: AC-1 sin comprobar que se reconoce cada clave falla" {
  mutate "$MS" 'reconoce cada clave' 'lee las claves'
  fails_with "NOTA"
}

@test "P6: volver a decir que D3.2 cierra el canal falla" {
  printf '\nCierra el canal de P6 aunque el texto venga ya expandido.\n' >> "$MS"
  fails_with "P6"
}
