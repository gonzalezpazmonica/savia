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

@test "lista de usuarios genericos del test = la del escaner (Check 10)" {
  scan=$(grep -A1 'case "$HOME_USER" in' "$ROOT/scripts/confidentiality-scan.sh" | grep -o '""|[^)]*' | tr -d '"' | tr '|' '\n' | grep -v '^$' | sort)
  tst=$(grep -o 'case "\$real" in [^)]*' "$ROOT/tests/structure/test-script-safety.bats" | sed 's/case "\$real" in //' | tr -d '"' | tr '|' '\n' | grep -v '^$' | sort)
  [ -n "$scan" ]
  [ "$scan" = "$tst" ]
}
