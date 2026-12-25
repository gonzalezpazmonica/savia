#!/usr/bin/env bats
# SE-511 — primer turno real por componentes (context-fixed-measure.sh --first-turn) sobre
# transcripciones sintéticas. Sin modelos, sin sesiones reales, HOME de juguete.
# Ref: docs/specs/SE-511-contexto-fijo-por-turno-a-la-mitad.spec.md (D2, AC-11)

bats_require_minimum_version 1.5.0

setup() {
  set -uo pipefail
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$ROOT/scripts/context-fixed-measure.sh"
  T="$(mktemp -d "$BATS_TEST_TMPDIR/ft.XXXXXX")"
  export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/cfg"
  mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR/projects" "$T/repo"
  export CONTEXT_FIXED_ROOT="$T/repo"
  REAL="$(cd "$T/repo" && pwd -P)"
  P="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$REAL" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$P"
  cat > "$T/mk.py" <<'PY'
import json, sys
# mk.py <fichero> <modelo> <total> <variante>
path, model, total, variant = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
S = "SECRETO-CONTENIDO /home/zutanita/privado "
def att(**a): return {"type": "attachment", "attachment": a, "sessionId": "id-de-sesion-1234"}
files = [{"type": "Project", "path": "/home/zutanita/r/CLAUDE.md", "content": "i" * 400},
         {"type": "AutoMem", "path": "/home/zutanita/m/MEMORY.md", "content": "m" * 200}]
if variant == "externa":
    files.append({"type": "Project", "path": "/home/zutanita/r/.claude/external-memory/auto/MEMORY.md",
                  "content": "e" * 100})
rows = [att(type="instructions", files=files),
        att(type="agent_listing_delta", addedLines=["a" * 300]),
        att(type="skill_listing", content="s" * 500),
        att(type="hook_additional_context", content=["h" * 50]),
        {"type": "user", "message": {"role": "user", "content": S}}]
if variant != "sin-peticion":
    tools = [{"name": "Bash", "description": "b" * 500}, {"name": "mcp__x__y", "description": "c" * 100},
             {"name": "Placeholder", "defer_loading": True, "description": "z" * 9000}]
    shape = {"system": [{"type": "text", "text": "p" * 1000}], "tools": tools}
    rows += [{"type": "api-request-shape", "shapeHash": "f", "shape": shape},
             {"type": "api-request-blob", "hash": "b1", "message": {"content": [{"type": "text", "text": "u" * 1700}]}},
             {"type": "api-request", "shapeHash": "f", "keep": 0, "tail": ["b1"]}]
def turn(t): return {"type": "assistant", "message": {"model": model, "usage": {"input_tokens": 2,
    "cache_creation_input_tokens": t - 1002, "cache_read_input_tokens": 1000, "output_tokens": 9}}}
rows += [turn(total), turn(total * 9)]
lines = [json.dumps(r) for r in rows]
if variant == "rota": lines.insert(1, "{roto")
open(path, "w").write("\n".join(lines) + "\n")
PY
}

teardown() { rm -rf "${T:?}"; }

mk() { python3 "$T/mk.py" "$P/$1.jsonl" "$2" "$3" "${4:-normal}"; }
get() { python3 -c "import json,sys;d=json.load(sys.stdin);print($1)"; }
comp() { get "[c for c in d['models']['$1']['components'] if c['key']=='$2'][0]$3"; }
first() { run --separate-stderr bash "$S" --first-turn "$@"; }

@test "first-turn: mediana, mínimo, máximo y n del primer turno, separados por modelo" {
  mk a modelo-a 10000; mk b modelo-a 30000; mk c modelo-a 20000; mk d modelo-b 5000
  first --json
  [ "$status" -eq 0 ]
  got=$(echo "$output" | get "' '.join(str(d['models']['modelo-a']['total'][k]) for k in ('median','min','max','n','origin'))")
  [ "$got" = "20000 10000 30000 3 medida" ]
  [ "$(echo "$output" | get "d['models']['modelo-b']['total']['n']")" = "1" ]
}

@test "first-turn: desglose con caracteres medidos, tokens estimados y resto siempre visible" {
  mk a modelo-a 10000
  first --json
  [ "$status" -eq 0 ]
  for par in instrucciones:400 memorias:200 agentes:300 skills:500 hooks:50 sistema:1000; do
    [ "$(echo "$output" | comp modelo-a "${par%:*}" "['chars']['median']")" = "${par#*:}" ]
    [ "$(echo "$output" | comp modelo-a "${par%:*}" "['tokens']['origin']")" = "estimada" ]
  done
  [ "$(echo "$output" | comp modelo-a mcp_herramientas "['chars']['n']")" = "1" ]
  sum=$(echo "$output" | get "sum(c['tokens']['median'] for c in d['models']['modelo-a']['components'] if c['tokens']['n'])")
  rest=$(echo "$output" | get "d['models']['modelo-a']['rest']['median']")
  [ $(( sum + rest )) -eq 10000 ]
  [ "$rest" -ge 0 ]
  first
  [[ "$output" == *"resto no atribuido"* ]]
  [[ "$output" == *"MCP: definiciones cargadas"* ]]
}

@test "first-turn: las herramientas diferidas sin cargar no cuentan" {
  mk a modelo-a 10000
  first --json
  [ "$(echo "$output" | comp modelo-a herramientas "['chars']['median']")" -lt 1000 ]
}

@test "first-turn: un dato ausente sale como «sin dato», nunca 0" {
  mk a modelo-a 10000 sin-peticion
  first --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | get "d['models']['modelo-a']['rest']['median']")" = "sin dato" ]
  [ "$(echo "$output" | comp modelo-a instrucciones "['tokens']['median']")" = "sin dato" ]
  [ "$(echo "$output" | comp modelo-a instrucciones "['chars']['median']")" = "400" ]
  [ "$(echo "$output" | comp modelo-a mcp_instrucciones "['chars']['median']")" = "sin dato" ]
}

@test "first-turn edge: sin ninguna sesión (empty) dice «sin dato» y sale 0" {
  first
  [ "$status" -eq 0 ]
  [[ "$output" == *"primer turno: sin dato"* ]]
  [[ "$output" == *"cargada en sin dato"* ]]
}

@test "first-turn: ni contenido, ni rutas, ni identificadores de sesión en la salida" {
  mk 0f3c9a11-sesion modelo-a 10000 externa
  for f in "" --json; do
    run bash "$S" --first-turn $f
    [ "$status" -eq 0 ]
    for secreto in SECRETO /home/ zutanita id-de-sesion 0f3c9a11 "$T" iiii eeee; do
      [[ "$output" != *"$secreto"* ]]
    done
  done
}

@test "first-turn: un nombre de modelo que no parece un modelo no se imprime" {
  mk a '/home/zutanita/modelo raro' 10000
  first
  [ "$status" -eq 0 ]
  [[ "$output" == *"## otro"* ]]
  [[ "$output" != *"zutanita"* ]]
}

@test "first-turn error: una transcripción ilegible o invalid se cuenta y no aborta" {
  mk bien modelo-a 10000
  printf '\xff\xfe basura\n{roto\n' > "$P/mala.jsonl"
  mkdir "$P/carpeta.jsonl"
  printf '{"type":"user","message":{"content":"x"}}\n' > "$P/sin-turno.jsonl"
  : > "$P/vacia.jsonl"
  first --json
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  got=$(echo "$output" | get "' '.join(str(d['counts'][k]) for k in ('with_turn','unreadable','without_turn'))")
  [ "$got" = "1 2 2" ]
}

@test "first-turn: con una línea rota antes del turno cuenta el total pero no inventa el desglose" {
  mk a modelo-a 10000 rota
  first --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | get "d['counts']['broken']")" = "1" ]
  [ "$(echo "$output" | get "d['models']['modelo-a']['total']['median']")" = "10000" ]
  [ "$(echo "$output" | comp modelo-a agentes "['chars']['median']")" = "sin dato" ]
}

@test "first-turn memoria externa: se informa de si se cargó y de la aprobación del @import" {
  mk a modelo-a 10000
  first
  [[ "$output" == *"cargada en 0 de 1 sesiones; imports externos aprobados: sin dato"* ]]
  mk b modelo-a 10000 externa
  printf '{"projects":{"%s":{"hasClaudeMdExternalIncludesApproved":false}}}' "$REAL" > "$CLAUDE_CONFIG_DIR/.claude.json"
  first
  [[ "$output" == *"cargada en 1 de 2 sesiones; imports externos aprobados: no"* ]]
}

@test "first-turn: --last limita a las N más recientes y los subagentes no cuentan" {
  mk vieja modelo-a 10000; mk nueva modelo-a 30000
  touch -d '2020-01-01' "$P/vieja.jsonl"
  mkdir -p "$P/s/subagents"; cp "$P/nueva.jsonl" "$P/s/subagents/agent.jsonl"
  first --last 1 --json
  [ "$(echo "$output" | get "d['models']['modelo-a']['total']['median']")" = "30000" ]
  first --json
  [ "$(echo "$output" | get "d['counts']['with_turn']")" = "2" ]
}

@test "first-turn: otro proyecto solo entra con --all-projects" {
  mk a modelo-a 10000
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/-otro"
  cp "$P/a.jsonl" "$CLAUDE_CONFIG_DIR/projects/-otro/b.jsonl"
  first --json
  [ "$(echo "$output" | get "d['counts']['with_turn']")" = "1" ]
  first --all-projects --json
  [ "$(echo "$output" | get "d['counts']['with_turn']")" = "2" ]
}

@test "first-turn error: --last 0 (boundary inválida) y opción desconocida fallan con uso" {
  mk a modelo-a 10000
  first --last 0
  [ "$status" -eq 2 ]
  first --recortar
  [ "$status" -eq 2 ]
}

@test "first-turn edge: un turno con uso zero no cuenta y un directorio nonexistent da «sin dato»" {
  printf '{"type":"assistant","message":{"model":"modelo-a","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}\n' > "$P/cero.jsonl"
  first --json
  [ "$(echo "$output" | get "d['counts']['without_turn']")" = "1" ]
  [ "$(echo "$output" | get "len(d['models'])")" = "0" ]
  CLAUDE_CONFIG_DIR="$T/no-existe" first
  [ "$status" -eq 0 ]
  [[ "$output" == *"primer turno: sin dato"* ]]
}

@test "first-turn: no escribe nada en la configuración ni en las transcripciones" {
  mk a modelo-a 10000
  antes=$(find "$CLAUDE_CONFIG_DIR" "$HOME" -type f -exec sha256sum {} + | sort)
  first
  [ "$status" -eq 0 ]
  [ "$(find "$CLAUDE_CONFIG_DIR" "$HOME" -type f -exec sha256sum {} + | sort)" = "$antes" ]
}
