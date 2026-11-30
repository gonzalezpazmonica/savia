#!/usr/bin/env bats
# tests/test-hooks-ast-blast-argv.bats — L2/L3: la ruta y el patrón de la
# herramienta nunca forman parte del texto de un programa.
#
# ast-comprehend-hook.sh metía el patrón y las coincidencias dentro de
# `python3 -c "…'$PATTERN'…'''$MATCHES_TEXT'''…"`; blast-radius-hook.sh metía
# la ruta relativa en `bash -c "… -- '$RELPATH'"`. Una comilla en el dato
# ejecutaba código en cada llamada. Aquí el dato lleva un centinela: si se
# crea, el hook ha ejecutado el dato.

setup() {
  T="$BATS_TEST_TMPDIR/w"
  mkdir -p "$T"
  SRC="$BATS_TEST_DIRNAME/.."
}

teardown() { cd /; }

# ── ast-comprehend-hook ─────────────────────────────────────────────────────
# Copia el hook en un workspace temporal con un ACM simulado que devuelve
# una función cuyo nombre contiene el patrón entero (así hay coincidencia y
# el texto de coincidencias también lleva la carga).
ast_env() {
  A="$T/ast"; mkdir -p "$A/.claude/hooks" "$A/scripts"
  cp "$SRC/.claude/hooks/ast-comprehend-hook.sh" "$A/.claude/hooks/"
  cat > "$A/scripts/ast-comprehend.sh" <<'EOS'
#!/usr/bin/env bash
python3 -I -c 'import json, os; p = os.environ["FAKE_ACM_NAME"]; print(json.dumps({"structure": {"functions": [{"name": p + "_fn"}], "classes": []}, "imports": []}))'
EOS
}

ast_run() { # patrón
  local input
  input=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Grep", "tool_input": {"pattern": sys.argv[1]}}))' "$1")
  ( cd "$A" && FAKE_ACM_NAME="$1" bash "$A/.claude/hooks/ast-comprehend-hook.sh" <<< "$input" )
}

ast_expected() { # patrón → JSON esperado
  python3 -I -c 'import json, sys; p = sys.argv[1]; print(json.dumps({"additionalContext": "ACM matches for " + repr(p) + ":\n" + "function: " + p + "_fn"}))' "$1"
}

@test "ast: patrón normal produce el contexto ACM esperado" {
  ast_env
  run ast_run "lookup"
  [ "$status" -eq 0 ]
  [ "$output" = "$(ast_expected lookup)" ]
}

@test "ast: patrón con ''' y cierre de llamada no ejecuta código y da la misma forma" {
  ast_env
  local p="q'''); __import__('os').system('touch $T/centinela'); ('x'''"
  run ast_run "$p"
  [ "$status" -eq 0 ]
  [ ! -e "$T/centinela" ]
  [ "$output" = "$(ast_expected "$p")" ]
}

@test "ast: patrón con comilla simple sola sale entero en el contexto" {
  ast_env
  local p="'); __import__('os').system('touch $T/centinela'); ('"
  run ast_run "$p"
  [ "$status" -eq 0 ]
  [ ! -e "$T/centinela" ]
  [ "$output" = "$(ast_expected "$p")" ]
}

@test "ast: tool_name con ''' no ejecuta código y Read sigue en silencio" {
  ast_env
  local input
  input=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Read", "x": sys.argv[1]}))' \
    "''' + __import__('os').system('touch $T/centinela') + '''")
  run bash -c 'cd "$1" && bash .claude/hooks/ast-comprehend-hook.sh' _ "$A" <<< "$input"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$T/centinela" ]
}

# ── blast-radius-hook ───────────────────────────────────────────────────────
blast_env() {
  H="$T/h"; mkdir -p "$H/.claude/hooks" "$H/scripts" "$H/repo"
  cp "$SRC/.claude/hooks/blast-radius-hook.sh" "$H/.claude/hooks/"
  BLASTLOG="$H/blast.log"; : > "$BLASTLOG"
  cat > "$H/scripts/blast-radius.sh" <<EOS
#!/usr/bin/env bash
echo "\$2" >> "$BLASTLOG"
case "\$2" in alfa) echo '{"total": 3}' ;; *) echo '{"total": 0}' ;; esac
EOS
  ( cd "$H/repo" && git init -q && git config user.email t@example.com && git config user.name T )
  printf 'def alfa():\n    pass\n\ndef beta():\n    pass\n' > "$H/repo/ab.py"
  cp "$H/repo/ab.py" "$H/repo/a'b\$(touch centinela).py"
  ( cd "$H/repo" && git add . && git commit -qm init )
}

blast_run() { ( cd "$H/repo" && SAVIA_BLAST_RADIUS=on bash "$H/.claude/hooks/blast-radius-hook.sh" --file "$1" 2>&1 </dev/null ); }

@test "blast: nombre con comilla y \$(…) no ejecuta código" {
  blast_env
  run blast_run "a'b\$(touch centinela).py"
  [ "$status" -eq 0 ]
  [ ! -e "$H/repo/centinela" ]
}

@test "blast: nombre con comillas emparejadas y \$(…) no ejecuta código" {
  blast_env
  cp "$H/repo/ab.py" "$H/repo/x'\$(touch centinela)'.py"
  ( cd "$H/repo" && git add . && git commit -qm par )
  run blast_run "x'\$(touch centinela)'.py"
  [ "$status" -eq 0 ]
  [ ! -e "$H/repo/centinela" ]
  [[ "$output" == *"AFFECTED: 'alfa' → 3 fichero(s) dependientes"* ]]
}

@test "blast: nombre con comilla da la misma salida que un nombre normal" {
  blast_env
  run blast_run "ab.py"
  [ "$status" -eq 0 ]
  local normal="$output"
  [[ "$normal" == *"AFFECTED: 'alfa' → 3 fichero(s) dependientes"* ]]
  run blast_run "a'b\$(touch centinela).py"
  [ "$status" -eq 0 ]
  [ "$output" = "$normal" ]
  [ "$(sort "$BLASTLOG" | uniq -c | awk '{print $1}' | sort -u)" = "2" ]
}

@test "blast: la ruta absoluta con comilla dentro del repo también va por argv" {
  blast_env
  run blast_run "$H/repo/a'b\$(touch centinela).py"
  [ "$status" -eq 0 ]
  [ ! -e "$H/repo/centinela" ]
  [[ "$output" == *"AFFECTED: 'alfa' → 3 fichero(s) dependientes"* ]]
}
