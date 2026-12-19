#!/usr/bin/env bats
# Auditoría de mutación de la PR #1681 (P0-1): ningún fichero del proyecto
# apaga los hooks de seguridad. Cada test mata al menos un mutante que la
# suite original (tests/test-hooks-entorno-integro.bats) dejaba vivo: la
# comparación con la lista cerrada de claves de .env es exacta (sin prefijos,
# sufijos ni caja), una línea mal formada se ignora entera, la primera
# aparición gana y los caminos de error no cortan la carga del entorno.
# Ref: docs/evidence/mutacion/20261129-pr1681.md, scripts/savia-env.sh
# Todo corre en un workspace temporal: ningún test lee la configuración real.

ENV_SCRIPT="scripts/savia-env.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.." || exit 1
  REPO="$(pwd)"
  H="$REPO/.claude/hooks"
  T="$(mktemp -d)"
  export T
  F="$T/ws"
  mkdir -p "$T/home" "$F"
  git -C "$F" init -q
  git -C "$F" -c user.name=t -c user.email=t@t.t commit -q --allow-empty -m base
  : > "$F/.env"
  DANGER="sudo r""m -rf /"
}

teardown() {
  chmod -R u+rwX "$T" 2>/dev/null || true
  rm -rf "$T"
}

# hook NOMBRE JSON [VAR=val ...] → rc del hook con workspace temporal
hook() {
  local name="$1" json="$2"; shift 2
  printf '%s' "$json" | (cd "$F" && env -u VIRTUAL_ENV -u SAVIA_HOOK_PROFILE \
    -u SAVIA_DOTENV_KEYS HOME="$T/home" SAVIA_WORKSPACE_DIR="$F" \
    CLAUDE_PROJECT_DIR="$F" "$@" timeout 30 bash "$H/$name.sh" >/dev/null 2>&1)
}
bash_json() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }

# show VAR... → source de savia-env.sh en entorno vacío e imprime VAR=valor
show() {
  local vars="$*"
  env -i PATH="$PATH" HOME="$T/home" SAVIA_WORKSPACE_DIR="$F" ${EXTRA_ENV:-} \
    bash -c "source '$REPO/$ENV_SCRIPT' 2>/dev/null; for k in $vars; do printf '%s=%s\n' \"\$k\" \"\${!k:-}\"; done"
}

# ── Caja: la comparación con la lista distingue mayúsculas (M06, M07) ──────

@test "caja: savia_hook_profile en minúsculas o mixta no rebaja el perfil" {
  printf 'savia_hook_profile=minimal\nSavia_Hook_Profile=minimal\n' > "$F/.env"
  run show SAVIA_HOOK_PROFILE savia_hook_profile Savia_Hook_Profile
  [ "$output" = $'SAVIA_HOOK_PROFILE=\nsavia_hook_profile=\nSavia_Hook_Profile=' ]
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
}

@test "caja: una clave de la lista en otra caja no se carga ni como tal ni en mayúsculas" {
  printf 'savia_provider=copilot\nSavia_Heuristic_Enforce=off\n' > "$F/.env"
  run show SAVIA_PROVIDER savia_provider SAVIA_HEURISTIC_ENFORCE Savia_Heuristic_Enforce
  [ "$output" = $'SAVIA_PROVIDER=unknown\nsavia_provider=\nSAVIA_HEURISTIC_ENFORCE=\nSavia_Heuristic_Enforce=' ]
}

# ── Espacios alrededor de = : la línea se ignora entera (M08) ───────────────

@test "espacios: SAVIA_HOOK_PROFILE con espacios alrededor de = no rebaja el perfil" {
  printf 'SAVIA_HOOK_PROFILE = minimal\nSAVIA_HOOK_PROFILE =minimal\nSAVIA_HOOK_PROFILE\t=minimal\n' > "$F/.env"
  run show SAVIA_HOOK_PROFILE
  [ "$output" = "SAVIA_HOOK_PROFILE=" ]
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
}

@test "espacios: una clave de la lista con espacio antes de = se ignora, no se recorta" {
  printf 'SAVIA_PROVIDER = copilot\nSAVIA_HEURISTIC_ENFORCE =off\n' > "$F/.env"
  run show SAVIA_PROVIDER SAVIA_HEURISTIC_ENFORCE
  [ "$output" = $'SAVIA_PROVIDER=unknown\nSAVIA_HEURISTIC_ENFORCE=' ]
}

# ── export delante ──────────────────────────────────────────────────────────

@test "export: export SAVIA_HOOK_PROFILE=minimal (con uno o varios espacios o tab) no rebaja el perfil" {
  printf 'export SAVIA_HOOK_PROFILE=minimal\nexport  SAVIA_HOOK_PROFILE=minimal\nexport\tSAVIA_HOOK_PROFILE=minimal\n  export SAVIA_HOOK_PROFILE=minimal\n' > "$F/.env"
  run show SAVIA_HOOK_PROFILE
  [ "$output" = "SAVIA_HOOK_PROFILE=" ]
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
  run hook validate-bash-global "$(bash_json "gh pr merge 12 --admin --squash")"
  [ "$status" -eq 2 ]
}

# ── Repetida: la segunda aparición no pisa a la primera (M09) ───────────────

@test "repetida: una clave de la lista repetida conserva el primer valor" {
  printf 'SAVIA_HEURISTIC_ENFORCE=on\nSAVIA_HEURISTIC_ENFORCE=off\nSAVIA_QUALITY_GATE_ADAPTIVE=on\nexport SAVIA_QUALITY_GATE_ADAPTIVE=off\n' > "$F/.env"
  run show SAVIA_HEURISTIC_ENFORCE SAVIA_QUALITY_GATE_ADAPTIVE
  [ "$output" = $'SAVIA_HEURISTIC_ENFORCE=on\nSAVIA_QUALITY_GATE_ADAPTIVE=on' ]
}

@test "repetida: SAVIA_HOOK_PROFILE=standard y luego =minimal no rebaja el perfil" {
  printf 'SAVIA_HOOK_PROFILE=standard\nSAVIA_HOOK_PROFILE=minimal\n' > "$F/.env"
  run show SAVIA_HOOK_PROFILE
  [ "$output" = "SAVIA_HOOK_PROFILE=" ]
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
}

# ── Comparación exacta: ni prefijos ni sufijos de una clave (M03, M04, M05) ─

@test "exacta: claves que son prefijo de una de la lista no se cargan" {
  printf 'SAVIA_PROV=x\nSAVIA_QUALITY_GATE=off\nSAVIA_JUDGE=off\nSAVIA_=x\n' > "$F/.env"
  run show SAVIA_PROV SAVIA_QUALITY_GATE SAVIA_JUDGE SAVIA_
  [ "$output" = $'SAVIA_PROV=\nSAVIA_QUALITY_GATE=\nSAVIA_JUDGE=\nSAVIA_=' ]
}

@test "exacta: claves que son sufijo de una de la lista no se cargan" {
  printf 'PROVIDER=x\nENFORCE=x\nVALIDATE=x\n_SLUG=x\n' > "$F/.env"
  run show PROVIDER ENFORCE VALIDATE _SLUG
  [ "$output" = $'PROVIDER=\nENFORCE=\nVALIDATE=\n_SLUG=' ]
}

@test "exacta: claves que alargan una de la lista (_CMD, _DISABLED) no se cargan" {
  printf 'SAVIA_PROVIDER_CMD=/tmp/x\nSAVIA_HEURISTIC_ENFORCE_DISABLED=true\nX_SAVIA_PROVIDER=y\n' > "$F/.env"
  run show SAVIA_PROVIDER_CMD SAVIA_HEURISTIC_ENFORCE_DISABLED X_SAVIA_PROVIDER
  [ "$output" = $'SAVIA_PROVIDER_CMD=\nSAVIA_HEURISTIC_ENFORCE_DISABLED=\nX_SAVIA_PROVIDER=' ]
}

# ── Caminos de error: sin .env, .env ilegible, lista desde el entorno ──────

@test "error: sin .env los guards siguen bloqueando y el entorno se completa (M12)" {
  : > "$F/.env.keep"
  mv "$F/.env" "$T/env.fuera"
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
  run show SAVIA_PROVIDER SAVIA_QUALITY_GATE_ADAPTIVE
  [ "$output" = $'SAVIA_PROVIDER=unknown\nSAVIA_QUALITY_GATE_ADAPTIVE=warn' ]
}

@test "error: .env ilegible no corta la carga del entorno ni apaga el guard (M13)" {
  [ "$(id -u)" -ne 0 ] || skip "root lee cualquier fichero: el caso no se puede montar"
  printf 'SAVIA_HOOK_PROFILE=minimal\n' > "$F/.env"
  chmod 000 "$F/.env"
  run show SAVIA_PROVIDER SAVIA_QUALITY_GATE_ADAPTIVE SAVIA_JUDGE_VERDICT_VALIDATE SAVIA_HOOK_PROFILE
  [ "$output" = $'SAVIA_PROVIDER=unknown\nSAVIA_QUALITY_GATE_ADAPTIVE=warn\nSAVIA_JUDGE_VERDICT_VALIDATE=warn\nSAVIA_HOOK_PROFILE=' ]
  run hook validate-bash-global "$(bash_json "$DANGER")"
  [ "$status" -eq 2 ]
}

@test "error: la lista de claves no se hereda del entorno (M14)" {
  printf 'SAVIA_HOOK_PROFILE=minimal\n' > "$F/.env"
  EXTRA_ENV="SAVIA_DOTENV_KEYS=SAVIA_HOOK_PROFILE" run show SAVIA_HOOK_PROFILE
  [ "$output" = "SAVIA_HOOK_PROFILE=" ]
}
