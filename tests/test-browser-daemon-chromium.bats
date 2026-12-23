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
  # stderr aparte: los avisos de conexiones bloqueadas no son parte del JSON.
  output="$("${NAV_GUARD_PYTHON:-python3}" "$ROOT/tests/nav_guard_chromium_check.py" "$ROOT/scripts" "$TMPD" 2>"$TMPD/err")" \
    || { printf '%s\n' "$output"; tail -20 "$TMPD/err"; return 1; }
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


@test "Chromium real: DNS rebinding tras la validación no llega al servidor privado (IP fijada en la conexión)" {
  chromium_check
  [ "$(chromium_field rebind priv_hits)" = "0" ]
  [ "$(chromium_field rebind body)" = "PUB-OK" ]
  [ "$(chromium_field flip priv_hits)" = "0" ]
}

@test "Chromium real: los subrecursos hacia destinos privados o rebindeados no le envían ninguna petición" {
  chromium_check
  [ "$(chromium_field subresource body)" = "SUB" ]
  [ "$(chromium_field subresource priv_hits)" = "0" ]
}
