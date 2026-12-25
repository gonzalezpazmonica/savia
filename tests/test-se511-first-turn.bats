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
  export REPO="$REAL"
  P="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$REAL" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$P"
  cat > "$T/mk.py" <<'PY'
import json, os, sys
# mk.py <fichero> <modelo> <total> <variante>
path, model, total, variant = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
S = "SECRETO-CONTENIDO /home/zutanita/privado "
def att(**a): return {"type": "attachment", "attachment": a, "sessionId": "id-de-sesion-1234"}
files = [{"type": "Project", "path": "/home/zutanita/r/CLAUDE.md", "content": "i" * 400},
         {"type": "AutoMem", "path": "/home/zutanita/m/MEMORY.md", "content": "m" * 200}]
EXT = "/home/zutanita/r/.claude/external-memory/auto/MEMORY.md"
if variant in ("externa", "externa-vacia"):
    files.append({"type": "Project", "path": EXT, "content": "e" * 100 if variant == "externa" else ""})
if variant == "nombre-parecido":
    files.append({"type": "Project", "path": "/home/zutanita/r/docs/external-memory.md", "content": "d" * 100})
if variant == "import-interno":
    files.append({"type": "Project", "path": os.environ["REPO"] + "/docs/hechos.md", "content": "d" * 100})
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
if variant == "sin-registro": rows = [r for r in rows if r.get("attachment", {}).get("type") != "instructions"]
if os.environ.get("CWD"): rows = [dict(r, cwd=os.environ["CWD"]) for r in rows]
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
mem() { get "' '.join(str(d['external_memory']['$1'][k]) for k in ('sessions','loaded','not_loaded','no_data'))"; }
approve() { printf '{"projects":{"%s":{"hasClaudeMdExternalIncludesApproved":%s}}}' "$REAL" "$1" > "$CLAUDE_CONFIG_DIR/.claude.json"; }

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
  [[ "$output" == *"todas: sin dato"* ]]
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

@test "first-turn memoria externa: sin aprobación y sin carga no informa que se cargó" {
  mk a modelo-a 10000; approve false
  first
  [[ "$output" == *"aprobación del @import (estado actual, no el de cada sesión): no"* ]]
  [[ "$output" == *"todas: 1 sesiones · con prueba de carga: 0 · sin prueba de carga: 1 · sin dato: 0"* ]]
  [[ "$output" != *"con prueba de carga: 1"* ]]
  first --json
  [ "$(echo "$output" | mem all)" = "1 0 1 0" ]
  [ "$(echo "$output" | get "d['external_memory']['approved']")" = "no" ]
}

@test "first-turn memoria externa: la aprobación no decide la carga, se informan por separado" {
  mk a modelo-a 10000; approve true
  first --json
  [ "$(echo "$output" | get "d['external_memory']['approved']")" = "sí" ]
  [ "$(echo "$output" | mem all)" = "1 0 1 0" ]
  mk b modelo-a 10000 externa; approve false
  first --json
  [ "$(echo "$output" | get "d['external_memory']['approved']")" = "no" ]
  [ "$(echo "$output" | mem all)" = "2 1 1 0" ]
}

@test "first-turn memoria externa: sin registro de instrucciones es «sin dato», no «sin cargar»" {
  mk a modelo-a 10000 sin-registro
  first --json
  [ "$(echo "$output" | mem all)" = "1 sin dato sin dato 1" ]
  [ "$(echo "$output" | get "d['external_memory']['approved']")" = "sin dato" ]
  mk b modelo-a 10000 rota; mk c modelo-a 10000
  first --json
  [ "$(echo "$output" | mem all)" = "3 0 1 2" ]
}

@test "first-turn memoria externa: una entrada vacía o un fichero de nombre parecido no son prueba" {
  mk a modelo-a 10000 externa-vacia; mk b modelo-a 10000 nombre-parecido
  first --json
  [ "$(echo "$output" | mem all)" = "2 0 2 0" ]
}

@test "first-turn memoria externa: cuenta aparte el checkout principal y su control de imports internos" {
  CWD="$REAL" mk a modelo-a 10000 import-interno
  CWD="$REAL" mk b modelo-a 10000
  CWD="$T/otro-worktree" mk c modelo-a 10000
  first --json
  [ "$(echo "$output" | mem all)" = "3 0 3 0" ]
  [ "$(echo "$output" | mem main_checkout)" = "2 0 2 0" ]
  [ "$(echo "$output" | get "d['external_memory']['main_checkout']['internal_import']")" = "1" ]
  first
  [[ "$output" == *"checkout principal: 2 sesiones"* ]]
  [[ "$output" == *"control: 1 cargan algún @import interno"* ]]
  [[ "$output" != *"$REAL"* ]]
}

@test "first-turn: avisa de que el reparto por pieza es orientativo y puede desviarse casi el doble" {
  mk a modelo-a 10000
  first
  [[ "$output" == *"reparto por pieza es orientativo"*"casi el doble"* ]]
  first --json
  [[ "$(echo "$output" | get "d['split_note']")" == *"casi el doble"* ]]
  run bash "$S" --help
  [[ "$output" == *"casi el doble"* ]]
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
