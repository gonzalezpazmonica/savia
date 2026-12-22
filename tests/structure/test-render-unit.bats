#!/usr/bin/env bats
# Render de unidades systemd con marcadores /home/savia (revisión r1 de integra-20261202-2351, P2).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  LIB="$ROOT/scripts/lib/render-unit.sh"
  TMP="$(mktemp -d)"
  cat > "$TMP/u.service" <<'EOF'
[Service]
User=savia
Group=savia
WorkingDirectory=/home/savia/savia
Environment=HOME=/home/savia
EOF
}

teardown() { command rm -rf "$TMP"; }

@test "render_unit sustituye repo, home y usuario" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' /opt/repo ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WorkingDirectory=/opt/repo"* ]]
  [[ "$output" == *"HOME=/home/ana"* ]]
  [[ "$output" == *"User=ana"* ]]
  [[ "$output" != *"savia/savia"* ]]
}

@test "render_unit trata | y & del repo como literales" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' '/opt/a|b&c' ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WorkingDirectory=/opt/a|b&c"* ]]
}

@test "render_unit aborta si el home esta vacio" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' /opt/repo ana ''"
  [ "$status" -ne 0 ]
  [[ "$output" == *"obligatorios"* ]]
}

@test "render_unit_to no deja destino vacio si el render falla" {
  run bash -c "source '$LIB'; render_unit_to '$TMP/dest.service' '$TMP/u.service' /opt/repo ana ''"
  [ "$status" -ne 0 ]
  [[ "$output" == *"obligatorios"* ]]
  [ ! -e "$TMP/dest.service" ]
}

@test "render_unit_to conserva el destino previo si el render falla" {
  echo previo > "$TMP/dest.service"
  run bash -c "source '$LIB'; render_unit_to '$TMP/dest.service' '$TMP/u.service' /opt/repo ana ''"
  [ "$status" -ne 0 ]
  [[ "$output" == *"obligatorios"* ]]
  [ "$(cat "$TMP/dest.service")" = "previo" ]
}

@test "render_unit_to escribe el destino si el render sale bien" {
  run bash -c "source '$LIB'; render_unit_to '$TMP/dest.service' '$TMP/u.service' /opt/repo ana /home/ana"
  [ "$status" -eq 0 ]
  grep -q "User=ana" "$TMP/dest.service"
}

@test "render_unit rechaza salto de linea o retorno de carro en usuario, repo y home sin escribir la unidad" {
  local nl=$'\n' cr=$'\r' field val r u h
  for field in repo user home; do
    for val in "x${nl}ExecStartPre=/bin/evil" "x${cr}y"; do
      r=/opt/repo; u=ana; h=/home/ana
      case "$field" in
        repo) r="/opt/$val" ;;
        user) u="$val" ;;
        home) h="/home/$val" ;;
      esac
      run bash -c "source '$LIB'; render_unit_to '$TMP/out.service' '$TMP/u.service' \"\$1\" \"\$2\" \"\$3\"" _ "$r" "$u" "$h"
      [ "$status" -ne 0 ]
      [ ! -e "$TMP/out.service" ]
      run bash -c "source '$LIB'; render_unit '$TMP/u.service' \"\$1\" \"\$2\" \"\$3\"" _ "$r" "$u" "$h"
      [ "$status" -ne 0 ]
      [[ "$output" != *"ExecStartPre"* ]]
    done
  done
}

@test "los instaladores usan render_unit_to, no redirect directo" {
  grep -q "render_unit_to" "$ROOT/install.sh"
  grep -q "render_unit_to" "$ROOT/scripts/install-watchdog.sh"
  grep -q "render_unit_to" "$ROOT/zeroclaw/install-daemon.sh"
}

@test "el ejemplo del incidente gates no declara el plugin con ~ (config por ruta absoluta)" {
  ! grep -n '"~/.savia/opencode/plugins/savia-gates"' "$ROOT/docs/incidents/2026-08-24-savia-gates-root-cause.md"
}

@test "los tres instaladores usan render_unit" {
  grep -q "render_unit" "$ROOT/install.sh"
  grep -q "render_unit" "$ROOT/scripts/install-watchdog.sh"
  grep -q "render_unit" "$ROOT/zeroclaw/install-daemon.sh"
}

@test "lista de usuarios genericos: fuente unica en el escaner (Check 10), el test la lee" {
  scan=$(grep -m1 '^HOME_GENERIC_USERS=' "$ROOT/scripts/confidentiality-scan.sh" | sed 's/^HOME_GENERIC_USERS="//; s/"$//' | tr '|' '\n' | grep -v '^$' | sort)
  [ -n "$scan" ]
  # el test de seguridad no duplica la lista: la lee del escaner
  grep -q 'HOME_GENERIC_USERS' "$ROOT/tests/structure/test-script-safety.bats"
  ! grep -qE '^[[:space:]]*generic="[a-z]+\|' "$ROOT/tests/structure/test-script-safety.bats"
  # el escaner usa su propia lista (no una copia en un case)
  grep -q '\$HOME_GENERIC_USERS' "$ROOT/scripts/confidentiality-scan.sh"
}

# --- aud14 render-placeholder (auditoría Codex 2026-12-17) ---

@test "render_unit: salto de linea en repo no inyecta directivas (P1)" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' \$'/opt/r\nExecStartPre=/bin/evil' ana /home/ana"
  [ "$status" -ne 0 ]
  [[ "$output" != *"ExecStartPre=/bin/evil"* ]]
}

@test "render_unit: salto de linea en usuario o home se rechaza (P1)" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' /opt/r \$'ana\nExecStartPre=/bin/evil' /home/ana"
  [ "$status" -ne 0 ]
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' /opt/r ana \$'/home/a\nX=1'"
  [ "$status" -ne 0 ]
}

@test "render_unit: usuario con caracteres no validos se rechaza" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' /opt/r 'a b' /home/ana"
  [ "$status" -ne 0 ]
}

@test "render_unit: espacios en la ruta no parten ExecStart (P2)" {
  printf '[Service]\nExecStart=/usr/bin/python3 /home/savia/savia/x.py --a\nWorkingDirectory=/home/savia/savia\n' > "$TMP/e.service"
  run bash -c "source '$LIB'; render_unit '$TMP/e.service' '/opt/mi repo' ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *'ExecStart=/usr/bin/python3 /opt/mi\srepo/x.py --a'* ]]
  [[ "$output" == *'WorkingDirectory=/opt/mi repo'* ]]
}

@test "render_unit: % se duplica para systemd (P2)" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' '/opt/100%x' ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WorkingDirectory=/opt/100%%x"* ]]
}

@test "render_unit: unidad sin ningun marcador falla (P2)" {
  printf '[Service]\nExecStart=/bin/true\n' > "$TMP/n.service"
  run bash -c "source '$LIB'; render_unit '$TMP/n.service' /opt/r ana /home/ana"
  [ "$status" -ne 0 ]
  [[ "$output" == *"marcador"* ]]
}

@test "render_unit: el valor no se reinterpreta como sed ni como marcador" {
  run bash -c "source '$LIB'; render_unit '$TMP/u.service' '/opt/a\\1/home/savia' ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *'WorkingDirectory=/opt/a\1/home/savia'* ]]
}

@test "render_unit: savia-bridge.service real con espacios: *Paths= y Documentation= escapados (P2)" {
  run bash -c "source '$LIB'; render_unit '$ROOT/scripts/savia-bridge.service' '/opt/a b' ana '/home/a b'"
  [ "$status" -eq 0 ]
  # systemd no aplica escapes C en *Paths=: la ruta con espacio va entre comillas dobles
  [[ "$output" == *'ReadOnlyPaths="/opt/a b"'* ]]
  [[ "$output" == *'ReadWritePaths="/home/a b/.savia/bridge"'* ]]
  [[ "$output" != *'\x20'* ]]
  [[ "$output" == *'Documentation=file:///opt/a%%20b/scripts/savia-bridge.py'* ]]
}

@test "render_unit: *Paths= con ruta sin espacios no lleva comillas" {
  run bash -c "source '$LIB'; render_unit '$ROOT/scripts/savia-bridge.service' /opt/repo ana /home/ana"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nReadOnlyPaths=/opt/repo\n'* ]]
  [[ "$output" == *$'\nReadWritePaths=/home/ana/.savia/bridge\n'* ]]
}

@test "render_unit: *Paths= con comilla doble en la ruta se rechaza" {
  run bash -c "source '$LIB'; render_unit '$ROOT/scripts/savia-bridge.service' '/opt/a\"b c' ana /home/ana"
  [ "$status" -ne 0 ]
  [[ "$output" == *"comillas"* ]]
}
