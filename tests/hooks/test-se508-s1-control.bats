#!/usr/bin/env bats
# SE-508 S1 (control) — lista de webs por instalación, textos de las escenas confirmadas el 2026-11-28 y
# línea del registro de decisiones sin persona. Mismas entradas contra el hook de Claude Code y el binding de OpenCode.
# Ref: docs/specs/SE-508-mcp-webfetch-pretooluse-guard.spec.md (puntos 2, 4 y 8; AC-6, AC-8b, AC-9)
# Hook: .claude/hooks/mcp-effect-guard.sh · Núcleo: .claude/hooks/lib/mcp_effect_guard.py
# Binding: scripts/opencode-plugin/savia-gates/lib/mcp-effect-guard.ts
# Nada toca red ni el ~/.savia real: HOME apunta a un directorio temporal (se508_setup).

load se508-fixture

# Dos hosts en el árbol y en el main remoto de fixture, para poder estrechar la lista desde la persona.
SE508_HOSTS='docs.ejemplo.org
docs.otro.org'

setup() {
  se508_setup
  export SAVIA_MCP_GUARD_TEST_TODAY=2026-11-28  # después de OBSERVE_UNTIL: enforce con persona
  CLI="$REPO_ROOT/scripts/opencode-plugin/savia-gates/__tests__/mcp-effect-guard-cli.ts"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then
    TS_RUNTIME="bun"
  elif [[ -x "$SE508_REAL_HOME/.bun/bin/bun" ]]; then
    TS_RUNTIME="$SE508_REAL_HOME/.bun/bin/bun"
  elif node --experimental-strip-types --no-warnings -e '' >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types --no-warnings"
  fi
}
teardown() { se508_teardown; }

require_ts() {
  if [[ -z "$TS_RUNTIME" && "${SAVIA_REQUIRE_TS:-}" == "1" ]]; then
    echo "SAVIA_REQUIRE_TS=1 y no hay runtime TypeScript" >&2
    return 1
  fi
  [[ -n "$TS_RUNTIME" ]] || skip "sin runtime TypeScript (bun o node >= 22.6)"
}

fetch() { se508_payload WebFetch "{\"url\":\"$1\"}"; }
ts_out() { printf '%s' "$1" | $TS_RUNTIME "$CLI" --root "$WS" --core-root "$WS"; }
ts_decision() { ts_out "$1" | jq -r '.decision'; }
ts_reason() { ts_out "$1" | jq -r '.reason'; }
last_summary() { jq -r 'select(.tool=="WebFetch") | .summary' "$SAVIA_MCP_GUARD_TEST_LOG" | tail -n 1; }

# --- lista por instalación (~/.savia/webfetch-allow-hosts)

@test "sin fichero de la persona manda la lista por defecto del repo: host de la lista pasa" {
  [ ! -e "$HOME/.savia/webfetch-allow-hosts" ]
  [ "$(hook_decision "$(fetch https://docs.ejemplo.org/guia)")" = pass ]
}

@test "negativo: el fichero de la persona estrecha la lista: un host que quitó pregunta y el que dejó pasa" {
  se508_person_hosts 'docs.otro.org'
  [ "$(hook_decision "$(fetch https://docs.ejemplo.org/guia)")" = ask ]
  [ "$(hook_decision "$(fetch https://docs.otro.org/guia)")" = pass ]
}

@test "negativo: el fichero de la persona no afloja: un host que no está en el main remoto pregunta" {
  se508_person_hosts 'docs.ejemplo.org
atacante.test'
  [ "$(hook_decision "$(fetch https://atacante.test/x)")" = ask ]
}

@test "fail-closed: fichero de la persona ilegible (línea que no es un host) → ningún host permitido" {
  se508_person_hosts 'docs.ejemplo.org
esto no es un host'
  [ "$(hook_decision "$(fetch https://docs.ejemplo.org/guia)")" = ask ]
}

@test "fail-closed: fichero de la persona vacío → ningún host permitido (no vuelve a la lista por defecto)" {
  se508_person_hosts ''
  [ "$(hook_decision "$(fetch https://docs.ejemplo.org/guia)")" = ask ]
}

# --- texto de la escena 1 (con persona)

@test "escena 1: web fuera de la lista con dirección limpia → pregunta con el texto confirmado" {
  [ "$(hook_decision "$(fetch https://otro.test/x)")" = ask ]
  [ "$(hook_reason "$(fetch https://otro.test/x)")" = "Savia quiere abrir una web que no está en tu lista. Sitio: otro.test. ¿La abro?" ]
}

@test "escena 1: host de la lista con datos después del ? → pregunta y dice cuántos caracteres sobran" {
  r=$(hook_reason "$(fetch 'https://docs.ejemplo.org/a?q=secreto')")
  [[ "$r" == "Savia quiere abrir una web de tu lista con datos en la dirección. Sitio: docs.ejemplo.org. La dirección lleva 9 caracteres de más"* ]]
  [[ "$r" == *"¿La abro?" ]]
}

# --- escena 2 (sin persona): rechazo sin pregunta y línea del registro de decisiones

@test "escena 2: sin persona, web fuera de la lista → deny sin pregunta y aviso «se bloqueó una web fuera de tu lista: X»" {
  export SAVIA_AUTONOMOUS_RUN=1
  [ "$(hook_decision "$(fetch https://github.example.test/x)")" = deny ]
  r=$(hook_reason "$(fetch https://github.example.test/x)")
  [[ "$r" != *"?"* ]]
  [[ "$r" == *"se bloqueó una web fuera de tu lista: github.example.test"* ]]
  [ "$(last_summary)" = "se bloqueó una web fuera de tu lista: github.example.test" ]
}

@test "escena 2: sin persona, host de la lista con datos en la dirección → deny y aviso propio" {
  export SAVIA_AUTONOMOUS_RUN=1
  [ "$(hook_decision "$(fetch 'https://docs.ejemplo.org/a?q=1')")" = deny ]
  [ "$(last_summary)" = "se bloqueó una web de tu lista con datos en la dirección: docs.ejemplo.org" ]
}

@test "escena 2: el rechazo sin persona dice dónde queda la línea (registro de decisiones), no promete un aviso que nadie entrega" {
  export SAVIA_AUTONOMOUS_RUN=1
  r=$(hook_reason "$(fetch https://otro.test/x)")
  [[ "$r" == *"se bloqueó una web fuera de tu lista: otro.test. Queda en el registro de decisiones." ]]
  [[ "$r" != *"aviso de la mañana"* ]]
  [ "$(last_summary)" = "se bloqueó una web fuera de tu lista: otro.test" ]
}

@test "negativo: sin persona y con el registro sin poder escribirse, el rechazo no dice que la línea quedó guardada" {
  export SAVIA_AUTONOMOUS_RUN=1
  : > "$TMPD/no-es-dir"
  export SAVIA_MCP_GUARD_TEST_LOG="$TMPD/no-es-dir/decisions.jsonl"
  [ "$(hook_decision "$(fetch https://otro.test/x)")" = deny ]
  r=$(hook_reason "$(fetch https://otro.test/x)")
  [[ "$r" == *"se bloqueó una web fuera de tu lista: otro.test. No se pudo guardar en el registro de decisiones." ]]
  [[ "$r" != *"Queda en"* ]]
}

@test "paridad: rechazo sin persona con registro bueno y roto, mismo motivo en hook y binding" {
  require_ts
  export SAVIA_AUTONOMOUS_RUN=1
  [ "$(hook_reason "$(fetch https://otro.test/x)")" = "$(ts_reason "$(fetch https://otro.test/x)")" ]
  : > "$TMPD/no-es-dir"
  export SAVIA_MCP_GUARD_TEST_LOG="$TMPD/no-es-dir/decisions.jsonl"
  [[ "$(ts_reason "$(fetch https://otro.test/x)")" == *"No se pudo guardar en el registro de decisiones." ]]
}

@test "escena 2: con persona, la línea de registro no dice «se bloqueó» (solo se preguntó)" {
  hook_decision "$(fetch https://otro.test/x)" >/dev/null
  [[ "$(last_summary)" != "se bloqueó"* ]]
}

# --- lista inicial del repo (elegida por la operadora el 2026-11-28)

@test "lista por defecto: documentación medida + github.com, raw.githubusercontent.com y claude.com" {
  f="$REPO_ROOT/config/webfetch-allow-hosts"
  for h in code.claude.com platform.claude.com docs.python.org www.first.org www.cisa.gov \
           github.com raw.githubusercontent.com claude.com; do
    grep -qx "$h" "$f" || { echo "falta $h" >&2; return 1; }
  done
}

@test "lista por defecto: todas las líneas son hosts válidos para el núcleo" {
  run python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import mcp_effect_guard as g; g.parse_hosts(open(sys.argv[2]).read())' \
    "$REPO_ROOT/.claude/hooks/lib" "$REPO_ROOT/config/webfetch-allow-hosts"
  [ "$status" -eq 0 ]
}

# --- misma batería en el binding de OpenCode

@test "paridad: lista de la persona, textos y rechazo sin persona iguales en hook y binding" {
  require_ts
  se508_person_hosts 'docs.otro.org'
  for u in https://docs.ejemplo.org/guia https://docs.otro.org/guia https://otro.test/x 'https://docs.otro.org/a?q=1'; do
    [ "$(hook_decision "$(fetch "$u")")" = "$(ts_decision "$(fetch "$u")")" ] || { echo "decisión distinta: $u" >&2; return 1; }
    [ "$(hook_reason "$(fetch "$u")")" = "$(ts_reason "$(fetch "$u")" | sed 's/^null$//')" ] || { echo "motivo distinto: $u" >&2; return 1; }
  done
  export SAVIA_AUTONOMOUS_RUN=1
  [ "$(ts_decision "$(fetch https://otro.test/x)")" = deny ]
  [[ "$(ts_reason "$(fetch https://otro.test/x)")" == *"se bloqueó una web fuera de tu lista: otro.test"* ]]
}

# --- revisión r1 (P2-4): esta batería corre en la CI de cada PR, en el paso fijo de SE-508
@test "revisión r1 P2-4: ci.yml ejecuta esta batería de S1 en el paso de SE-508 con SAVIA_REQUIRE_TS=1" {
  run python3 - "$REPO_ROOT/.github/workflows/ci.yml" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
need = "tests/hooks/test-se508-s1-control.bats"
for job in wf["jobs"].values():
    steps = job.get("steps", [])
    for i, st in enumerate(steps):
        live = [l.strip() for l in str(st.get("run", "")).splitlines()]
        live = [l for l in live if l and not l.startswith("#")]
        hits = [l for l in live if need in l]
        if not hits:
            continue
        assert not any(x in l for l in hits for x in ("|| true", "|| :", "|| exit 0")), f"fallo oculto: {hits}"
        assert not any(l.startswith("set +e") for l in live), "set +e oculta fallos"
        assert str(st.get("env", {}).get("SAVIA_REQUIRE_TS")) == "1", "sin SAVIA_REQUIRE_TS=1"
        assert any("setup-bun" in str(s.get("uses", "")) for s in steps[:i]), "Bun no está preparado antes"
        print("OK")
        sys.exit(0)
sys.exit("ningún paso de CI ejecuta tests/hooks/test-se508-s1-control.bats")
PY
  [ "$status" -eq 0 ]
  [ "$output" = OK ]
}
