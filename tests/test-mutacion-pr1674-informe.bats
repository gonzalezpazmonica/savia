#!/usr/bin/env bats
# Ref: docs/evidence/mutacion/20261129-pr1674.md — coherencia interna del informe de mutación de #1674.
# La revisión r1 encontró que el total «antes» (5/18) no cuadraba con la tabla (4 filas «muere») y que
# el informe callaba un hueco de verify_chain (la última línea de reviews.jsonl no la protege nada).
# Estos tests leen el informe y comprueban que tabla, total, prosa y pendientes dicen lo mismo.

REPORT="docs/evidence/mutacion/20261129-pr1674.md"

# columna <n> (1 = Mutante) de las filas de mutantes, sin negritas ni paréntesis
col() { grep -E '^\| M[0-9]{2} \|' "$REPORT" | awk -F'|' -v c="$(( $1 + 1 ))" '{print $c}' | sed -E 's/\*//g; s/\(.*//; s/^ +| +$//g'; }
total() { grep -E '^\| \*\*Total\*\*' "$REPORT" | awk -F'|' -v c="$(( $1 + 1 ))" '{print $c}' | sed -E 's/\*//g; s/^ +| +$//g'; }

@test "el total de cada columna cuadra con las filas de la tabla" {
  n=$(col 1 | wc -l)
  [ "$n" -eq 18 ]
  for c in 3 4; do
    killed=$(col "$c" | grep -cx muere || true)
    pct=$(( (killed * 100 + n / 2) / n ))
    expected="$killed/$n ($pct %)"
    [ "$(total "$c")" = "$expected" ] || { echo "columna $c: total «$(total "$c")», tabla dice «$expected»"; return 1; }
  done
}

@test "la lectura cuenta bien los mutantes que sobrevivían a la suite antigua" {
  words=(cero uno dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince dieciséis diecisiete dieciocho)
  surv=$(col 3 | grep -cx sobrevive || true)
  line=$(grep -E '^Lectura:' "$REPORT")
  [[ "$line" == *"${words[$surv]^} de los 18 mutantes sobrevivían"* ]] || { echo "sobreviven $surv; lectura: $line"; return 1; }
}

@test "el informe documenta que la última línea del registro no la protege la cadena, con arreglo y test pendiente" {
  pend=$(sed -n '/^## Pendientes conocidos/,$p' "$REPORT")
  [[ "$pend" == *"última línea"* ]]
  [[ "$pend" == *"verify_chain"* ]]
  [[ "$pend" == *"reviews_ok"* ]]
  [[ "$pend" == *"parse_verdict"* ]]
  [[ "$pend" == *'@test "manipular la última línea del registro'* ]]
  # y no vende verify_chain como barrera completa
  ! grep -q 'la única barrera contra editar' "$REPORT"
}
