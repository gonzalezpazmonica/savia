#!/usr/bin/env bats
# Ref: SE-076 Slice 3 — scripts/lib/llm-healer.sh

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT="$ROOT_DIR/scripts/lib/llm-healer.sh"
  TMP=$(mktemp -d)
  export LLM_HEALER_STATS_FILE="$TMP/stats.jsonl"
  export PROJECT_ROOT="$TMP"
  # Por defecto (sin nivel) el healer solo admite proveedor local (aud13 r2 P1);
  # los tests del bucle de heal con un proveedor ficticio declaran N1 explicito.
  export LLM_HEALER_DATA_LEVEL=N1
}
teardown() { rm -rf "$TMP"; }

# ── Usage ───────────────────────────────────────────────────────────────────

@test "healer: --help exits 0 and shows Usage" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage"* ]] || [[ "$output" == *"llm-healer.sh"* ]]
}

@test "healer: rejects unknown subcommand exit 2" {
  run bash "$SCRIPT" frobnicate
  [ "$status" -eq 2 ]
}

@test "healer: run requires --query" {
  run bash "$SCRIPT" run --runner "true"
  [ "$status" -eq 2 ]
  [[ "$output" == *"--query"* ]]
}

@test "healer: run requires --runner" {
  run bash "$SCRIPT" run --query "x"
  [ "$status" -eq 2 ]
  [[ "$output" == *"--runner"* ]]
}

@test "healer: run rejects unknown flag exit 2" {
  run bash "$SCRIPT" run --bogus value
  [ "$status" -eq 2 ]
}

# ── Happy path: runner succeeds first try ──────────────────────────────────

@test "healer: passes through successful runner output" {
  run bash "$SCRIPT" run --query "hello" --runner "cat"
  [ "$status" -eq 0 ]
  [[ "$output" == *"hello"* ]]
}

@test "healer: records healed=true on first-try success" {
  bash "$SCRIPT" run --query "hello" --runner "cat" >/dev/null
  [ -f "$LLM_HEALER_STATS_FILE" ]
  grep -q '"healed":true' "$LLM_HEALER_STATS_FILE"
  grep -q '"attempts":1' "$LLM_HEALER_STATS_FILE"
}

# ── Failure path: runner always fails ──────────────────────────────────────

@test "healer: returns exit 1 when all attempts fail" {
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="false" \
    run bash "$SCRIPT" run --query "x" --runner "false"
  [ "$status" -eq 1 ]
}

@test "healer: records healed=false after exhausting attempts" {
  LLM_HEALER_MAX_ATTEMPTS=1 LLM_HEALER_LLM_CMD="false" \
    bash "$SCRIPT" run --query "x" --runner "false" 2>/dev/null || true
  [ -f "$LLM_HEALER_STATS_FILE" ]
  grep -q '"healed":false' "$LLM_HEALER_STATS_FILE"
}

# ── Healing path: runner fails initially, succeeds after LLM correction ────

@test "healer: succeeds after one heal when LLM produces working query" {
  # Mock LLM that always returns 'cat' as the corrected query
  # The runner is sh -c so first attempt 'broken' fails, second attempt
  # uses healed input which the runner echoes back.
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered_query" \
    run bash "$SCRIPT" run --query "broken_initial" --runner "grep -q . && cat || (echo err >&2; exit 1)"
  # The runner above always succeeds because grep finds chars on stdin.
  # Adjust: use a runner that fails on 'broken_initial' but passes on 'recovered_query'
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered_query" \
    run bash "$SCRIPT" run --query "broken_initial" --runner "read line; case \$line in recovered_query) echo OK ;; *) echo bad >&2; exit 1 ;; esac"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "healer: records attempts=2 after one heal cycle succeeded" {
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered" \
    bash "$SCRIPT" run --query "bad" --runner "read l; [[ \$l == recovered ]] && echo OK || (echo err >&2; exit 1)" >/dev/null 2>&1
  grep -q '"healed":true' "$LLM_HEALER_STATS_FILE"
  grep -q '"attempts":2' "$LLM_HEALER_STATS_FILE"
}

# ── Stats command ──────────────────────────────────────────────────────────

@test "healer: stats reports 'no stats yet' when stats file missing" {
  run bash "$SCRIPT" stats
  [ "$status" -eq 0 ]
  [[ "$output" == *"no stats"* ]]
}

@test "healer: stats reports counts when stats file populated" {
  bash "$SCRIPT" run --query "x" --runner "cat" >/dev/null
  bash "$SCRIPT" run --query "y" --runner "cat" >/dev/null
  run bash "$SCRIPT" stats
  [ "$status" -eq 0 ]
  [[ "$output" == *"total=2"* ]]
  [[ "$output" == *"healed=2"* ]]
}

# ── MAX_ATTEMPTS bound ─────────────────────────────────────────────────────

@test "healer: MAX_ATTEMPTS=1 means no healing retries" {
  LLM_HEALER_MAX_ATTEMPTS=1 LLM_HEALER_LLM_CMD="echo recovered" \
    run bash "$SCRIPT" run --query "x" --runner "false"
  [ "$status" -eq 1 ]
  grep -q '"attempts":1' "$LLM_HEALER_STATS_FILE"
}

@test "healer: MAX_ATTEMPTS=3 (default) attempts at most 3 times" {
  LLM_HEALER_LLM_CMD="echo nope" \
    bash "$SCRIPT" run --query "x" --runner "false" 2>/dev/null || true
  attempts=$(grep -o '"attempts":[0-9]*' "$LLM_HEALER_STATS_FILE" | tail -1 | cut -d: -f2)
  [ "$attempts" -le 3 ]
}

# ── Edge cases ─────────────────────────────────────────────────────────────

@test "edge: empty stderr capture doesn't crash" {
  LLM_HEALER_MAX_ATTEMPTS=1 \
    run bash "$SCRIPT" run --query "x" --runner "false"
  [ "$status" -eq 1 ]
}

@test "edge: prompt template variable substitution works" {
  # When LLM is invoked, the heal prompt should contain {error}, {original_query}, {attempt}.
  # We capture the prompt by feeding it to a runner that echoes stdin into a file.
  CAPTURE="$TMP/captured-prompt.txt"
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="tee $CAPTURE && echo healed_value" \
    bash "$SCRIPT" run --query "MY_QUERY" --runner "false" 2>/dev/null || true
  [ -f "$CAPTURE" ]
  grep -q "MY_QUERY" "$CAPTURE"
}

@test "edge: empty LLM heal output aborts loop" {
  # If LLM returns empty, healer must not loop forever.
  LLM_HEALER_MAX_ATTEMPTS=5 LLM_HEALER_LLM_CMD="true" \
    run bash "$SCRIPT" run --query "x" --runner "false"
  [ "$status" -eq 1 ]
}

# ── Static / safety / spec ref ─────────────────────────────────────────────

@test "spec ref: SE-076 Slice 3 cited in script header" {
  grep -q "SE-076 Slice 3" "$SCRIPT"
}

@test "spec ref: AGPL avoidance documented (re-implementation note)" {
  grep -qi "AGPL" "$SCRIPT"
}

@test "safety: llm-healer.sh has set -uo pipefail" {
  grep -q 'set -uo pipefail' "$SCRIPT"
}

@test "safety: never invokes git push or merge" {
  ! grep -E '^[^#]*git\s+(push|merge)' "$SCRIPT"
}

# ── Auditoría Codex 2026-12-16 (aud13): reproducciones ─────────────────────

@test "aud13 P1: salida del modelo no se ejecuta con runner interprete (bash)" {
  POC="$TMP/healer-poc"
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="printf 'touch $POC'" \
    run bash "$SCRIPT" run --query x --runner bash
  [ ! -e "$POC" ]
  [ "$status" -ne 0 ]
}

@test "aud13 P1: N3+ con proveedor no local falla cerrado sin egress del prompt" {
  CAPTURE="$TMP/egress.txt"
  LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="tee $CAPTURE" \
    run bash "$SCRIPT" run --query "dato-secreto-N3" --runner "false"
  [ "$status" -ne 0 ]
  [ ! -s "$CAPTURE" ]
}

@test "aud13 P1: N1 con proveedor no local sigue funcionando" {
  LLM_HEALER_DATA_LEVEL=N1 LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered" \
    run bash "$SCRIPT" run --query bad --runner "read l; [[ \$l == recovered ]] && echo OK || (echo err >&2; exit 1)"
  [ "$status" -eq 0 ]
}

@test "aud13 r2 P1: sin LLM_HEALER_DATA_LEVEL con proveedor no local falla cerrado sin egress" {
  CAPTURE="$TMP/egress-nolevel.txt"
  unset LLM_HEALER_DATA_LEVEL
  LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="tee $CAPTURE" \
    run bash "$SCRIPT" run --query "dato-secreto-sin-nivel" --runner "false"
  [ "$status" -ne 0 ]
  [ ! -s "$CAPTURE" ]
  LLM_HEALER_DATA_LEVEL="" LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="tee $CAPTURE" \
    run bash "$SCRIPT" run --query "dato-secreto-sin-nivel" --runner "false"
  [ ! -s "$CAPTURE" ]
}

@test "aud13 r2 P1: sin nivel y con proveedor local el heal sigue funcionando" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\ncat >/dev/null\necho recovered\n' > "$TMP/bin/ollama"
  chmod +x "$TMP/bin/ollama"
  unset LLM_HEALER_DATA_LEVEL
  PATH="$TMP/bin:$PATH" OLLAMA_HOST=127.0.0.1:11434 LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="ollama run llama3" \
    run bash "$SCRIPT" run --query bad --runner "read l; [[ \$l == recovered ]] && echo OK || (echo err >&2; exit 1)"
  [ "$status" -eq 0 ]
}

@test "aud13 P2: runner con comillas produce JSON valido en stats" {
  # Codex repro (echo "x") no rompe: solo se registra la 1.ª palabra. Rompe con barra ahi:
  # bash interpreta c\at como cat, pero \a es escape JSON invalido.
  bash "$SCRIPT" run --query x --runner 'c\at' >/dev/null 2>&1 || true
  run python3 -c 'import json,sys
for l in open(sys.argv[1]): json.loads(l)' "$LLM_HEALER_STATS_FILE"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" stats
  [[ "$output" == *"total=1"* ]]
}

# ── Revisión r1 (aud13): la clase de evasion del filtro de runners ─────────

@test "aud13 r1 P1-1: runners interpretes envueltos o con tuberia no ejecutan la salida del modelo" {
  local r i=0
  for r in 'timeout 30 bash' 'cat | bash' 'bash /dev/stdin' '{ bash; }' 'sh -c "sh"' \
           'nice sh' 'bash<&0' '(bash)' 'busybox sh' 'env X=1 bash -s' 'timeout 5 python3 -'; do
    i=$((i+1))
    POC="$TMP/poc-$i"
    LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="printf 'mkdir $POC'" \
      run bash "$SCRIPT" run --query 'exit 1' --runner "$r"
    [ ! -e "$POC" ] || { echo "ejecutado con runner: $r"; false; }
    [ "$status" -ne 0 ] || { echo "rc=0 con runner: $r"; false; }
  done
}

@test "aud13 r1 P1-1: runners que tratan stdin como datos siguen permitidos" {
  run bash "$SCRIPT" run --query hola --runner 'timeout 5 cat'
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" run --query hola --runner "bash -c 'cat'"
  [ "$status" -eq 0 ]
}

@test "aud13 r1 P2-1: nivel no reconocido o con otra capitalizacion falla cerrado" {
  local lv i=0
  for lv in N4B n4B 'N3 ' N5 secreto; do
    i=$((i+1))
    CAPTURE="$TMP/egress-$i.txt"
    LLM_HEALER_DATA_LEVEL="$lv" LLM_HEALER_MAX_ATTEMPTS=2 \
      LLM_HEALER_LLM_CMD="tee $CAPTURE" \
      run bash "$SCRIPT" run --query "dato-secreto" --runner "false"
    [ ! -s "$CAPTURE" ] || { echo "egress con nivel '$lv'"; false; }
  done
}

@test "aud13 r1 P2-1: N1 y N2 (cualquier capitalizacion) siguen enviando al proveedor" {
  local lv
  for lv in N1 n2 ' N2'; do
    LLM_HEALER_DATA_LEVEL="$lv" LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered" \
      run bash "$SCRIPT" run --query bad --runner "read l; [[ \$l == recovered ]] && echo OK || (echo err >&2; exit 1)"
    [ "$status" -eq 0 ] || { echo "bloqueado con nivel '$lv'"; false; }
  done
}

@test "aud13 r1 P2-2: ollama con modelo -cloud o OLLAMA_HOST remoto no cuenta como local" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\ncat >> "%s"\necho recovered\n' "$TMP/egress-ollama.txt" > "$TMP/bin/ollama"
  chmod +x "$TMP/bin/ollama"
  PATH="$TMP/bin:$PATH" LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="ollama run llama3-cloud" \
    run bash "$SCRIPT" run --query "dato-N3" --runner "false"
  [ ! -s "$TMP/egress-ollama.txt" ]
  PATH="$TMP/bin:$PATH" OLLAMA_HOST=http://10.9.9.9:11434 LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="ollama run llama3" \
    run bash "$SCRIPT" run --query "dato-N3" --runner "false"
  [ ! -s "$TMP/egress-ollama.txt" ]
}

@test "aud13 r1 P2-2: ollama local con N3 sigue permitido" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\ncat >> "%s"\necho recovered\n' "$TMP/egress-ollama.txt" > "$TMP/bin/ollama"
  chmod +x "$TMP/bin/ollama"
  PATH="$TMP/bin:$PATH" OLLAMA_HOST=127.0.0.1:11434 LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
    LLM_HEALER_LLM_CMD="ollama run llama3" \
    run bash "$SCRIPT" run --query "dato-N3" --runner "false"
  [ -s "$TMP/egress-ollama.txt" ]
}

@test "aud13 r2 P1: la cabecera documenta que sin nivel falla cerrado" {
  grep -q "Sin definir o vacio: falla cerrado" "$SCRIPT"
  ! grep -q "DECISION DE LA OPERADORA" "$SCRIPT"
}

# ── Revisión r2 (aud13): lista de permitidos, expansiones de shell ─────────

@test "aud13 r2 P1-1: expansiones de shell en el runner no ejecutan la salida del modelo" {
  local r i=0
  for r in 'bash${IFS}-s' 'b${x}ash' 'sh$IFS-s' '$0' 'B=bash; $B' 'read l; $l' '"$SHELL"' 'echo $(bash)' 'bash -c "bash"' \
           'cat; bash -s' 'cat >/tmp/x; true' "ba''sh" '/bin/ba?h' 'exec bash' '. /dev/stdin' 'xargs -I{} sh -c {}'; do
    i=$((i+1))
    POC="$TMP/poc2-$i"
    LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="printf 'mkdir $POC'" \
      run bash "$SCRIPT" run --query 'exit 1' --runner "$r"
    [ ! -e "$POC" ] || { echo "ejecutado con runner: $r"; false; }
    [ "$status" -ne 0 ] || { echo "rc=0 con runner: $r"; false; }
  done
}

@test "aud13 r2 P1-1: runner de lista de permitidos con case, redirecciones de fd y bash -c cat sigue funcionando" {
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered_query" \
    run bash "$SCRIPT" run --query bad --runner 'read line; case $line in recovered_query) echo OK ;; *) echo bad >&2; exit 1 ;; esac'
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" run --query hola --runner "bash -c 'cat' 2>/dev/null"
  [ "$status" -eq 0 ]
}

# ── Revisión r3 (aud13): asignaciones de prefijo, subindices aritmeticos, sort -o ──

@test "aud13 r3 P1-1: asignacion de prefijo (BASH_ENV, ENV...) no ejecuta la salida del modelo" {
  local r i=0
  for r in 'BASH_ENV=/dev/stdin bash -c cat' 'BASH_ENV=/dev/stdin bash -c true' 'ENV=/dev/stdin sh -c cat' \
           'SHELLOPTS=xtrace bash -c cat' 'X=1 bash -c cat' 'BASH_ENV=/dev/stdin; bash -c cat' \
           'BASH_ENV=/dev/stdin cat' 'timeout 5 env BASH_ENV=/dev/stdin bash -c cat'; do
    i=$((i+1))
    POC="$TMP/poc3-$i"
    LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="printf 'mkdir $POC'" \
      run bash "$SCRIPT" run --query 'exit 1' --runner "$r"
    [ ! -e "$POC" ] || { echo "ejecutado con runner: $r"; false; }
    [ "$status" -ne 0 ] || { echo "rc=0 con runner: $r"; false; }
  done
}

@test "aud13 r3 P1-1: asignacion inocua delante de una orden de datos sigue permitida" {
  run bash "$SCRIPT" run --query hola --runner 'LC_ALL=C sort'
  [ "$status" -eq 0 ]
}

@test "aud13 r3 P2-1: [[, test y printf no evaluan la salida del modelo como aritmetica" {
  local r i=0
  for r in 'read l; [[ $l -eq 1 ]]' 'read l; [[ l -eq 1 ]]' 'read l; test -v "$l"' \
           'read l; [[ -v $l ]]' 'read l; printf -v "$l" x' 'read l; [ -v "$l" ]' \
           'read l; [[ $l -lt 1 ]]'; do
    i=$((i+1))
    POC="$TMP/poc4-$i"
    LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="printf 'a[\$(mkdir $POC)]'" \
      run bash "$SCRIPT" run --query 'exit 1' --runner "$r"
    [ ! -e "$POC" ] || { echo "ejecutado con runner: $r"; false; }
    [ "$status" -ne 0 ] || { echo "rc=0 con runner: $r"; false; }
  done
}

@test "aud13 r3 P2-1: [[ con == y [ con -eq sobre datos siguen permitidos" {
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered" \
    run bash "$SCRIPT" run --query bad --runner 'read l; [[ $l == recovered ]] && echo OK || (echo err >&2; exit 1)'
  [ "$status" -eq 0 ]
  LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo recovered" \
    run bash "$SCRIPT" run --query bad --runner 'read l; test "$l" = recovered && echo OK || (echo err >&2; exit 1)'
  [ "$status" -eq 0 ]
}

@test "aud13 r3 P2-2: sort -o y --output no escriben la salida del modelo en disco" {
  local r i=0
  for r in "sort -o $TMP/out-1" "sort --output=$TMP/out-2" "sort -uo $TMP/out-3" "sort --out $TMP/out-4" \
           "sort --compress-program=sh"; do
    i=$((i+1))
    LLM_HEALER_MAX_ATTEMPTS=2 LLM_HEALER_LLM_CMD="echo payload" \
      run bash "$SCRIPT" run --query 'exit 1' --runner "$r"
    [ ! -e "$TMP/out-$i" ] || { echo "escrito con runner: $r"; false; }
    [ "$status" -ne 0 ] || { echo "rc=0 con runner: $r"; false; }
  done
}

@test "aud13 r3 P2-2: sort sin opciones de salida sigue permitido" {
  run bash "$SCRIPT" run --query hola --runner 'sort -u'
  [ "$status" -eq 0 ]
}

@test "aud13 r3 P2-B: OLLAMA_HOST con nombre remoto que empieza por 127. o 0.0.0.0 no cuenta como local" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\ncat >> "%s"\necho recovered\n' "$TMP/egress-ollama.txt" > "$TMP/bin/ollama"
  chmod +x "$TMP/bin/ollama"
  local h
  for h in 127.0.0.1.nip.io:11434 0.0.0.0.evil.example 127.1.2.3@evil.example '[::1]evil.example' localhost.evil.example; do
    PATH="$TMP/bin:$PATH" OLLAMA_HOST="http://$h" LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
      LLM_HEALER_LLM_CMD="ollama run llama3" \
      run bash "$SCRIPT" run --query "dato-N3" --runner "false"
    [ ! -s "$TMP/egress-ollama.txt" ] || { echo "egress con host: $h"; false; }
  done
}

@test "aud13 r3 P2-B: loopback con y sin puerto sigue siendo local" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\ncat >> "%s"\necho recovered\n' "$TMP/egress-ollama.txt" > "$TMP/bin/ollama"
  chmod +x "$TMP/bin/ollama"
  local h
  for h in 127.0.0.1 127.0.0.1:11434 localhost localhost:11434 '[::1]:11434' 0.0.0.0:11434; do
    : > "$TMP/egress-ollama.txt"
    PATH="$TMP/bin:$PATH" OLLAMA_HOST="$h" LLM_HEALER_DATA_LEVEL=N3 LLM_HEALER_MAX_ATTEMPTS=2 \
      LLM_HEALER_LLM_CMD="ollama run llama3" \
      run bash "$SCRIPT" run --query "dato-N3" --runner "false"
    [ -s "$TMP/egress-ollama.txt" ] || { echo "bloqueado host local: $h"; false; }
  done
}

@test "aud13 r3 nit: sin python3 el filtro de runners cierra (rechaza) en vez de abrir" {
  mkdir -p "$TMP/nopy"
  local t
  for t in dirname mkdir date mktemp cat; do ln -sf "$(command -v $t)" "$TMP/nopy/$t"; done
  BASH_BIN="$(command -v bash)"
  PATH="$TMP/nopy" LLM_HEALER_MAX_ATTEMPTS=1 run "$BASH_BIN" "$SCRIPT" run --query hola --runner 'cat'
  [ "$status" -eq 2 ]
}
