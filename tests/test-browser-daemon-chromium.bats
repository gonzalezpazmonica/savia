#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPD="$(mktemp -d)"
}

teardown() { rm -rf "$TMPD"; }

# Chromium real: 127.0.0.1 hace de destino público y 127.0.0.2 de privado.
chromium_check() {
  command -v openssl >/dev/null
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMPD/k.pem" -out "$TMPD/c.pem" -days 2 \
    -subj /CN=localhost -addext "subjectAltName=IP:127.0.0.1,IP:127.0.0.2" >/dev/null 2>&1 || return 1
  run "${NAV_GUARD_PYTHON:-python3}" "$ROOT/tests/nav_guard_chromium_check.py" "$ROOT/scripts" "$TMPD"
  [ "$status" -eq 0 ]
}

chromium_field() { # caso campo
  python3 -c "import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]][sys.argv[3]])" "$output" "$1" "$2"
}

@test "Chromium real: cadenas de dos y tres saltos hacia el servidor privado no le envían ninguna petición" {
  chromium_check
  [ "$(chromium_field hop1 priv_hits)" = "0" ]
  [ "$(chromium_field hop2 priv_hits)" = "0" ]
  [ "$(chromium_field hop3 priv_hits)" = "0" ]
  [ "$(chromium_field loop priv_hits)" = "0" ]
}

@test "Chromium real: navegación pública legítima, redirección pública, cookie y POST de formulario funcionan" {
  chromium_check
  [ "$(chromium_field legit body)" = "PUB-OK" ]
  [ "$(chromium_field legit_redirect body)" = "PUB-OK" ]
  [[ "$(chromium_field legit_redirect url)" == */home ]]
  [ "$(chromium_field cookie body)" = "CK=sid=abc" ]
  [ "$(chromium_field form body)" = "POSTED=a=1" ]
}

