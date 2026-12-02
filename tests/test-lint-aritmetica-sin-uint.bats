#!/usr/bin/env bats
# nightly: serial (recorre el repo real; otra suite que crea o borra ficheros a la vez lo da por ilegible y sale 2)
# Ref: lección de seguridad L1 (evaluación aritmética de bash con entrada externa:
# `HOME[$(cmd)]` dentro de $(( )), (( )), let o [[ -gt ]] ejecuta cmd), regla 2.
# Caso real: 814d3d18c^:scripts/court-review.sh:90-91 (`local c="${1:-0}"`,
# `score=$((100 - c * 25 …))`).
# Contrato de scripts/lint-aritmetica-sin-uint.sh: un positivo por origen
# (argumento, entorno, salida de orden), un negativo por validador admitido,
# negativo con literal, el repo real contra la lista base da 0, conteo > 0 y un
# fichero ilegible da 2 (falla cerrado).
# LINT se puede sobrescribir para demostrar que los tests fallan sin el lint.

LINT="${LINT:-scripts/lint-aritmetica-sin-uint.sh}"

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

# ------------------------------------------------------------ origen: argumento
@test "argumento: c=\"\${1:-0}\"; echo \$((100 - c)) es hallazgo" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nc="${1:-0}"; echo $((100 - c))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *'scripts/a.sh:2:c:c="${1:-0}"; echo $((100 - c))'* ]]
}
@test "argumento: funcion vieja de court-review nombra c, h, m y l" {
  mk scripts/court.sh $'#!/usr/bin/env bash\ncmd_score() {\n  local c="${1:-0}" h="${2:-0}" m="${3:-0}" l="${4:-0}"\n  local score=$((100 - c * 25 - h * 10 - m * 3 - l * 1))\n  [[ "$score" -lt 0 ]] && score=0\n  echo "$score"\n}'
  lint
  [ "$status" -eq 1 ]
  for v in c h m l; do
    [[ "$output" == *"scripts/court.sh:4:$v:local score="* ]]
  done
  [[ "$output" != *":score:"* ]]
}
@test "argumento: \$1 directo en [ -gt ] y en let es hallazgo" {
  mk projects/demo/scripts/p.sh $'#!/usr/bin/env bash\nf() {\n  [ "$1" -gt 3 ] && echo grande\n}\ng() {\n  local n=$2\n  let "t = n + 1"\n}'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/p.sh:3:1:"* ]]
  [[ "$output" == *"projects/demo/scripts/p.sh:7:n:"* ]]
}

# ------------------------------------------------------------ origen: entorno
@test "entorno: n=\"\${MAX_N:-5}\" en [[ -ge ]] es hallazgo" {
  mk .claude/hooks/h.sh $'#!/usr/bin/env bash\nn="${MAX_N:-5}"\nif [[ $count -ge $n ]]; then echo x; fi'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *'.claude/hooks/h.sh:3:n:if [[ $count -ge $n ]]; then echo x; fi'* ]]
}
@test "entorno: \${VAR-15} sin dos puntos dentro de \$(( )) tambien cuenta" {
  mk scripts/e.sh $'#!/usr/bin/env bash\nT="${AGENT_T-15}"\necho $(( T * 60 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/e.sh:3:T:"* ]]
}

# ------------------------------------------------------------ origen: salida de orden
@test "salida de orden: v=\$(jq ...) en (( )) es hallazgo" {
  mk scripts/o.sh $'#!/usr/bin/env bash\nv=$(jq -r .count "$f")\n(( v > 2 )) && echo muchos'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/o.sh:3:v:(( v > 2 )) && echo muchos"* ]]
}
@test "salida de orden: cat, grep, awk, sed, head y tail tambien marcan" {
  mk scripts/o.sh $'#!/usr/bin/env bash\na=$(cat f)\nb=$(grep x f)\nc=$(awk \'{print $1}\' f)\nd=$(sed -n 1p f)\ne=$(head -1 f)\ng=$(echo "$x" | tail -1)\necho $((a + b + c + d + e + g))'
  lint
  [ "$status" -eq 1 ]
  for v in a b c d e g; do
    [[ "$output" == *"scripts/o.sh:8:$v:"* ]]
  done
}

# ------------------------------------------------------------ validadores admitidos
@test "validador: require_uint antes del uso limpia la variable" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nf() {\n  local c="${1:-0}"\n  require_uint c "$c" 100\n  echo $((100 - c))\n}'
  lint
  [ "$status" -eq 0 ]
}
@test "validador: _require_uint antes del uso limpia la variable" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nf() {\n  local c="${1:-0}"\n  _require_uint c "$c"\n  echo $((100 - c))\n}'
  lint
  [ "$status" -eq 0 ]
}
@test "validador: [[ \$v =~ ^[0-9]+\$ ]] antes del uso limpia la variable" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv=$(cat f)\n[[ $v =~ ^[0-9]+$ ]] || exit 2\n[ "$v" -lt 10 ] && echo poco'
  lint
  [ "$status" -eq 0 ]
}
@test "validador: case \$v in *[!0-9]* antes del uso limpia la variable" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="${N:-3}"\ncase "$v" in\n  \'\'|*[!0-9]*) exit 2 ;;\nesac\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 0 ]
}
@test "validador en la misma linea, antes del uso, tambien vale" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nf() {\n  local v="$1"\n  if [[ ! "$v" =~ ^(0|[1-9][0-9]{0,5})$ ]] || (( v > 9 )); then return 2; fi\n}'
  lint
  [ "$status" -eq 0 ]
}
@test "validador despues del uso no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nf() {\n  local c="$1"\n  echo $((c + 1))\n  require_uint c "$c"\n}'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:c:"* ]]
}
# Revisión r1 P2-2: una regex vale como validador solo si está anclada (^…$) y no
# admite más que dígitos, signo, punto decimal y separadores de dígitos.
@test "validador: regex sin anclar [0-9] no limpia (HOME[\$(id)]0 casa)" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv=$(cat f)\n[[ $v =~ [0-9] ]] && echo $((v+1))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:3:v:"* ]]
}
@test "validador: regex anclada solo al inicio (^[0-9]+) no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="${N:-3}"\n[[ $v =~ ^[0-9]+ ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:v:"* ]]
}
@test "validador: regex anclada solo al final (([0-9]+)\$) no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="${N:-3}"\n[[ $v =~ ([0-9]+)$ ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:v:"* ]]
}
@test "validador: regex con \\\$ final escapado (^[0-9]+\\\$) no esta anclada y no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="${N:-3}"\n[[ $v =~ ^[0-9]+\\$ ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:v:"* ]]
}
@test "validador: regex anclada que admite letras (^[0-9a-f]+\$) no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="$1"\n[[ $v =~ ^[0-9a-f]+$ ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:v:"* ]]
}
@test "validador: regex con punto sin escapar (^[0-9].*\$) no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nv="$1"\n[[ $v =~ ^[0-9].*$ ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:4:v:"* ]]
}
@test "validador: \$RE sin asignacion literal de digitos en el fichero no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nRE="${2:-.}"\nv="$1"\n[[ $v =~ $RE ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:5:v:"* ]]
}
@test "validador: \$RE asignado a una regex de solo letras no limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nRE=\'^[a-z]+$\'\nv="$1"\n[[ $v =~ $RE ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:5:v:"* ]]
}
@test "validador: \$RE asignado a ^[0-9]+\$ limpia" {
  mk scripts/v.sh $'#!/usr/bin/env bash\nreadonly UINT_RE=\'^[0-9]+$\'\nv="$1"\n[[ $v =~ $UINT_RE ]] || exit 2\necho $(( v + 1 ))'
  lint
  [ "$status" -eq 0 ]
}
@test "validador: regex ancladas de solo digitos (decimal, signo, fecha, [[:digit:]]) limpian" {
  mk scripts/v.sh $'#!/usr/bin/env bash\na="$1"; b="$2"; c="$3"; d="$4"; e="$5"\n[[ $a =~ ^[0-9]+(\\.[0-9]+)?$ ]] || exit 2\n[[ $b =~ ^-?[0-9]+$ ]] || exit 2\n[[ $c =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || exit 2\n[[ "$d" =~ ^[[:digit:]]+$ ]] || exit 2\n[[ $e =~ ^(0([.][0-9]+)?|1([.]0+)?)$ ]] || exit 2\necho $(( a + b + c + d + e ))'
  lint
  [ "$status" -eq 0 ]
}
@test "validador en otra funcion no limpia (alcance por funcion)" {
  mk scripts/v.sh $'#!/usr/bin/env bash\na() {\n  local c="$1"\n  require_uint c "$c"\n}\nb() {\n  local c="$1"\n  echo $((c + 1))\n}'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/v.sh:8:c:"* ]]
  [[ "$output" == *"ANALIZADOS: 2 ficheros, 2 funciones"* ]]
}

# ------------------------------------------------------------ negativos
@test "literal: n=5 y reasignacion literal tras el argumento no salen" {
  mk scripts/l.sh $'#!/usr/bin/env bash\nn=5\necho $((n + 1))\nf() {\n  local m="$1"\n  m=3\n  (( m > 1 )) && echo si\n}'
  lint
  [ "$status" -eq 0 ]
}
@test "el resultado de \$(( )) y la salida de wc -l no son externos" {
  mk scripts/l.sh $'#!/usr/bin/env bash\nn=$(grep x f | wc -l)\ns=$(( 2 + 3 ))\n[ "$n" -gt "$s" ] && echo x'
  lint
  [ "$status" -eq 0 ]
}
@test "comentarios y cuerpo de heredoc citado no cuentan" {
  mk scripts/l.sh $'#!/usr/bin/env bash\nc="$1"\n# echo $((c + 1))\ncat <<\'EOF\'\necho $((c + 1))\nEOF\necho fin'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ alcance
@test "fichero sin extension con shebang se analiza; .py y fuera de rutas no" {
  mk projects/demo/scripts/vaults $'#!/usr/bin/env bash\nc="$1"; echo $((c))'
  mk scripts/tool.py $'#!/usr/bin/env python3\nc = "$1"; print("$((c))")'
  mk docs/ejemplo.sh $'#!/usr/bin/env bash\nc="$1"; echo $((c))'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/vaults:2:c:"* ]]
  [[ "$output" != *"tool.py"* ]]
  [[ "$output" != *"docs/ejemplo.sh"* ]]
  [[ "$output" == *"ANALIZADOS: 2 ficheros"* ]]
}

# ------------------------------------------------------------ lista base
@test "lista base: conocido no falla, nuevo si; entrada obsoleta solo avisa" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nc="$1"\necho $((c + 1))\necho $((c + 2))'
  printf 'scripts/a.sh\tc\techo $((c + 1))\nscripts/borrado.sh\tx\techo $((x))\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *'scripts/a.sh:4:c:echo $((c + 2))'* ]]
  [[ "$output" != *"scripts/a.sh:3:"* ]]
  [[ "$output" == *"AVISO"*"scripts/borrado.sh"* ]]
}
@test "lista base: casa por texto normalizado aunque cambie la linea y los espacios" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nc="$1"\n\n\n   echo   $((c + 1))'
  printf 'scripts/a.sh\tc\techo $((c + 1))\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
}
@test "lista base mal formada da 2" {
  printf 'solo-un-campo\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 2 ]
}
@test "lista base real: la funcion vieja de court-review en una copia sale 1 y la nombra" {
  mk scripts/court-review-viejo.sh $'#!/usr/bin/env bash\ncmd_score() {\n  local c="${1:-0}"\n  score=$((100 - c * 25))\n}'
  run bash "$REPO/$LINT" --root "$R" --baseline "$REPO/scripts/lint-aritmetica-sin-uint.baseline"
  [ "$status" -eq 1 ]
  [[ "$output" == *'scripts/court-review-viejo.sh:4:c:score=$((100 - c * 25))'* ]]
}

# ------------------------------------------------------------ falla cerrado
@test "fichero ilegible da 2" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  mk scripts/x.sh $'#!/usr/bin/env bash\necho x'
  chmod 000 "$R/scripts/x.sh"
  lint
  [ "$status" -eq 2 ]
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
@test "repo real: ficheros y funciones analizados > 0; ficheros igual al recuento independiente" {
  run bash "$REPO/$LINT" --root "$REPO"
  n="$(printf '%s\n' "$output" | sed -n 's/^ANALIZADOS: \([0-9][0-9]*\) ficheros, [0-9][0-9]* funciones$/\1/p')"
  nf="$(printf '%s\n' "$output" | sed -n 's/^ANALIZADOS: [0-9][0-9]* ficheros, \([0-9][0-9]*\) funciones$/\1/p')"
  expected="$(cd "$REPO" && git ls-files -co --exclude-standard -- scripts .claude/hooks projects \
    | awk -F/ '$1=="scripts" || ($1==".claude" && $2=="hooks") || ($1=="projects" && $3=="scripts")' \
    | while IFS= read -r f; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        case "$f" in *.sh|*.bash) echo "$f"; continue ;; esac
        head -n1 "$f" | grep -qE '^#!.*[/ ](ba|da|z|k)?sh([[:space:]]|$)' && echo "$f"
      done | sort -u | wc -l)"
  [ -n "$n" ] && [ -n "$nf" ]
  [ "$n" -gt 0 ]
  [ "$nf" -gt 0 ]
  [ "$n" -eq "$expected" ]
}
# Revisión r1 P2-1: la cabecera no puede atribuir entradas a scripts que no tienen.
@test "lista base real: todo script que nombra la cabecera tiene entradas" {
  bl="$REPO/scripts/lint-aritmetica-sin-uint.baseline"
  names="$(grep '^#' "$bl" | grep -oE '[A-Za-z0-9_.-]+\.(sh|bash)' | grep -v '^lint-aritmetica-sin-uint\.sh$' | sort -u)"
  for s in $names; do
    grep -v '^#' "$bl" | cut -f1 | grep -qE "(^|/)${s//./\\.}\$" || { echo "sin entradas: $s"; return 1; }
  done
}
@test "repo real: la lista base no esta vacia (conteo > 0)" {
  run bash "$REPO/$LINT" --root "$REPO"
  k="$(printf '%s\n' "$output" | sed -n 's/^BASE: \([0-9][0-9]*\) conocidos.*/\1/p')"
  [ -n "$k" ]
  [ "$k" -gt 0 ]
}
