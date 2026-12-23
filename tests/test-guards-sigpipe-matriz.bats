#!/usr/bin/env bats
# Ref: PR #1839, revisión de Codex (P2): matriz 1/70/300 KB × principio/final × una/varias líneas ×
# SIGPIPE_REPS repeticiones (5 por defecto) para cada guard convertido. «final» es el final de lo que
# el hook inspecciona: si recorta (TOPE, en caracteres), el dato queda justo antes del corte y el resto
# del tamaño va detrás. Lo que cae pasado el corte no se mira: es un límite de esos hooks, no de aquí.
# La matriz mide la carrera real; las reproducciones deterministas están en
# test-guards-sigpipe-grandes.bats.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
# SIGPIPE_HOOKS_DIR mide la misma matriz contra otra copia de los hooks.
HOOKS="${SIGPIPE_HOOKS_DIR:-$ROOT/.claude/hooks}"
BLOQUEA='[[ $status -eq 2 ]]'
PASA='[[ $status -eq 0 ]]'
RELLENO='relleno inofensivo numero ......'
EMOJI='🌿🌿🌿🌿🌿🌿🌿🌿'

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME" "$BATS_TEST_TMPDIR/vacio"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  export SAVIA_DOD_GATE_MODE=block SAVIA_DOD_GATE_LOG_DIR="$BATS_TEST_TMPDIR/log"
  unset SAVIA_DELEGATION_DEPTH SAVIA_AUTONOMOUS_MODE SAVIA_AUTONOMOUS_SKILL SAVIA_PROTECTED_JOB_OVERRIDE
  unset SAVIA_PERMISSION_MODE SAVIA_AUTO_MEMORY_DIR CLAUDE_CONFIG_DIR SAVIA_VERIFIED_MEMORY_DISABLED
  unset SAVIA_DOD_GATE SAVIA_DOD_STATUS_MODE SAVIA_TRUSTED_BIN_DIRS
}

teardown() { cd "$ROOT" || return 1; }

hook() { bash "$HOOKS/$1" < "$BATS_TEST_TMPDIR/in.json"; }
orden() { jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
escritura() { jq -Rsc --arg p "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
agente() { jq -Rsc '{tool_name:"Agent",tool_input:{prompt:.,subagent_type:"general-purpose"}}' > "$BATS_TEST_TMPDIR/in.json"; }
respuesta() {
  jq -Rsc '{type:"assistant",message:{content:[{type:"text",text:.}]}}' > "$BATS_TEST_TMPDIR/transcript.jsonl"
  # session_id con «/» sin directorio: los contadores antibucle no se escriben y cada caso evalúa.
  jq -nc --arg t "$BATS_TEST_TMPDIR/transcript.jsonl" '{session_id:"x/no-existe",transcript_path:$t}' \
    > "$BATS_TEST_TMPDIR/in.json"
}
en_script() { escritura "$WS/scripts/nuevo.sh"; }
en_sh() { escritura "$WS/a.sh"; }
en_capa() { escritura "$WS/.opencode/commands/foo.md"; }
en_memoria() { escritura "$HOME/.claude/projects/p/memory/nota.md"; }

# relleno LINEA BYTES SEP → LINEA repetida hasta sumar unos BYTES.
relleno() {
  local n
  n=$(LC_ALL=C; echo $(($2 / (${#1} + 1))))
  awk -v l="$1" -v n="$n" -v s="$3" 'BEGIN{for (i = 0; i < n; i++) printf "%s%s", l, s}'
}

# matriz DATO ENTRADA ESPERADO [TOPE] [RELLENO] → ENTRADA recibe el texto por stdin y prepara in.json;
# ESPERADO se evalúa tras `run`. HOOK_ es el hook bajo prueba. Cuenta los fallos por combinación.
matriz() {
  local dato="$1" entrada="$2" esperado="$3" tope="${4:-0}" r="${5:-$RELLENO}"
  local kb pos forma sep i n=0 mal fallos="" bytes delante cabe
  for kb in 1 70 300; do
    for pos in principio final; do
      for forma in una varias; do
        sep=$'\n'; [[ $forma == una ]] && sep=' ; '
        bytes=$((kb * 1024)); delante=0
        if [[ $pos == final ]]; then
          delante=$bytes
          if ((tope > 0)); then
            # El tope va en caracteres (relleno + separador); relleno() cuenta bytes por línea.
            cabe=$(((tope - ${#dato} - 200) / (${#r} + ${#sep}) * ($(LC_ALL=C; echo ${#r}) + 1)))
            ((delante > cabe)) && delante=$cabe
          fi
        fi
        {
          if ((delante > 0)); then relleno "$r" "$delante" "$sep"; fi
          printf '%s%s' "$dato" "$sep"
          if ((bytes > delante)); then relleno "$r" "$((bytes - delante))" "$sep"; fi
        } | "$entrada"
        mal=0
        for ((i = 0; i < ${SIGPIPE_REPS:-5}; i++)); do
          n=$((n + 1))
          run hook "$HOOK_"
          eval "$esperado" || mal=$((mal + 1))
        done
        ((mal == 0)) || fallos+=" ${kb}KB/$pos/$forma:$mal"
      done
    done
  done
  echo "$HOOK_ «$dato»: $n ejecuciones; fallos:$fallos"
  [ -z "$fallos" ]
}

@test "matriz large block: git-discipline" {
  HOOK_=agent-git-discipline.sh
  matriz 'git reset --hard' orden "$BLOQUEA"
}

@test "matriz large block: bash-global, commit en main" {
  git -C "$BATS_TEST_TMPDIR" init -q -b main savia
  git -C "$BATS_TEST_TMPDIR/savia" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m base
  cd "$BATS_TEST_TMPDIR/savia"
  HOOK_=validate-bash-global.sh
  matriz 'git com''mit -m x' orden "$BLOQUEA"
}

@test "matriz large block: referencias gitignored" {
  HOOK_=block-gitignored-references.sh
  matriz "ver out""put/20260101-x.md" en_script "$BLOQUEA" 30000 "$EMOJI"
}

@test "matriz large block: referencias gitignored, ruta de perfil real" {
  HOOK_=block-gitignored-references.sh
  matriz ".claude/profiles/""users/ana/x" en_script "$BLOQUEA" 30000 "$EMOJI"
}

@test "matriz large: memoria verificada reconoce la cita" {
  HOOK_=memory-verified-gate.sh
  matriz 'visto en scripts/foo.sh:42' en_memoria "$PASA"
}

@test "matriz large: despacho sin orden descendente" {
  HOOK_=agent-dispatch-validate.sh
  matriz 'edita el CHANGELOG' agente "$BLOQUEA"
}

@test "matriz large: aplazamiento" {
  HOOK_=postponement-judge.sh
  matriz 'lo dejamos para mañana' respuesta '[[ $output == *\"decision\"* ]]'
}

@test "matriz large: DoD-001, promesa sin acción" {
  cd "$BATS_TEST_TMPDIR/vacio"
  HOOK_=stop-dod-gate.sh
  matriz 'a partir de ahora lo miro' respuesta '[[ $output == *DOD-001* ]]'
}

@test "matriz large: DoD-004, estado sin comprobar" {
  HOOK_=stop-dod-gate.sh
  matriz 'el proceso esta en marcha' respuesta '[[ $output == *DOD-004* ]]'
}

@test "matriz large block: solo lectura" {
  export SAVIA_PERMISSION_MODE=read-only
  HOOK_=permission-mode-gate.sh
  matriz 'git push origin x' orden "$BLOQUEA" 600 'echo relleno'
}

@test "matriz large: contrato de capas" {
  HOOK_=validate-layer-contract.sh
  matriz 'carga @.claude/enterprise/x' en_capa "$BLOQUEA" 8000 'relleno'
}

@test "matriz large: juez de responsabilidad" {
  HOOK_=responsibility-judge.sh
  matriz "run --no-""verify" en_sh "$BLOQUEA" 3000 'relleno'
}

# La lista de agentes es YAML: solo varias líneas.
@test "matriz large block: job protegido (tamaño × principio/final)" {
  local kb pos i n=0 mal fallos=""
  export SAVIA_AUTONOMOUS_MODE=1
  echo '{"tool_name":"Task","tool_input":{"subagent_type":"agente-caro"}}' > "$BATS_TEST_TMPDIR/in.json"
  for kb in 1 70 300; do
    for pos in principio final; do
      {
        echo 'protected_agents:'
        if [[ $pos == principio ]]; then echo '  - agente-caro'; fi
        relleno '  - agente-relleno-numero' $((kb * 1024)) $'\n'
        if [[ $pos == final ]]; then echo '  - agente-caro'; fi
      } > "$WS/.opencode/protected-jobs.yaml"
      mal=0
      for ((i = 0; i < ${SIGPIPE_REPS:-5}; i++)); do
        n=$((n + 1))
        run hook protected-job-guard.sh
        [[ "$status" -eq 2 ]] || mal=$((mal + 1))
      done
      ((mal == 0)) || fallos+=" ${kb}KB/$pos:$mal"
    done
  done
  echo "protected-job-guard: $n ejecuciones; fallos:$fallos"
  [ -z "$fallos" ]
}

@test "premisa: cada hook de la matriz declara set -uo pipefail" {
  local h
  for h in agent-git-discipline validate-bash-global block-gitignored-references memory-verified-gate \
    agent-dispatch-validate postponement-judge stop-dod-gate permission-mode-gate validate-layer-contract \
    responsibility-judge protected-job-guard; do
    grep -qE '^[[:space:]]*set -[a-z]*uo pipefail' "$HOOKS/$h.sh"
  done
}

@test "control del arnés: la matriz falla (fail) si el hook deja pasar lo que debe bloquear" {
  mkdir -p "$BATS_TEST_TMPDIR/stub"
  echo 'exit 0' > "$BATS_TEST_TMPDIR/stub/nada.sh"
  HOOKS="$BATS_TEST_TMPDIR/stub" HOOK_=nada.sh
  export SIGPIPE_REPS=1
  run matriz 'dato' orden "$BLOQUEA"
  [ "$status" -ne 0 ]
  [[ "$output" == *"12 ejecuciones"* ]]
}
