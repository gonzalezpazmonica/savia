#!/usr/bin/env bats
# Ref: PR #1676 (revisión, P1-1) — Check 3 de scripts/confidentiality-scan.sh.
# La regex de email tomaba «lib@1.0.0.js» (URL de CDN con versión, en una guía de terceros) por un email
# real y bloqueaba la PR. Arreglo causal: una versión numérica (x.y…) seguida de una extensión de código
# al final (js, mjs, cjs, css; opcional .min y .map) no es un email. Los emails reales, incluidos los de
# dominio o subdominio numérico (163.com, a@1.servicio.io, a@1.2.example.org — P2-a), siguen detectándose.

REPO="$BATS_TEST_DIRNAME/.."
SCRIPT="scripts/confidentiality-scan.sh"

setup() {
  T="$BATS_TEST_TMPDIR"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  R="$T/s"; mkdir -p "$R/scripts" "$R/.claude/hooks/lib"
  cp "$REPO/$SCRIPT" "$R/scripts/"
  cp "$REPO/.claude/hooks/lib/gate-result.sh" "$R/.claude/hooks/lib/"
  printf '#!/usr/bin/env bash\necho termino-vetado-xyz\n' > "$R/scripts/generate-blocklist.sh"
  git init -q -b main "$R"; G add -A; G commit -qm base
}

G() { git -C "$R" -c commit.gpgsign=false "$@"; }

# scan_line <texto> — escanea (--staged) un fichero nuevo con esa única línea.
scan_line() {
  G reset -q
  printf '%s\n' "$1" > "$R/doc.md"; G add -f -- doc.md
  run bash "$R/scripts/confidentiality-scan.sh" --staged
}

@test "email negativo: una URL de CDN con versión (lib@1.0.0.js) no es un email" {
  scan_line '<script src="https://cdn.example.com/lib@1.0.0.js" integrity="sha384-x"></script>'
  [[ "$output" != *"Real emails found"* ]]
  [ "$status" -eq 0 ]
  [[ "$output" == *'"result":"clean"'* ]]
}

@test "email negativo: paquetes con versión (pkg@2.3.4, react@18.2.0.min.js, x@1.2.mjs) no son emails" {
  local s
  for s in 'npm i pkg@2.3.4' 'cdn/react@18.2.0.min.js' 'import x from "x@1.2.mjs"' 'lib@10.20.30.js'; do
    scan_line "$s"
    [[ "$output" != *"Real emails found"* ]] || { echo "falso positivo: $s"; false; }
    [ "$status" -eq 0 ]
  done
}

@test "email positivo: los emails reales se siguen detectando" {
  local s
  for s in 'escribe a maria.lopez@acmecorp.es' 'jefe@mail.empresa-real.com' 'x+tag@163.com' \
           'soporte@v2.servicio.io' 'a@1.servicio.io' 'ver lib@1.0.0.js o a juan@realcorp.net'; do
    scan_line "$s"
    [ "$status" -eq 1 ] || { echo "no detectado: $s"; false; }
    [[ "$output" == *"Real emails found"* ]]
    [[ "$output" == *'"result":"findings"'* ]]
  done
}

@test "email positivo: subdominio numérico (a@1.2.example.org, a@1.2.3.realcorp.net) sigue detectándose" {
  # Revisión PR #1676, P2-a: la exclusión «@N.N.» dejaba pasar emails con subdominio numérico.
  local s
  for s in 'escribe a a@1.2.example.org' 'contacto a@1.2.3.realcorp.net' 'x@163.com'; do
    scan_line "$s"
    [ "$status" -eq 1 ] || { echo "no detectado: $s"; false; }
    [[ "$output" == *"Real emails found"* ]]
  done
}

@test "email negativo: versión con extensión compuesta (lib@1.0.0.js.map, ui@2.1.0.min.css) no es email" {
  local s
  for s in 'cdn/lib@1.0.0.js.map' 'cdn/ui@2.1.0.min.css' 'cdn/m@3.0.0.cjs'; do
    scan_line "$s"
    [[ "$output" != *"Real emails found"* ]] || { echo "falso positivo: $s"; false; }
    [ "$status" -eq 0 ]
  done
}

@test "email positivo: en una línea mixta se informa el email real y no la versión" {
  scan_line 'ver lib@1.0.0.js o a juan@realcorp.net'
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL juan@realcorp.net"* ]]
  [[ "$output" != *"FAIL lib@1.0.0.js"* ]]
}

# ── Auditoría de mutación de #1679 (docs/evidence/mutacion/20261129-pr1679.md) ──

@test "email positivo L6: subdominio que empieza por dígitos (a@1.2.example.org, x@2.0.mail.es, user@10.1.corp.es)" {
  # Lección L6 (review-1676b P2-a): la exclusión «@N.N.» eximía estos emails.
  local s
  for s in 'escribe a a@1.2.example.org' 'contacto x@2.0.mail.es' 'avisa a user@10.1.corp.es'; do
    scan_line "$s"
    [ "$status" -eq 1 ] || { echo "no detectado: $s"; false; }
    [[ "$output" == *"Real emails found"* ]]
  done
}

@test "email negativo L6: versiones reales (pkg@1.2.3, @scope/lib@2.0.1, foo@1.2.3-beta.1) no son emails" {
  local s
  for s in 'npm i pkg@1.2.3' 'npm i @scope/lib@2.0.1' 'npm i foo@1.2.3-beta.1'; do
    scan_line "$s"
    [[ "$output" != *"Real emails found"* ]] || { echo "falso positivo: $s"; false; }
    [ "$status" -eq 0 ]
  done
}

@test "email positivo: la extensión de código seguida de dominio no exime (ancla final de la exclusión)" {
  # Mata el mutante que quita «$»: a@1.2.js.realcorp.net es un email con subdominio «js».
  local s
  for s in 'escribe a a@1.2.js.realcorp.net' 'u@1.0.min.css.realcorp.net' 'v@2.0.0.js.map.realcorp.net'; do
    scan_line "$s"
    [ "$status" -eq 1 ] || { echo "no detectado: $s"; false; }
    [[ "$output" == *"Real emails found"* ]]
  done
}

@test "email negativo: la extensión en mayúsculas (lib@1.0.0.JS, ui@2.1.0.MIN.CSS) tampoco es email" {
  # Mata el mutante que quita -i de la exclusión.
  local s
  for s in 'cdn/lib@1.0.0.JS' 'cdn/ui@2.1.0.MIN.CSS'; do
    scan_line "$s"
    [[ "$output" != *"Real emails found"* ]] || { echo "falso positivo: $s"; false; }
    [ "$status" -eq 0 ]
  done
}
