#!/usr/bin/env bats
# Auditoría externa de soberanía (Codex, bc04e00f): tres cierres.
#   P1 caché del clasificador: una entrada manipulada no puede saltarse los detectores.
#   P1 pre-commit: los ficheros binarios staged se escanean (grep -a), no se omiten.
#   P2 sovereignty-switch local: si falla, se informa del proveedor que sigue activo.
# Todo en directorios temporales; las claves se montan por partes para no activar el escáner.

setup() {
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  KEY="AK""IA""ABCDEFGHIJKLMNOP"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/config/classifier"
  cp "$REAL_ROOT"/config/classifier/prompt-v3.txt "$WS/config/classifier/" 2>/dev/null || true
  export CLAUDE_PROJECT_DIR="$WS"
}

classify() {
  printf '%s' "$1" | OLLAMA_URL=http://127.0.0.1:1 bash "$REAL_ROOT/scripts/sovereignty-classify.sh"
}

@test "cache: entrada manipulada 'public' no salta el detector determinista" {
  TXT="credencial de prueba $KEY en el texto largo para clasificar"
  run classify "$TXT"
  [ "$status" -eq 0 ]
  # el detector actúa antes de cachear: fabrica la entrada con el hash y la versión reales
  H=$(printf '%s' "$TXT" | sha256sum | cut -d' ' -f1)   # texto ASCII: NFKC no lo cambia
  mkdir -p "$WS/output/classifier-cache"
  PV=$(echo "$output" | jq -r .prompt_version)
  jq -cn --arg h "sha256:$H" --arg pv "$PV" --arg m "qwen2.5:3b" \
    '{schema:"savia.classify/2.0",hash:$h,label:"public",confidence:0.99,deterministic_matches:[],
      llm_verdict:"public",llm_confidence:0.99,cache_hit:false,model:$m,seed:42,prompt_version:$pv}' \
    > "$WS/output/classifier-cache/$H.json"
  run classify "$TXT"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .label)" = "confidential" ]
}

@test "cache: entrada con hash que no cuadra se ignora" {
  TXT="texto largo sin ningun secreto pero suficientemente extenso para pasar el minimo"
  run classify "$TXT"
  [ "$status" -eq 0 ]
  f=$(ls "$WS"/output/classifier-cache/*.json)
  jq -c '.hash="sha256:deadbeef" | .label="public"' "$f" > "$f.t" && mv "$f.t" "$f"
  run classify "$TXT"
  [ "$(echo "$output" | jq -r .cache_hit)" = "false" ]
}

@test "cache: entrada con etiqueta fuera del esquema se ignora" {
  TXT="otro texto largo sin ningun secreto pero suficientemente extenso para pasar el minimo"
  run classify "$TXT"
  f=$(ls "$WS"/output/classifier-cache/*.json)
  jq -c '.label="allow-all"' "$f" > "$f.t" && mv "$f.t" "$f"
  run classify "$TXT"
  [ "$(echo "$output" | jq -r .cache_hit)" = "false" ]
  [ "$(echo "$output" | jq -r .label)" != "allow-all" ]
}

@test "pre-commit: un binario staged con credencial se bloquea" {
  R="$BATS_TEST_TMPDIR/repo"; git init -q "$R"
  printf 'PK\x00\x01\x02\x00\x00%s\x00\x00\x01' "$KEY" > "$R/blob.bin"
  git -C "$R" add blob.bin
  git -C "$R" diff --cached --numstat -- blob.bin | grep -q '^-'
  cd "$R"
  run bash "$REAL_ROOT/scripts/pre-commit-sovereignty.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"blob.bin"* ]]
}

@test "pre-commit: un binario limpio sigue pasando" {
  R="$BATS_TEST_TMPDIR/repo"; git init -q "$R"
  printf 'PK\x00\x01\x02\x00\x00\x00\x00\x01limpio' > "$R/ok.bin"
  git -C "$R" add ok.bin
  cd "$R"
  run bash "$REAL_ROOT/scripts/pre-commit-sovereignty.sh"
  [ "$status" -eq 0 ]
}

@test "switch local: si Ollama falta, avisa del proveedor cloud que sigue activo" {
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME/.savia"
  echo claude > "$HOME/.savia/sovereignty-provider"
  run env PATH="/usr/bin:/bin" bash "$REAL_ROOT/scripts/sovereignty-switch.sh" local
  [ "$status" -ne 0 ]
  [[ "$output" == *"claude"* ]]
  [[ "$output" == *"sigue activo"* ]]
  [ "$(cat "$HOME/.savia/sovereignty-provider")" = "claude" ]
}
