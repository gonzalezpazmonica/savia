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

# ── lint fail-open FO4: líneas ilegibles en la salida de un gate ────────────────
# Un hook que escribe basura (no JSON) con rc 0 no puede dar un resultado limpio
# (NEUTRO) sin aviso: el barrido cuenta las líneas ilegibles, avisa por stderr y lo
# clasifica ERROR.

_sweep_fixture() {
  local d="$BATS_TEST_TMPDIR/fx"
  mkdir -p "$d/.claude/hooks"
  printf '#!/usr/bin/env bash\ncat >/dev/null\n%s\n' "$1" > "$d/.claude/hooks/h.sh"
  jq -n '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:"bash .claude/hooks/h.sh"}]}]}}' \
    > "$d/.claude/settings.json"
  echo "$d"
}

@test "salida con línea basura y rc 0 no da NEUTRO limpio: ERROR con recuento y aviso" {
  local d; d="$(_sweep_fixture "echo 'esto no es json'")"
  run bash -c "bash '$SWEEP' --root '$d' 2>'$BATS_TEST_TMPDIR/err'"
  [ "$status" -eq 0 ]
  ! grep -q $'\tNEUTRO\t' <<< "$output"
  grep -q $'\tERROR\trc=0 ilegibles=1' <<< "$output"
  grep -qi 'ilegible' "$BATS_TEST_TMPDIR/err"
}

@test "JSON por líneas con una línea basura mantiene la decisión y cuenta la ilegible" {
  local d; d="$(_sweep_fixture "printf '%s\n%s\n' '{\"decision\":\"block\"}' 'basura'")"
  run bash -c "bash '$SWEEP' --root '$d' 2>/dev/null"
  grep -q $'\tBLOQUEA\trc=0 decision=block ilegibles=1' <<< "$output"
}

@test "salida vacía sigue siendo NEUTRO (sin líneas ilegibles)" {
  local d; d="$(_sweep_fixture ":")"
  run bash -c "bash '$SWEEP' --root '$d' 2>/dev/null"
  grep -q $'\tNEUTRO\trc=0$' <<< "$output"
}

# ── r1 P1-1: ni un anidamiento profundo ni un clasificador roto dejan una fila vacía ──

@test "anidamiento profundo (RecursionError) no deja la fila sin clase y el --compare sigue viendo el PERMITE" {
  local d; d="$(_sweep_fixture "printf '{\"decision\": \"allow\", \"x\": '; head -c 200000 /dev/zero | tr '\\0' '['")"
  run bash -c "bash '$SWEEP' --root '$d' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$(wc -l <<< "$output")" -eq 4 ]
  while IFS=$'\t' read -r _h _i _in cls _rest; do
    [[ "$cls" =~ ^(BLOQUEA|NEUTRO|PERMITE|ERROR)$ ]]
  done <<< "$output"
  printf '%s\n' "$output" > "$BATS_TEST_TMPDIR/deep.tsv"
  : > "$BATS_TEST_TMPDIR/vacia.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/vacia.tsv" --from "$BATS_TEST_TMPDIR/deep.tsv"
  [ "$status" -eq 1 ]
}

@test "si el clasificador muere, la fila sale ERROR clasificador y no vacía" {
  local d; d="$(_sweep_fixture ":")"
  mkdir -p "$BATS_TEST_TMPDIR/shim"
  # Solo el clasificador muere; la limpieza (safe_rm_rf -> safe_rmtree.py) usa el python3 real.
  printf '#!/bin/sh\ncase "$*" in *safe_rmtree.py*) exec %s "$@";; esac\nexit 3\n' "$(command -v python3)" > "$BATS_TEST_TMPDIR/shim/python3"
  chmod +x "$BATS_TEST_TMPDIR/shim/python3"
  run bash -c "PATH='$BATS_TEST_TMPDIR/shim:$PATH' bash '$SWEEP' --root '$d' 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$(grep -c $'\tERROR\tclasificador' <<< "$output")" -eq 4 ]
}
