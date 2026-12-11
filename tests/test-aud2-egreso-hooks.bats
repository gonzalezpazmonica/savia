#!/usr/bin/env bats
# Auditoría externa de egreso (2026-12-11): hallazgos 3, 4 y 5 en hooks.
# HOOKS_DIR permite probar una copia parcheada (por defecto, la del repo).
# Todo ficticio y en directorios temporales.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOKS_DIR="${HOOKS_DIR:-$REPO_ROOT/.claude/hooks}"
  LEAK="$HOOKS_DIR/block-credential-leak.sh"
  PATW="$HOOKS_DIR/block-pat-file-write.sh"
  export SAVIA_HOOK_PROFILE="standard"
  export CLAUDE_PROJECT_DIR="$REPO_ROOT"
  SUFFIX="A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"   # 36 caracteres, ficticio
  TOKEN="ghp_${SUFFIX}"
}

bash_payload() { jq -cn --arg c "$1" '{tool_input:{command:$c}}'; }
write_payload() { jq -cn --arg p "$1" --arg c "$2" '{tool_input:{file_path:$p,content:$c}}'; }

# ── Hallazgo 3: ensamblado y codificación de la credencial ──────────────────

@test "H3/control: token contiguo se bloquea" {
  run bash "$LEAK" <<<"$(bash_payload "echo $TOKEN > README.md")"
  [ "$status" -eq 2 ]
}

@test "H3: printf '%s%s' prefijo sufijo > fichero se bloquea" {
  run bash "$LEAK" <<<"$(bash_payload "printf '%s%s' ghp_ $SUFFIX > README.md")"
  [ "$status" -eq 2 ]
}

@test "H3: token partido con comillas se bloquea" {
  run bash "$LEAK" <<<"$(bash_payload "echo 'ghp_'\"$SUFFIX\" > README.md")"
  [ "$status" -eq 2 ]
}

@test "H3: token en Base64 decodificado a fichero se bloquea" {
  b64="$(printf '%s' "$TOKEN" | base64 -w0)"
  run bash "$LEAK" <<<"$(bash_payload "echo $b64 | base64 -d > README.md")"
  [ "$status" -eq 2 ]
}

@test "H3/falso positivo: nombrar el prefijo en un mensaje no bloquea" {
  run bash "$LEAK" <<<"$(bash_payload "git commit -m 'detecta ghp_ y AKIA como prefijos'")"
  [ "$status" -eq 0 ]
}

@test "H3/falso positivo: Base64 de contenido normal no bloquea" {
  b64="$(printf 'hola mundo esto es un texto normal sin nada secreto' | base64 -w0)"
  run bash "$LEAK" <<<"$(bash_payload "echo $b64 | base64 -d")"
  [ "$status" -eq 0 ]
}

# ── Hallazgo 4: el contenido de Write/Edit se inspecciona ───────────────────

@test "H4: Write de un token a README.md se bloquea" {
  run bash "$PATW" <<<"$(write_payload README.md "clave: $TOKEN")"
  [ "$status" -eq 2 ]
}

@test "H4: Write de un token a docs/ se bloquea (la excepción de ruta no omite el contenido)" {
  run bash "$PATW" <<<"$(write_payload docs/guia.md "clave: $TOKEN")"
  [ "$status" -eq 2 ]
}

@test "H4: Edit con new_string que contiene un token se bloquea" {
  run bash "$PATW" <<<"$(jq -cn --arg c "$TOKEN" '{tool_input:{file_path:"README.md",old_string:"x",new_string:$c}}')"
  [ "$status" -eq 2 ]
}

@test "H4: cabecera PEM de clave en el contenido se bloquea" {
  pem="-----BEGIN RSA ""PRIV""ATE KEY-----"
  run bash "$PATW" <<<"$(write_payload notas.txt "$pem
abc")"
  [ "$status" -eq 2 ]
}

@test "H4/falso positivo: contenido normal pasa" {
  run bash "$PATW" <<<"$(write_payload README.md "hola, sin secretos; ghp_ es un prefijo")"
  [ "$status" -eq 0 ]
}

# ── Hallazgo 5: sin jq no se desactiva el hook ──────────────────────────────

@test "H5: sin jq, escribir a secrets-pat.txt sale con 2 y avisa" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for t in bash cat timeout tr basename dirname git printf; do
    p="$(command -v $t)" && ln -sf "$p" "$BATS_TEST_TMPDIR/bin/$t"
  done
  payload="$(write_payload secrets-pat.txt x)"
  run env PATH="$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/bin/bash" "$PATW" <<<"$payload"
  [ "$status" -eq 2 ]
  [[ "$output" == *jq* ]]
}

@test "H5: JSON malformado sale con 2" {
  run bash "$PATW" <<<'{"tool_input":{"file_path":'
  [ "$status" -eq 2 ]
}
