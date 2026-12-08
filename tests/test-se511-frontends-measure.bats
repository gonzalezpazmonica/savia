#!/usr/bin/env bats
# SE-511 — medición del contexto fijo por frontend (Claude Code y OpenCode) en una sola ejecución:
# desglose por fichero, total por frontend, dos métodos de token (caracteres / 4 y proxy calibrado)
# y piezas locales (perfil activo, memoria indexada) sin rutas ni contenido.
# Ref: docs/specs/SE-511-contexto-fijo-por-turno-a-la-mitad.spec.md (D2, AC-2, AC-11)
#      docs/evidence/SE-511-linea-base-frontends-20261201.md

bats_require_minimum_version 1.5.0   # run --separate-stderr

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  S="$ROOT/scripts/context-fixed-measure.sh"
  T="$BATS_TEST_TMPDIR"
  export HOME="$T/home"; mkdir -p "$HOME"   # sin memoria del frontend salvo que el test la cree
}

jq_py() { python3 -c "import json,sys;d=json.load(sys.stdin);print($1)"; }

# Raíz sintética con los dos frontends: CLAUDE.md importa docs/a.md; OpenCode lista AGENTS.md,
# CLAUDE.md y el perfil local (gitignored).
mkroot() {
  mkdir -p "$T/r/docs" "$T/r/.claude/profiles"
  printf '# Raíz\n@docs/a.md\n@.claude/profiles/active-user.md\n' > "$T/r/CLAUDE.md"
  printf 'abcdefgh\n' > "$T/r/docs/a.md"
  printf 'agentes y más agentes\n' > "$T/r/AGENTS.md"
  printf '{"instructions": ["AGENTS.md", "CLAUDE.md", ".claude/profiles/active-user.md"]}\n' > "$T/r/opencode.json"
  printf '.claude/profiles/active-user.md\n.claude/external-memory\n' > "$T/r/.gitignore"
  git -C "$T/r" init -q
}
chars() { wc -m < "$1" | tr -d ' '; }

@test "frontends: total por frontend con desglose por fichero y los dos métodos de token" {
  mkroot
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  cc=$(echo "$output" | jq_py '" ".join(p["name"] for p in d["frontends"]["claude"]["pieces"])')
  oc=$(echo "$output" | jq_py '" ".join(p["name"] for p in d["frontends"]["opencode"]["pieces"])')
  [ "$cc" = "CLAUDE.md docs/a.md" ]
  [ "$oc" = "AGENTS.md CLAUDE.md docs/a.md" ]
  c=$(( $(chars "$T/r/CLAUDE.md") + $(chars "$T/r/docs/a.md") ))
  got=$(echo "$output" | jq_py 'd["frontends"]["claude"]["chars"], d["frontends"]["claude"]["tokens"], d["frontends"]["claude"]["tokens_calibrated"]')
  [ "$got" = "$c $(( c / 4 )) $(( (c * 10 + 21) / 22 ))" ]
  # el método está declarado en la salida
  [ "$(echo "$output" | jq_py 'd["tokenizer"]["calibrated"]["chars_per_token"]')" = "2.2" ]
}

@test "frontends: salida de texto con TOTAL por frontend" {
  mkroot
  CONTEXT_FIXED_ROOT="$T/r" run bash "$S" --frontends
  [ "$status" -eq 0 ]
  [[ "$output" == *"TOTAL claude"* ]]
  [[ "$output" == *"TOTAL opencode"* ]]
}

@test "frontends negativo: un @import que falta no cuenta 0 en silencio, falla sin TOTAL" {
  mkroot
  printf '@docs/no-existe.md\n' >> "$T/r/docs/a.md"
  CONTEXT_FIXED_ROOT="$T/r" run bash "$S" --frontends
  [ "$status" -eq 1 ]
  [[ "$output" == *"inexistente"* ]]
  [[ "$output" != *"TOTAL"* ]]
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 1 ]
  [ -z "$output" ]   # ningún JSON parcial
}

@test "frontends negativo: import roto alcanzable solo desde OpenCode también falla" {
  mkroot
  printf 'ver @docs/solo-oc.md\n' >> "$T/r/AGENTS.md"
  CONTEXT_FIXED_ROOT="$T/r" run bash "$S" --frontends
  [ "$status" -eq 1 ]
  [[ "$output" == *"solo-oc.md"* ]]
  [[ "$output" != *"TOTAL"* ]]
}

@test "frontends: perfil y memoria externa locales cuentan con etiqueta, sin ruta ni contenido" {
  mkroot
  mkdir -p "$T/fuera/auto" "$T/r/.claude/external-memory"
  printf 'Nombre: SecretoPersonal123\n' > "$T/r/.claude/profiles/active-user.md"
  printf -- '- recuerdo privado XYZ\n' > "$T/fuera/auto/MEMORY.md"
  ln -s "$T/fuera/auto" "$T/r/.claude/external-memory/auto"   # como en el checkout real
  printf '@.claude/external-memory/auto/MEMORY.md\n' >> "$T/r/CLAUDE.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  labels=$(echo "$output" | jq_py '" ".join(p["name"] for p in d["frontends"]["claude"]["pieces"] if p["kind"]=="local")')
  [ "$labels" = "perfil-activo memoria-externa" ]
  [[ "$output$stderr" != *SecretoPersonal123* ]] && [[ "$output$stderr" != *XYZ* ]]
  [[ "$output$stderr" != *"$T"* ]] && [[ "$output$stderr" != *active-user* ]]
}

@test "local: import gitignored detrás de un enlace a fuera de la raíz cuenta (antes: error)" {
  mkroot
  mkdir -p "$T/fuera/auto" "$T/r/.claude/external-memory"
  printf 'memoria\n' > "$T/fuera/auto/MEMORY.md"
  ln -s "$T/fuera/auto" "$T/r/.claude/external-memory/auto"
  printf '@.claude/external-memory/auto/MEMORY.md\n' >> "$T/r/CLAUDE.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --local --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py 'sum(1 for p in d["pieces"] if p["kind"]=="local")')" = "1" ]
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --versioned --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py 'len(d["pieces"])')" = "2" ]
}

@test "local negativo: enlace versionado (no ignorado) que sale de la raíz sigue siendo error" {
  mkroot
  mkdir -p "$T/fuera"; printf 'x\n' > "$T/fuera/x.md"
  ln -s "$T/fuera" "$T/r/docs/fuera"
  printf '@docs/fuera/x.md\n' >> "$T/r/CLAUDE.md"
  CONTEXT_FIXED_ROOT="$T/r" run bash "$S" --frontends
  [ "$status" -eq 1 ]
  [[ "$output" != *"TOTAL"* ]]
}

@test "frontends: memoria auto de Claude Code cuenta solo en claude y solo sus 200 primeras líneas" {
  mkroot
  slug=$(python3 -c 'import re,sys;print(re.sub(r"[^A-Za-z0-9]","-",sys.argv[1]))' "$(cd "$T/r" && pwd -P)")
  mem="$HOME/.claude/projects/$slug/memory"; mkdir -p "$mem"
  for i in $(seq 1 250); do printf 'línea %03d\n' "$i"; done > "$mem/MEMORY.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  want=$(head -n 200 "$mem/MEMORY.md" | wc -m | tr -d ' ')
  got=$(echo "$output" | jq_py '[p["chars"] for p in d["frontends"]["claude"]["pieces"] if p["name"]=="memoria-frontend"][0]')
  [ "$got" = "$want" ]
  [ "$(echo "$output" | jq_py 'sum(1 for p in d["frontends"]["opencode"]["pieces"] if p["name"]=="memoria-frontend")')" = "0" ]
  [[ "$output$stderr" != *"$slug"* ]]
}

@test "frontends: sin memoria del frontend ni ficheros de usuario no hay piezas fantasma" {
  mkroot
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py 'sum(1 for f in d["frontends"].values() for p in f["pieces"] if p["kind"]=="local")')" = "0" ]
  [ "$(echo "$output" | jq_py 'd["frontends"]["claude"]["local_absent"]')" = "1" ]
}

@test "frontends: CLAUDE.md de usuario y AGENTS.md global de OpenCode cuentan en su frontend" {
  mkroot
  mkdir -p "$HOME/.claude" "$HOME/.config/opencode"
  printf 'usuario cc\n' > "$HOME/.claude/CLAUDE.md"
  printf 'usuario oc\n' > "$HOME/.config/opencode/AGENTS.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py '[p["name"] for p in d["frontends"]["claude"]["pieces"] if p["kind"]=="local"]')" = "['claude-md-usuario']" ]
  [ "$(echo "$output" | jq_py '[p["name"] for p in d["frontends"]["opencode"]["pieces"] if p["kind"]=="local"]')" = "['agents-md-usuario']" ]
}

@test "frontends negativo: CLAUDE.md de usuario con @import falla (no se infra-cuenta en silencio)" {
  mkroot
  mkdir -p "$HOME/.claude"
  printf '@~/.claude/otra.md\n' > "$HOME/.claude/CLAUDE.md"
  CONTEXT_FIXED_ROOT="$T/r" run bash "$S" --frontends
  [ "$status" -eq 1 ]
  [[ "$output" != *"TOTAL"* ]]
}

@test "frontends: --check no existe para --frontends (sale con 2)" {
  run bash "$S" --frontends --check
  [ "$status" -eq 2 ]
}

@test "tokenizador: el proxy calibrado queda dentro del error declarado frente al proveedor" {
  # Datos del proveedor (Haiku, claude -p, mediana − vacío): evidencia AC-3 del 2026-11-28.
  f="$ROOT/tests/evals/se511-d4/results/tokcount-AC3-20261128.json"
  run python3 - "$f" <<'PY'
import json, math, sys
d = json.load(open(sys.argv[1]))["textos"]
errs = []
for k in ("cc_versioned", "cc_hooks", "oc_script", "oc_config", "cc_total"):
    t = d[k]; cal = math.ceil(t["chars"] / 2.2)
    errs.append((cal - t["proveedor"]) / t["proveedor"] * 100)
print("%.1f %.1f" % (min(errs), max(errs)))
assert min(errs) >= -3.5 and max(errs) <= 5.5, errs   # banda declarada: -3,0 % a +5,1 %
c4 = [(t["chars"] // 4 - t["proveedor"]) / t["proveedor"] * 100 for k, t in d.items() if t["proveedor"]]
assert max(c4) < -40, c4   # caracteres / 4 infra-cuenta más de un 40 %
PY
  [ "$status" -eq 0 ]
  grep -q 'CAL_CHARS_PER_TOKEN = 2.2' "$S"
}

@test "frontends: el repo real da la misma cifra versionada en dos ejecuciones" {
  run --separate-stderr bash "$S" --frontends --json; [ "$status" -eq 0 ]
  a=$(echo "$output" | jq_py '[(k, f["versioned_tokens"]) for k, f in sorted(d["frontends"].items())]')
  run --separate-stderr bash "$S" --frontends --json; [ "$status" -eq 0 ]
  b=$(echo "$output" | jq_py '[(k, f["versioned_tokens"]) for k, f in sorted(d["frontends"].items())]')
  [ -n "$a" ] && [ "$a" = "$b" ]
}

# P1-1 (revisión r1): Claude Code carga sin @import todo .claude/rules/**/*.md y CLAUDE.local.md.
@test "frontends: .claude/rules/**/*.md cuenta en claude y no en opencode; sin .md ni paths: condicionales" {
  mkroot
  mkdir -p "$T/r/.claude/rules/domain"
  printf 'regla sintetica\n' > "$T/r/.claude/rules/domain/x.md"
  printf '{}\n' > "$T/r/.claude/rules/rule-manifest.json"
  printf -- '---\npaths:\n  - "src/**"\n---\ncondicional\n' > "$T/r/.claude/rules/cond.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  cc=$(echo "$output" | jq_py '" ".join(p["name"] for p in d["frontends"]["claude"]["pieces"])')
  oc=$(echo "$output" | jq_py '" ".join(p["name"] for p in d["frontends"]["opencode"]["pieces"])')
  [ "$cc" = "CLAUDE.md docs/a.md .claude/rules/domain/x.md" ]
  [[ "$oc" != *rules* ]]
  [[ "$cc" != *cond.md* ]] && [[ "$cc" != *rule-manifest* ]]
  # lo condicional no se cuenta, pero queda declarado en la salida
  [ "$(echo "$output" | jq_py 'd["frontends"]["claude"]["conditional_rules"]')" = "1" ]
}

@test "frontends: .claude/rules/ gitignored y CLAUDE.local.md cuentan como locales con etiqueta, sin ruta" {
  mkroot
  mkdir -p "$T/r/.claude/rules"
  printf '.claude/rules/priv.local.md\nCLAUDE.local.md\n' >> "$T/r/.gitignore"
  printf 'SecretoRegla999\n' > "$T/r/.claude/rules/priv.local.md"
  printf 'SecretoLocal888\n' > "$T/r/CLAUDE.local.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py 'sum(1 for p in d["frontends"]["claude"]["pieces"] if p["kind"]=="local")')" = "2" ]
  [ "$(echo "$output" | jq_py 'sum(1 for p in d["frontends"]["opencode"]["pieces"] if p["kind"]=="local")')" = "0" ]
  [[ "$output$stderr" != *Secreto* ]] && [[ "$output$stderr" != *priv.local* ]] && [[ "$output$stderr" != *CLAUDE.local* ]]
}

@test "frontends: --versioned (trinquete) no cambia por las reglas de .claude/rules" {
  mkroot
  mkdir -p "$T/r/.claude/rules"; printf 'regla\n' > "$T/r/.claude/rules/x.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --versioned --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py '" ".join(p["name"] for p in d["pieces"])')" = "CLAUDE.md docs/a.md" ]
}

@test "frontends: el repo real cuenta sus reglas versionadas de .claude/rules en claude" {
  run --separate-stderr bash "$S" --frontends --json; [ "$status" -eq 0 ]
  n=$(echo "$output" | jq_py 'sum(1 for p in d["frontends"]["claude"]["pieces"] if p["name"].startswith(".claude/rules/"))')
  want=$(git -C "$ROOT" ls-files '.claude/rules/*.md' | wc -l | tr -d ' ')
  [ "$n" -ge 1 ] && [ "$n" = "$want" ]
}

@test "frontends: una regla con frontmatter de más de 4096 bytes y paths: al final es condicional" {
  mkroot
  mkdir -p "$T/r/.claude/rules"
  python3 -c "
import sys
sys.stdout.write('---\n' + 'descripcion: ' + 'x'*5000 + '\npaths: [\"src/**\"]\n---\ncuerpo\n')" > "$T/r/.claude/rules/larga.md"
  CONTEXT_FIXED_ROOT="$T/r" run --separate-stderr bash "$S" --frontends --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq_py 'd["frontends"]["claude"]["conditional_rules"]')" = "1" ]
  [ "$(echo "$output" | jq_py 'sum(1 for p in d["frontends"]["claude"]["pieces"] if p["name"].startswith(".claude/rules/"))')" = "0" ]
}

# Evidencia y CHANGELOG públicos: las cifras publicadas deben coincidir entre sí (P2-a, P2-b, P2-c de la r1).
EV() { echo "$ROOT/docs/evidence/SE-511-linea-base-frontends-20261201.md"; }
ev_cell() { # $1 = frontend, $2 = columna (2 versionado, 3 local, 4 total, 5 car/4), sin puntos ni asteriscos
  grep -E "^\| $1 \| [0-9]" "$(EV)" | head -1 | awk -F'|' -v c="$2" '{print $c}' | tr -d ' .*'
}

@test "evidencia: Versionado + Local = TOTAL en cada frontend (la columna Local es TOTAL - Versionado)" {
  for f in "Claude Code" "OpenCode"; do
    v=$(ev_cell "$f" 3); l=$(ev_cell "$f" 4); t=$(ev_cell "$f" 5)
    [ -n "$v" ] && [ -n "$l" ] && [ -n "$t" ]
    [ $((v + l)) -eq "$t" ]
  done
}

@test "CHANGELOG: la línea base publicada coincide con el TOTAL cal de la evidencia" {
  cc=$(ev_cell "Claude Code" 5); oc=$(ev_cell "OpenCode" 5)
  f="$ROOT/CHANGELOG.d/se511-medicion-frontends.md"
  fmt() { python3 -c "print(f'{int($1):,}'.replace(',', '.'))"; }
  grep -q "$(fmt "$cc") (Claude Code)" "$f"
  grep -q "$(fmt "$oc") (OpenCode)" "$f"
}

@test "evidencia: la explicación de la cifra del worktree nombra los cuatro locales ausentes" {
  linea=$(grep -F "En un worktree" "$(EV)")
  [[ "$linea" == *perfil* ]] && [[ "$linea" == *"memoria externa"* ]]
  [[ "$linea" == *CLAUDE.local.md* ]] && [[ "$linea" == *pm-config.local.md* ]]
}

# Revisión Codex #1775 P2: la evidencia pública no debe publicar tamaños de ficheros privados de la operadora.
@test "evidencia: no publica tamaños por pieza local (memoria, perfil, locales de usuario)" {
  run grep -nE '^\| (memoria-externa|memoria-frontend|claude-local|perfil-activo|regla-local|agents-md-usuario)' "$(EV)"
  echo "$output"
  [ "$status" -ne 0 ]
  run grep -nE 'es memoria \(externa|10\.113' "$(EV)"
  [ "$status" -ne 0 ]
}
