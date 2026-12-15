#!/usr/bin/env bats
# Auditoría externa (Codex) de los gates de salida: pre-push-security-gate,
# pre-push-bats-critical y pre-output-validator. Todo en un directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  # Clave de ejemplo montada en ejecución para no dejar un literal en el repo.
  KEY_BODY="IOSFODNN7EXAMPLE"
  KEY="AKIA${KEY_BODY}"
}

teardown() { rm -rf "$T"; }

# ── Gate de secretos: todas las referencias del stdin ────────────────────────

mk_gate() {
  SB="$T/repo"
  mkdir -p "$SB/scripts" "$SB/.claude/hooks/lib" "$T/fakebin" "$T/safebin"
  cp "$REPO_ROOT/scripts/pre-push-security-gate.sh" "$SB/scripts/"
  cp "$REPO_ROOT/.claude/hooks/lib/gate-result.sh" "$SB/.claude/hooks/lib/"
  printf 'output/\n' > "$SB/.gitignore"
  local t
  for t in bash env python3 grep mktemp date mkdir rm cat sed head tr basename dirname; do
    command -v "$t" >/dev/null 2>&1 && ln -sf "$(command -v "$t")" "$T/safebin/$t"
  done
  # gitleaks simulado: anota cada invocación; falla si el rango pedido es GL_FAIL_ON
  cat > "$T/fakebin/gitleaks" <<'EOS'
#!/usr/bin/env bash
lo=""
for a in "$@"; do
  case "$a" in --log-opts=*) lo="${a#--log-opts=}"; printf '%s\n' "$lo" >> "$GL_CALLS";; esac
done
[[ -n "${GL_FAIL_ON:-}" && "$lo" == "$GL_FAIL_ON" ]] && exit 1
exit 0
EOS
  chmod +x "$T/fakebin/gitleaks"
  ln -sf "$T/fakebin/gitleaks" "$T/safebin/gitleaks"
  export GL_CALLS="$T/gl-calls"
  S1="1111111111111111111111111111111111111111"
  S2="2222222222222222222222222222222222222222"
  S3="3333333333333333333333333333333333333333"
  S4="4444444444444444444444444444444444444444"
}

@test "AUD4-01: con dos refs en el stdin se escanea el rango de cada una" {
  mk_gate
  run env PATH="$T/safebin" bash "$SB/scripts/pre-push-security-gate.sh" \
    < <(printf 'a %s a %s\nb %s b %s\n' "$S1" "$S2" "$S3" "$S4")
  [ "$status" -eq 0 ]
  grep -qxF "$S2..$S1" "$GL_CALLS"
  grep -qxF "$S4..$S3" "$GL_CALLS"
}

@test "AUD4-02: un secreto solo en la segunda ref bloquea el push" {
  mk_gate
  run env PATH="$T/safebin" GL_FAIL_ON="$S4..$S3" \
    bash "$SB/scripts/pre-push-security-gate.sh" \
    < <(printf 'a %s a %s\nb %s b %s\n' "$S1" "$S2" "$S3" "$S4")
  [ "$status" -eq 1 ]
}

@test "AUD4-03: una ref de borrado entre dos válidas no impide escanear la otra" {
  mk_gate
  Z="0000000000000000000000000000000000000000"
  run env PATH="$T/safebin" GL_FAIL_ON="$S4..$S3" bash "$SB/scripts/pre-push-security-gate.sh" \
    < <(printf 'a %s a %s\nd %s d %s\nb %s b %s\n' "$S1" "$S2" "$Z" "$S2" "$S3" "$S4")
  [ "$status" -eq 1 ]
}

# ── Runner BATS selectivo: test mapeado que falta ────────────────────────────

mk_repo() {
  R="$T/r"
  mkdir -p "$R/tests" "$R/scripts"
  git -C "$R" init -q -b main
  git -C "$R" config user.email t@t
  git -C "$R" config user.name t
  printf '#!/usr/bin/env bats\n@test "ok" { true; }\n' > "$R/tests/test-foo.bats"
  printf '#!/bin/sh\n' > "$R/scripts/foo.sh"
  git -C "$R" add -A
  git -C "$R" commit -q -m base
  git -C "$R" update-ref refs/remotes/origin/main HEAD
  git -C "$R" checkout -q -b work
}

run_runner() {
  run env -u SAVIA_PRE_PUSH_BATS_ACTIVE -u SAVIA_RETIRED_TESTS REPO_ROOT="$R" bash -c "cd '$R' && bash '$REPO_ROOT/scripts/pre-push-bats-critical.sh'"
}

@test "AUD4-04: un test mapeado eliminado bloquea y no anuncia que pasó" {
  mk_repo
  git -C "$R" rm -q tests/test-foo.bats
  git -C "$R" commit -q -m del
  run_runner
  [ "$status" -eq 1 ]
  [[ "$output" != *"passed"* ]]
  [[ "$output" == *"test-foo.bats"* ]]
  # Sin SAVIA_RETIRED_TESTS definida (uso normal): el mensaje y el recuento deben salir,
  # no un aborto por «variable sin asignar» (set -u) que solo conserva el exit 1.
  [[ "$output" == *"mapped test missing"* ]]
  [[ "$output" == *"failed or missing"* ]]
  [[ "$output" != *"sin asignar"* && "$output" != *"unbound variable"* ]]
}

@test "AUD4-05: test mapeado que existe y pasa sigue dando exit 0" {
  mk_repo
  printf '@test "ok2" { true; }\n' >> "$R/tests/test-foo.bats"
  git -C "$R" commit -q -am mod
  run_runner
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 related test file(s) passed"* ]]
}

# ── Validador de salida sin jq ───────────────────────────────────────────────

mk_nojq() {
  mkdir -p "$T/nojq"
  local t
  for t in bash env grep sed timeout cat head tr date; do
    command -v "$t" >/dev/null 2>&1 && ln -sf "$(command -v "$t")" "$T/nojq/$t"
  done
}

@test "AUD4-06: sin jq, un JSON de hook con el token en escapes unicode bloquea" {
  mk_nojq
  # \u0041 = A: tras decodificar, el comando contiene la clave completa
  local json="{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo \\u0041KIA${KEY_BODY}\"}}"
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "$json"
  [ "$status" -eq 2 ]
}

@test "AUD4-07: sin jq, el texto plano sigue evaluándose como antes" {
  mk_nojq
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "echo hola"
  [ "$status" -eq 0 ]
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "echo $KEY"
  [ "$status" -eq 2 ]
}

# ── Segunda ronda de la revisión independiente (Codex, HOLD) ─────────────────

@test "AUD4-08 (P1): sin gitleaks y sin variable, el gate bloquea por defecto (fallo cerrado)" {
  mk_gate
  unlink "$T/safebin/gitleaks"
  run env PATH="$T/safebin" bash "$SB/scripts/pre-push-security-gate.sh" <<< "r $S1 r $S2"
  [ "$status" -eq 1 ]
  [[ "$output" == *"push bloqueado"* ]]
  [[ "$output" != *"Push continúa"* ]]
}

@test "AUD4-09 (P1): sin gitleaks, SAVIA_GATE_UNKNOWN=warn sigue siendo la salida explícita" {
  mk_gate
  unlink "$T/safebin/gitleaks"
  run env PATH="$T/safebin" SAVIA_GATE_UNKNOWN=warn bash "$SB/scripts/pre-push-security-gate.sh" <<< "r $S1 r $S2"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Push continúa SIN escaneo"* ]]
}

@test "AUD4-10 (P2): sin jq, un JSON de hook multilínea con el token escapado bloquea" {
  mk_nojq
  printf '{\n  "tool_name": "Bash",\n  "tool_input": {"command": "echo \\u0041KIA%s"}\n}\n' "$KEY_BODY" > "$T/in.json"
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" < "$T/in.json"
  [ "$status" -eq 2 ]
}

# ── Tercera ronda (revisora independiente r1) ────────────────────────────────

@test "AUD4-11 (P2): sin jq, un JSON de hook de una herramienta de solo lectura no se bloquea" {
  mk_nojq
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< '{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'
  [ "$status" -eq 0 ]
  printf '{\n  "tool_name": "Grep",\n  "tool_input": {"pattern": "x"}\n}\n' > "$T/in.json"
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" < "$T/in.json"
  [ "$status" -eq 0 ]
}

@test "AUD4-12 (P2): sin jq, Bash/Write/Edit siguen bloqueando y un nombre ilegible también" {
  mk_nojq
  local n
  for n in Bash Write Edit; do
    run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"tool_name\":\"$n\",\"tool_input\":{}}"
    [ "$status" -eq 2 ]
  done
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< '{"tool_name":{"x":1},"tool_input":{}}'
  [ "$status" -eq 2 ]
  # un "tool_name":"Read" metido dentro del comando (comillas escapadas) no engaña
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< '{"tool_name":"Bash","tool_input":{"command":"echo \"tool_name\":\"Read\""}}'
  [ "$status" -eq 2 ]
}

@test "AUD4-15 (P2): sin jq, un tool_name escapado o anidado no deja pasar un Bash con secreto" {
  mk_nojq
  # escaped: la clave real va con comillas escapadas (\") dentro de un envoltorio
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"tool_name\":\"Rea\\u0064\",\"tool_input\":{\"command\":\"echo ${KEY}\"},\"tool_name\":\"Bash\"}"
  [ "$status" -eq 2 ]
  # nested: un tool_name "Read" dentro de tool_input precede al real "Bash"
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"tool_input\":{\"tool_name\":\"Read\",\"command\":\"echo ${KEY}\"},\"tool_name\":\"Bash\"}"
  [ "$status" -eq 2 ]
  # el JSON de una herramienta de solo lectura legítima sigue pasando
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< '{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'
  [ "$status" -eq 0 ]
}

@test "AUD4-16 (P2): sin jq, una clave tool_name escapada (\\u0074ool_name) no evade el recuento" {
  mk_nojq
  # revisión r3: la clave escapada vale "Bash" para jq; la literal dice Read
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"tool_name\":\"Read\",\"\\u0074ool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo \\u0041KIA${KEY_BODY}\"}}"
  [ "$status" -eq 2 ]
  # variante con un carácter intermedio escapado
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"tool_nam\\u0065\":\"Bash\",\"tool_name\":\"Read\",\"tool_input\":{\"command\":\"echo ${KEY}\"}}"
  [ "$status" -eq 2 ]
}

@test "AUD4-17 (P2): sin jq, un JSON con solo la clave tool_name escapada y token escapado bloquea (revisión r4)" {
  mk_nojq
  # sin ninguna clave "tool_name" literal: jq lee "Bash" y decodifica el token
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "{\"\\u0074ool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo \\u0041KIA${KEY_BODY}\"}}"
  [ "$status" -eq 2 ]
  # mismo caso en varias líneas
  printf '{\n"\\u0074ool_name":"Bash",\n"tool_input":{"command":"echo \\u0041KIA%s"}}\n' "$KEY_BODY" > "$T/in2.json"
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" < "$T/in2.json"
  [ "$status" -eq 2 ]
  # clave literal ausente y valor de herramienta de solo lectura legítimo sin escapes: sigue pasando como texto no-hook
  run env PATH="$T/nojq" bash "$REPO_ROOT/scripts/pre-output-validator.sh" <<< "echo hola"
  [ "$status" -eq 0 ]
}

@test "AUD4-13 (P2): un test retirado a propósito y declarado no bloquea el runner" {
  mk_repo
  git -C "$R" rm -q tests/test-foo.bats
  git -C "$R" commit -q -m del
  run env -u SAVIA_PRE_PUSH_BATS_ACTIVE REPO_ROOT="$R" SAVIA_RETIRED_TESTS="tests/test-foo.bats" bash -c "cd '$R' && bash '$REPO_ROOT/scripts/pre-push-bats-critical.sh'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"retirado"* ]]
}

@test "AUD4-14 (P2): declarar otro test como retirado no ampara al que falta" {
  mk_repo
  git -C "$R" rm -q tests/test-foo.bats
  git -C "$R" commit -q -m del
  run env -u SAVIA_PRE_PUSH_BATS_ACTIVE REPO_ROOT="$R" SAVIA_RETIRED_TESTS="tests/test-otro.bats" bash -c "cd '$R' && bash '$REPO_ROOT/scripts/pre-push-bats-critical.sh'"
  [ "$status" -eq 1 ]
}
