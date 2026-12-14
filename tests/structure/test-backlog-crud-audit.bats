#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (backlog-crud): traversal, comodines de ID,
# escritura parcial, JSON, regex de estado y errores de grep. Fixture
# hermético en tmp: no toca projects/ del checkout.

setup() {
  REPO="$BATS_TEST_DIRNAME/../.."
  T="$(mktemp -d)"
  mkdir -p "$T/scripts" "$T/.claude/templates" "$T/projects/p1/backlog/pbi" "$T/outside/backlog/pbi"
  cp "$REPO"/scripts/backlog-{pbi-crud,query,resolver}.sh "$T/scripts/"
  cp -r "$REPO/.claude/templates/backlog" "$T/.claude/templates/"
  printf 'id_counter: 0\n' > "$T/projects/p1/backlog/_config.yaml"
  printf 'id_counter: 0\n' > "$T/outside/backlog/_config.yaml"
  CRUD="$T/scripts/backlog-pbi-crud.sh"
  QUERY="$T/scripts/backlog-query.sh"
}
teardown() { rm -rf "$T"; }

mk() { bash "$CRUD" create --project p1 --title "$1" >/dev/null; }

@test "traversal: --project con .. se rechaza y no escribe fuera" {
  run bash "$CRUD" create --project ../outside --title evil
  [ "$status" -ne 0 ]
  [ -z "$(ls "$T/outside/backlog/pbi")" ]
  run bash "$QUERY" --project ../outside --format count
  [ "$status" -ne 0 ]
  run bash -c "RESOLVER_ROOT='$T' bash -c 'source $T/scripts/backlog-resolver.sh; resolve_backlog_path ../outside'"
  [ "$status" -ne 0 ]
}

@test "traversal: ruta absoluta como proyecto se rechaza" {
  run bash "$CRUD" create --project "$T/outside" --title evil
  [ "$status" -ne 0 ]
}

@test "comodin: update --id '*' no modifica ningun PBI" {
  mk one; mk two
  run bash "$CRUD" update --id '*' --field state --value Closed --project p1
  [ "$status" -ne 0 ]
  ! grep -q '^state: Closed' "$T"/projects/p1/backlog/pbi/*.md
}

@test "comodin: read y archive con '?' o '*' fallan" {
  mk one
  run bash "$CRUD" read '0*' --project p1
  [ "$status" -ne 0 ]
  run bash "$CRUD" archive --id '0?1' --project p1
  [ "$status" -ne 0 ]
  [ -n "$(ls "$T/projects/p1/backlog/pbi")" ]
}

@test "id exacto: update 001 funciona y 01 (prefijo) no" {
  mk one
  run bash "$CRUD" update --id 001 --field state --value Active --project p1
  [ "$status" -eq 0 ]
  grep -q '^state: Active' "$T"/projects/p1/backlog/pbi/PBI-001-*.md
  run bash "$CRUD" update --id 00 --field state --value Closed --project p1
  [ "$status" -ne 0 ]
}

@test "escritura parcial: cat fallido en inplace no se reporta como exito" {
  mkdir "$T/bin"
  printf '#!/bin/bash\nhead -c 6 >/dev/null 2>&1; printf "xx"; exit 1\n' > "$T/bin/cat"
  # mv falso: la sustitución atómica falla; el cat parcial cubre el código antiguo
  printf '#!/bin/bash\nexit 1\n' > "$T/bin/mv"
  chmod +x "$T/bin/cat" "$T/bin/mv"
  run env PATH="$T/bin:$PATH" bash "$CRUD" create --project p1 --title partial
  [ "$status" -ne 0 ]
  [[ "$output" != *"Created:"* ]]
  grep -q 'id_counter: 0' "$T/projects/p1/backlog/_config.yaml"
}

@test "escritura parcial: fallo al crear el fichero PBI aborta" {
  chmod 555 "$T/projects/p1/backlog/pbi"
  run bash "$CRUD" create --project p1 --title ro
  chmod 755 "$T/projects/p1/backlog/pbi"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Created:"* ]]
}

@test "json: titulo con comillas produce JSON valido" {
  mk 'quote " back\ slash'
  run bash "$QUERY" --project p1 --format json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert len(d)==1 and d[0]["title"]=="quote \" back\\ slash", d'
}

@test "query: conteo y campos concretos sobre fixture conocido" {
  mk alpha; mk beta
  bash "$CRUD" update --id 002 --field state --value Active --project p1 >/dev/null
  run bash "$QUERY" --project p1 --format count
  [ "$output" = "2" ]
  run bash "$QUERY" --project p1 --state Active --format json
  echo "$output" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert [x["id"] for x in d]==["PBI-002"] and d[0]["state"]=="Active" and d[0]["title"]=="beta", d'
  run bash "$QUERY" --project p1 --state NoExiste --format json
  echo "$output" | python3 -c 'import json,sys; assert json.load(sys.stdin)==[]'
}

@test "resolver: state es literal, no regex" {
  mk a; mk b
  bash "$CRUD" update --id 002 --field state --value Active --project p1 >/dev/null
  run bash -c "RESOLVER_ROOT='$T' bash -c 'source $T/scripts/backlog-resolver.sh; count_by_state p1 \".*\"; count_by_state p1 Active; count_by_state p1 New; count_by_state p1 Act'"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '0\n1\n1\n0')" ]
}

@test "resolver: error de grep se propaga, no es cero" {
  mk a
  mkdir "$T/bin"
  printf '#!/bin/bash\nexit 2\n' > "$T/bin/grep"; chmod +x "$T/bin/grep"
  run env PATH="$T/bin:$PATH" bash -c "RESOLVER_ROOT='$T' bash -c 'source $T/scripts/backlog-resolver.sh; count_by_state p1 New'"
  [ "$status" -ne 0 ]
  [ "$output" != "0" ]
}

@test "resolver ausente: crud y query abortan con error claro (fail-closed)" {
  rm "$T/scripts/backlog-resolver.sh"
  run bash "$CRUD" list --project p1
  [ "$status" -ne 0 ]
  [[ "$output" == *"backlog-resolver.sh missing"* ]]
  run bash "$QUERY" --project p1 --format count
  [ "$status" -ne 0 ]
  [[ "$output" == *"backlog-resolver.sh missing"* ]]
}

@test "portabilidad: sin chmod --reference (BSD) create y update funcionan" {
  mkdir "$T/bin"
  REALCHMOD="$(command -v chmod)"
  printf '#!/bin/bash\nfor a in "$@"; do case "$a" in --reference*) echo "chmod: illegal option -- -" >&2; exit 1;; esac; done\nexec %s "$@"\n' "$REALCHMOD" > "$T/bin/chmod"
  chmod +x "$T/bin/chmod"
  run env PATH="$T/bin:$PATH" bash "$CRUD" create --project p1 --title bsd
  [ "$status" -eq 0 ]
  run env PATH="$T/bin:$PATH" bash "$CRUD" update --id 001 --field state --value Active --project p1
  [ "$status" -eq 0 ]
  grep -q '^state: Active' "$T"/projects/p1/backlog/pbi/PBI-001-*.md
}

@test "portabilidad: sin realpath -m (BSD) --project sigue resuelto y contenido" {
  mkdir "$T/bin"
  printf '#!/bin/bash\necho "realpath: illegal option -- m" >&2; exit 1\n' > "$T/bin/realpath"
  chmod +x "$T/bin/realpath"
  run env PATH="$T/bin:$PATH" bash "$CRUD" create --project p1 --title bsd
  [ "$status" -eq 0 ]
  run env PATH="$T/bin:$PATH" bash "$CRUD" create --project ../outside --title evil
  [ "$status" -ne 0 ]
}

@test "contención: proyecto que es symlink fuera de projects/ se rechaza" {
  ln -s "$T/outside" "$T/projects/lnk"
  run bash "$CRUD" create --project lnk --title evil
  [ "$status" -ne 0 ]
  [ -z "$(ls "$T/outside/backlog/pbi")" ]
}

@test "id exacto: update 01 (el prefijo que anuncia el titulo) no modifica" {
  mk one
  run bash "$CRUD" update --id 01 --field state --value Closed --project p1
  [ "$status" -ne 0 ]
  ! grep -q '^state: Closed' "$T"/projects/p1/backlog/pbi/PBI-001-*.md
}
