#!/usr/bin/env bats
# Ref: docs/specs/SE-465-pinned-install-dependencies.spec.md (S2, G2)
# Instaladores remotos: el arnés Docker no canaliza NodeSource a bash y el
# instalador de Ollama que se guarda en caché está fijado y verificado.

ROOT="$BATS_TEST_DIRNAME/.."
LIB="$ROOT/scripts/lib/verified-installer.sh"
DF="$ROOT/docker/savia-test/Dockerfile"

setup() {
  T="$(mktemp -d "$BATS_TEST_TMPDIR/s2.XXXXXX")"
  mkdir -p "$T/bin" "$T/home"
  # curl falso: con -o escribe $FAKE_BODY; la descarga del binario falla.
  cat > "$T/bin/curl" <<'STUB'
#!/usr/bin/env bash
out="" url=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift 2 ;; http*) url="$1"; shift ;; *) shift ;; esac
done
case "$url" in *.tar.zst|*.tgz) exit 22 ;; esac
if [ -n "$out" ]; then printf '%s\n' "${FAKE_BODY:-echo alterado}" > "$out"; fi
exit 0
STUB
  printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/ollama"
  chmod +x "$T/bin/curl" "$T/bin/ollama"
}

sha_of() { printf '%s\n' "$1" | sha256sum | cut -d' ' -f1; }

dl() { # sha destino
  run env PATH="$T/bin:$PATH" FAKE_BODY="echo ok" bash -c \
    "source '$LIB'; savia_download_verified https://example.invalid/i.sh '$1' '$2'"
}

@test "#76 el checker no encuentra tuberías a shell en docker/savia-test" {
  run bash "$ROOT/scripts/check-pinned-installs.sh" --root "$ROOT" --no-exceptions
  [[ "$output" == *"SUMMARY "* ]]
  [ "$(grep -c '^docker/savia-test/Dockerfile:' <<< "$output")" -eq 0 ]
  [ "$(grep -c 'deb.nodesource.com' "$DF")" -eq 0 ]
}

@test "#76 la base es node >= 22 fijada por digest (lo que exige claude-code)" {
  grep -Eq '^FROM node:(2[2-9]|[3-9][0-9])(\.[0-9]+)*-[a-z-]+@sha256:[0-9a-f]{64}$' "$DF"
}

@test "descarga verificada: con el hash correcto deja el fichero ejecutable" {
  dl "$(sha_of 'echo ok')" "$T/out.sh"
  [ "$status" -eq 0 ]
  [ -x "$T/out.sh" ]
  [ "$(cat "$T/out.sh")" = "echo ok" ]
}

@test "descarga verificada: con hash distinto falla y no deja destino" {
  printf 'viejo\n' > "$T/out.sh"
  dl "$(sha_of 'otra cosa')" "$T/out.sh"
  [ "$status" -eq 4 ]
  [ ! -e "$T/out.sh" ]
}

@test "descarga verificada: un hash mal formado no descarga nada" {
  dl "abc" "$T/out.sh"
  [ "$status" -eq 2 ]
  [ ! -e "$T/out.sh" ]
}

@test "emergency-plan no guarda en caché un instalador que no cuadra con el hash" {
  cache="$T/home/.pm-workspace-emergency"
  mkdir -p "$cache"
  printf 'instalador sin verificar\n' > "$cache/ollama-install.sh"
  run env HOME="$T/home" PATH="$T/bin:$PATH" bash "$ROOT/scripts/emergency-plan.sh" --model qwen2.5:3b
  [ "$status" -eq 0 ]
  [ ! -e "$cache/ollama-install.sh" ]
  [[ "$output" == *"SHA-256"* ]]
}
