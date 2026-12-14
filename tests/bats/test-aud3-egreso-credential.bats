#!/usr/bin/env bats
# test-aud3-egreso-credential.bats — arreglos de la auditoría externa de egreso
# (credential-egress.sh). Todo en directorios temporales; sin red ni ~/.savia.

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  EGRESS="$REPO_ROOT/scripts/credential-egress.sh"
  export EGRESS
  export SAVIA_CRED_STORE_DIR="$BATS_TEST_TMPDIR/store"
  mkdir -p "$SAVIA_CRED_STORE_DIR"
  # El gate escribe sus denegaciones en una raíz temporal, nunca en el repo.
  export PROJECT_ROOT="$BATS_TEST_TMPDIR/root"
  mkdir -p "$PROJECT_ROOT/output" "$PROJECT_ROOT/engagements/default"
  cp "$REPO_ROOT/engagements/default/egress.yaml" "$PROJECT_ROOT/engagements/default/egress.yaml"
}

# ── P1: el diagnóstico no imprime el valor ────────────────────────────────────

@test "aud3 P1: audit no imprime el valor de ghp_ ni de PAT=, solo fichero:línea:categoría" {
  local root="$BATS_TEST_TMPDIR/aud"
  mkdir -p "$root/scripts" "$root/.claude"
  printf 'T=ghp_%s\n' "ZZZZ9999ZZZZ9999ZZZZ9999ZZZZ9999ZZZZ" > "$root/scripts/leak.sh"
  printf 'PAT = %s\n' "ZZZZ9999ZZZZ9999ZZZZ9999ZZZZ9999ZZZZ9999ZZZZ" > "$root/.claude/leak2.sh"
  run "$EGRESS" audit "$root"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"scripts/leak.sh:1:"* ]]
  [[ "$output" == *"leak2.sh:1:"* ]]
  [[ "$output" != *"ZZZZ9999"* ]]
}

@test "aud3 P1: audit no imprime la línea de cat PAT_FILE, solo localización" {
  local root="$BATS_TEST_TMPDIR/aud2"
  mkdir -p "$root/scripts"
  printf 'curl -H "Authorization: $(cat $PAT_FILE)" MARCADOR-SECRETO-777\n' > "$root/scripts/a.sh"
  run "$EGRESS" audit "$root"
  [[ "$output" == *"scripts/a.sh:1:"* ]]
  [[ "$output" != *"MARCADOR-SECRETO-777"* ]]
}

# ── P2: raíz inexistente / truncado silencioso ────────────────────────────────

@test "aud3 P2: audit con raíz inexistente falla con mensaje" {
  run "$EGRESS" audit "$BATS_TEST_TMPDIR/no-existe"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"no existe"* ]]
}

@test "aud3 P2: audit no trunca en silencio (14 hallazgos se cuentan)" {
  local root="$BATS_TEST_TMPDIR/aud3" i
  mkdir -p "$root/scripts"
  for i in $(seq 1 14); do
    printf 'T=ghp_%s\n' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa$i" > "$root/scripts/l$i.sh"
  done
  run "$EGRESS" audit "$root"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"14 hallazgos"* ]]
}

# ── P2: almacén truncado ──────────────────────────────────────────────────────

@test "aud3 P2: store con keys.json truncado falla y no lo sustituye" {
  printf '{"a": "v2:xx' > "$SAVIA_CRED_STORE_DIR/keys.json"
  local before; before=$(sha256sum < "$SAVIA_CRED_STORE_DIR/keys.json")
  run bash -c 'printf "%s" "valor-1" | "$EGRESS" store nueva'
  [[ "$status" -ne 0 ]]
  [[ "$(sha256sum < "$SAVIA_CRED_STORE_DIR/keys.json")" == "$before" ]]
}

@test "aud3 P2: status con keys.json truncado falla" {
  printf '{"a": "v2:xx' > "$SAVIA_CRED_STORE_DIR/keys.json"
  run "$EGRESS" status
  [[ "$status" -ne 0 ]]
}

@test "aud3 P2: escrituras concurrentes no pierden claves" {
  local i
  for i in 1 2 3 4 5 6; do
    ( printf '%s' "valor-$i" | "$EGRESS" store "k$i" >/dev/null ) &
  done
  wait
  run "$EGRESS" status
  for i in 1 2 3 4 5 6; do [[ "$output" == *"  - k$i"* ]]; done
}

# ── P2: descifrado parcial ────────────────────────────────────────────────────

@test "aud3 P2: resolve rechaza salida parcial de un openssl que falla" {
  printf '%s' "valor-real-1" | "$EGRESS" store pat-test >/dev/null
  mkdir -p "$BATS_TEST_TMPDIR/fake"
  printf '#!/bin/sh\nprintf parcial\nexit 1\n' > "$BATS_TEST_TMPDIR/fake/openssl"
  chmod +x "$BATS_TEST_TMPDIR/fake/openssl"
  PATH="$BATS_TEST_TMPDIR/fake:$PATH" run "$EGRESS" resolve pat-test --dest github.com
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"parcial"* ]]
}

# ── P2: la política de egreso se aplica antes de resolver ─────────────────────

@test "aud3 P2: run en modo aislado no entrega el descriptor al hijo" {
  printf '%s' "valor-real-2" | "$EGRESS" store pat-test >/dev/null
  SAVIA_ISOLATED_MODE=1 run "$EGRESS" run --dest github.com bash -c 'test -r "$1" && echo LEGIBLE' _ savia:cred:pat-test
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"LEGIBLE"* ]]
}

@test "aud3 P2: resolve en modo aislado no imprime el valor" {
  printf '%s' "valor-real-3" | "$EGRESS" store pat-test >/dev/null
  SAVIA_ISOLATED_MODE=1 run "$EGRESS" resolve pat-test --dest github.com
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"valor-real-3"* ]]
}

@test "aud3 P2: con la política permitiendo el destino, run sigue funcionando" {
  printf '%s' "valor-real-4" | "$EGRESS" store pat-test >/dev/null
  run "$EGRESS" run --dest github.com bash -c 'echo "ok:$(cat "$1")"' _ savia:cred:pat-test
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"ok:valor-real-4"* ]]
}
