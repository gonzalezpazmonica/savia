#!/usr/bin/env bats
# Ref: docs/specs/SE-501-derivados-fuera-de-las-pr.spec.md (opción B, corte S2 y AC-12)
# Las reglas no mandan firmar la PR: sign/resign están retirados (salen con 2) y
# .confidentiality-signature es derivado prohibido en el diff (G20).

ROOT="$BATS_TEST_DIRNAME/.."
PATTERN='confidentiality-sign\.sh"?`? +(re)?sign|git add [^`]*\.confidentiality-signature|--sign-only'
INSTRUCTION_DIRS=(docs/rules)

# offenders <raíz> — líneas de instrucciones que mandan firmar o versionar la firma.
offenders() {
  local d
  for d in "${INSTRUCTION_DIRS[@]}"; do
    [ -d "$1/$d" ] || continue
    grep -rnE -e "$PATTERN" "$1/$d"
  done
  return 0
}

setup() { TMP="$BATS_TEST_TMPDIR/fx"; mkdir -p "$TMP/docs/rules/domain"; }

@test "SE-501: la premisa sigue vigente — sign sale con 2 y no escribe firma" {
  CONFIDENTIALITY_SIG_FILE="$TMP/sig" run bash "$ROOT/scripts/confidentiality-sign.sh" sign
  [ "$status" -eq 2 ]
  [[ "$output" == *"retirado (SE-501)"* ]]
  [ ! -e "$TMP/sig" ]
}

@test "SE-501: el detector caza la instrucción de firmar y la de commitear la firma" {
  echo '4. `bash scripts/confidentiality-sign.sh sign` — firma' > "$TMP/docs/rules/domain/a.md"
  echo 'COMMIT: git add .confidentiality-signature && git commit' > "$TMP/docs/rules/domain/r.md"
  run offenders "$TMP"
  [[ "$output" == *"a.md:1:"* ]]
  [[ "$output" == *"r.md:1:"* ]]
}

@test "SE-501: el detector no marca verify, verify-main ni status" {
  printf '%s\n' 'bash scripts/confidentiality-sign.sh verify-main <sha>' \
    'confidentiality-sign.sh verify' 'confidentiality-sign.sh status' > "$TMP/docs/rules/domain/ok.md"
  run offenders "$TMP"
  [ -z "$output" ]
}

# El control caza órdenes (sign, resign, git add de la firma), no prosa que describa la firma.
@test "SE-501: ninguna regla manda ejecutar sign/resign ni versionar la firma" {
  run offenders "$ROOT"
  [ -z "$output" ] || { echo "$output"; false; }
}

@test "SE-501 negativo: reject de variantes — resign, ruta entre comillas y --sign-only fallan el control" {
  printf '%s\n' 'confidentiality-sign.sh resign' 'bash "$ROOT/scripts/confidentiality-sign.sh" sign' \
    '/confidentiality-check --sign-only' > "$TMP/docs/rules/domain/v.md"
  run offenders "$TMP"
  [ "$(grep -c 'v\.md:' <<<"$output")" -eq 3 ]
}

@test "SE-501 negativo: un argumento inválido o missing de la firma falla sin escribir nada" {
  CONFIDENTIALITY_SIG_FILE="$TMP/sig" run bash "$ROOT/scripts/confidentiality-sign.sh" firma-invalida
  [ "$status" -ne 0 ]
  CONFIDENTIALITY_SIG_FILE="$TMP/sig" run bash "$ROOT/scripts/confidentiality-sign.sh" resign
  [ "$status" -eq 2 ]
  [ ! -e "$TMP/sig" ]
}

@test "SE-501 borde: árbol empty y directorio nonexistent no producen hallazgos ni error" {
  run offenders "$TMP"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run offenders "$TMP/nonexistent"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "SE-501 borde: un fichero de cero bytes (zero) no produce hallazgos" {
  : > "$TMP/docs/rules/domain/vacio.md"
  run offenders "$TMP"
  [ -z "$output" ]
}

@test "SE-501: el script de firma mantiene set -uo pipefail" {
  grep -q '^set -uo pipefail' "$ROOT/scripts/confidentiality-sign.sh"
}

@test "SE-501: la regla de cierre de PR usa el escaneo vigente" {
  grep -q 'confidentiality-scan\.sh --pr' "$ROOT/docs/rules/domain/pr-signing-protocol.md"
}

# step_of <regex> — número del primer paso del protocolo cuya línea casa con <regex>.
step_of() {
  awk -v re="$1" '/^[0-9]+\. / && $0 ~ re { sub(/\..*/, ""); print; exit }' \
    "$ROOT/docs/rules/domain/pr-signing-protocol.md"
}

@test "SE-501: el protocolo hace commit antes de escanear (--pr no ve lo no commiteado) y publica después" {
  local commit scan push
  commit="$(step_of 'COMMIT')"
  scan="$(step_of 'confidentiality-scan\\.sh --pr')"
  push="$(step_of 'push')"
  echo "commit=$commit scan=$scan push=$push"
  [ -n "$commit" ] && [ -n "$scan" ] && [ -n "$push" ]
  [ "$commit" -lt "$scan" ]
  [ "$scan" -lt "$push" ]
}

@test "SE-501: tras un commit posterior se manda repetir CI, commit y escaneo" {
  local ci commit scan
  ci="$(step_of 'validate-ci-local')"
  commit="$(step_of 'COMMIT')"
  scan="$(step_of 'confidentiality-scan\\.sh --pr')"
  grep -qF "repite los pasos $ci, $commit y $scan" "$ROOT/docs/rules/domain/pr-signing-protocol.md"
}

@test "SE-501: el índice de reglas anuncia el título vigente del protocolo de cierre" {
  local title
  title="$(sed -n 's/^# //p' "$ROOT/docs/rules/domain/pr-signing-protocol.md" | head -1)"
  [ -n "$title" ]
  grep -F '[`pr-signing-protocol.md`]' "$ROOT/docs/rules/domain/INDEX.md" | grep -qF "| $title |"
}

@test "SE-501: comentarios y mensajes de push-pr no dicen que firme la PR" {
  run grep -nE 'sign \+|→ Sign|re-sign|firma \+|CHANGELOG, firma|publicada y firmada|publicada, firmada|no firma|nunca firma|firmar o empujar' "$ROOT/scripts/push-pr.sh"
  echo "$output"
  [ "$status" -eq 1 ]
}

@test "SE-501: el cuerpo de PR de push-pr no afirma que se haya firmado" {
  run grep -c '\] Signed' "$ROOT/scripts/push-pr.sh"
  [ "$output" = "0" ]
}
