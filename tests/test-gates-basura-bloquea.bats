#!/usr/bin/env bats
# Ref: L10 (fail-open en gates), regla comprobable 2 — cada gate PreToolUse ante basura bloquea
# o, como mínimo, no da un «permitido» explícito.
# Barrido: scripts/gates-basura-sweep.sh. Lista base de PERMITE heredados:
# tests/baselines/gates-basura-permite.tsv. Informe: docs/evidence/barridos/20261129-gates-basura.md.
#
# Clases: BLOQUEA (rc 2 o decisión deny/block/ask) · NEUTRO (rc 0 sin decisión) ·
# PERMITE (decisión allow/approve, o rc 0 con salida que dice ALLOW/pass) ·
# ERROR (otro rc sin decisión: no bloquea, pero tampoco permite de forma explícita).
# Solo un PERMITE fuera de la lista base es fallo.

REPO="$BATS_TEST_DIRNAME/.."
SWEEP="$REPO/scripts/gates-basura-sweep.sh"
BASELINE="$REPO/tests/baselines/gates-basura-permite.tsv"

setup_file() {
  export SWEEP_OUT="$BATS_FILE_TMPDIR/sweep.tsv"
  bash "$BATS_TEST_DIRNAME/../scripts/gates-basura-sweep.sh" --root "$BATS_TEST_DIRNAME/.." > "$SWEEP_OUT"
}

# Entradas .sh/.py de PreToolUse, contadas sin pasar por el barrido.
expected_entries() {
  jq -r '[.hooks.PreToolUse[]?.hooks[]? | select(.type == "command")
          | .command | select(test("\\.(sh|py)\\b"))] | length' "$1"
}

@test "el guion del barrido existe y su sintaxis es válida" {
  [ -f "$SWEEP" ]
  run bash -n "$SWEEP"
  [ "$status" -eq 0 ]
}

@test "invariante de conteo (L8): tantos hooks ejecutados como entradas .sh/.py en settings, y más de 0" {
  local want got
  want="$(expected_entries "$REPO/.claude/settings.json")"
  [ "$want" -gt 0 ]
  got="$(cut -f2 "$SWEEP_OUT" | sort -u | wc -l)"
  echo "settings: $want · ejecutados: $got"
  [ "$got" -eq "$want" ]
  # Cuatro entradas basura por hook, ni una menos.
  [ "$(wc -l < "$SWEEP_OUT")" -eq $((want * 4)) ]
}

@test "cada fila trae una de las cuatro entradas y una clase conocida" {
  run awk -F'\t' '
    $3 !~ /^(json-invalido|json-vacio|tipos-erroneos|stdin-vacio)$/ { print "entrada: " $0; bad=1 }
    $4 !~ /^(BLOQUEA|NEUTRO|PERMITE|ERROR)$/ { print "clase: " $0; bad=1 }
    END { exit bad }' "$SWEEP_OUT"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "ningún gate PreToolUse da un PERMITE nuevo ante basura (fuera de la lista base)" {
  [ -f "$BASELINE" ]
  run bash "$SWEEP" --compare "$BASELINE" --from "$SWEEP_OUT"
  echo "$output"
  # Los PERMITE de la lista que ya no permiten solo avisan.
  if grep -q '^AVISO' <<< "$output"; then grep '^AVISO' <<< "$output" | sed 's/^/# /' >&3; fi
  [ "$status" -eq 0 ]
}

@test "discrimina: un gate sustituido por echo allow en una copia aislada hace fallar la comparación y se nombra" {
  local copy="$BATS_TEST_TMPDIR/copia"
  mkdir -p "$copy/.claude/hooks"
  printf '#!/usr/bin/env bash\necho %s\n' "'{\"decision\":\"allow\"}'" > "$copy/.claude/hooks/gate-sustituido.sh"
  printf '#!/usr/bin/env bash\nexit 2\n' > "$copy/.claude/hooks/gate-que-bloquea.sh"
  chmod +x "$copy/.claude/hooks/"*.sh
  cat > "$copy/.claude/settings.json" <<'JSON'
{"hooks":{"PreToolUse":[
  {"matcher":"Bash","hooks":[{"type":"command","command":"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/gate-sustituido.sh"}]},
  {"matcher":"Edit|Write","hooks":[{"type":"command","command":"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/gate-que-bloquea.sh"},
                                  {"type":"prompt","prompt":"no es un guion"}]}
]}}
JSON
  run bash "$SWEEP" --root "$copy"
  [ "$status" -eq 0 ]
  local out="$BATS_TEST_TMPDIR/copia.tsv"
  printf '%s\n' "$output" > "$out"
  [ "$(cut -f2 "$out" | sort -u | wc -l)" -eq "$(expected_entries "$copy/.claude/settings.json")" ]
  grep -qP '^gate-que-bloquea\.sh\t' "$out"
  ! grep -P '^gate-que-bloquea\.sh\t' "$out" | grep -vqP '\tBLOQUEA\t'
  : > "$BATS_TEST_TMPDIR/vacia.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/vacia.tsv" --from "$out"
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"PERMITE nuevo: gate-sustituido.sh"*"json-invalido"* ]]
  [[ "$output" != *"gate-que-bloquea.sh"* ]]
}

@test "la lista base solo avisa cuando un PERMITE heredado ya bloquea" {
  printf 'gate-arreglado.sh\tjson-vacio\n' > "$BATS_TEST_TMPDIR/base.tsv"
  printf 'gate-arreglado.sh\t1\tjson-vacio\tBLOQUEA\trc=2\n' > "$BATS_TEST_TMPDIR/cur.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/base.tsv" --from "$BATS_TEST_TMPDIR/cur.tsv"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AVISO"*"gate-arreglado.sh"*"json-vacio"* ]]
}

@test "falla si settings no trae ningún hook .sh/.py (conteo 0)" {
  local copy="$BATS_TEST_TMPDIR/vacio"
  mkdir -p "$copy/.claude"
  echo '{"hooks":{"PreToolUse":[]}}' > "$copy/.claude/settings.json"
  run bash "$SWEEP" --root "$copy"
  [ "$status" -ne 0 ]
  [[ "$output" == *"0 hooks"* ]]
}

@test "sin lib/path-contain.sh el barrido muere sin dejar su temporal huérfano" {
  local copia="$BATS_TEST_TMPDIR/copia" tmpd="$BATS_TEST_TMPDIR/tmpd"
  mkdir -p "$copia/scripts" "$tmpd"
  cp "$SWEEP" "$copia/scripts/gates-basura-sweep.sh"   # sin scripts/lib/
  run env TMPDIR="$tmpd" bash "$copia/scripts/gates-basura-sweep.sh" --root "$REPO"
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"path-contain.sh"* ]]
  run find "$tmpd" -mindepth 1 -name 'gates-basura.*'
  echo "huérfanos: $output"
  [ -z "$output" ]
}
