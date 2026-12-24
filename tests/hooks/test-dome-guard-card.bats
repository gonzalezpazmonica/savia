#!/usr/bin/env bats
# SE-459 S3 (AC5): el «ask» del guard de cúpulas es una tarjeta corta (efecto, dónde, reversible), idéntica en
# el hook bash (dome-guard.sh) y en la regla de savia-gates (lib/dome-guard.ts).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/dome-guard.sh"
  CLI="$REPO_ROOT/scripts/opencode-plugin/savia-gates/__tests__/dome-guard-cli.ts"
  TS_RUNTIME=""
  if command -v bun >/dev/null 2>&1; then TS_RUNTIME="bun"
  elif command -v node >/dev/null 2>&1 && node --experimental-strip-types -e '' >/dev/null 2>&1; then
    TS_RUNTIME="node --experimental-strip-types"
  fi
  WS="$(mktemp -d "${BATS_TEST_TMPDIR}/ws.XXXXXX")"
  WS="$(cd "$WS" && pwd -P)"
  mkdir -p "$WS/vaults/gallinero" "$WS/projects/savia-vaults" "$WS/src"
  printf '{"version":1,"domes":{"gallinero":{"path":"%s/vaults/gallinero","confidentiality":"N2"}}}' "$WS" \
    > "$WS/projects/savia-vaults/savia-vaults.domes.json"
  export SAVIA_DOME_READ_DIR="$WS/marks" SAVIA_DOME_GRANTS_DIR="$WS/grants"
  unset SAVIA_SPACE_DOMES_FILE SAVIA_DOME_GUARD SAVIA_GATES_PIN
}

# payload TOOL INPUT_JSON [CLOUD]
payload() {
  jq -cn --arg t "$1" --argjson i "$2" --arg cwd "$WS" --argjson cloud "${3:-false}" \
    '{hook_event_name:"PreToolUse",tool_name:$t,tool_input:$i,session_id:"s1",cwd:$cwd,dome_context:{cloud:$cloud}}'
}

bash_reason() {
  printf '%s' "$1" | CLAUDE_PROJECT_DIR="$WS" bash "$HOOK" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' \
    | sed '1s/^Guard de cúpulas: //'
}

ts_reason() {
  [[ -n "$TS_RUNTIME" ]] || { [[ "${SAVIA_REQUIRE_TS:-}" != "1" ]] && skip "sin runtime TypeScript"; return 1; }
  printf '%s' "$1" | $TS_RUNTIME "$CLI" --root "$WS" | jq -r '.reason'
}

card_lines() { printf '%s\n' "$1" | tail -n +2; }

max_width() { card_lines "$1" | python3 -c 'import sys; print(max(len(l.rstrip("\n")) for l in sys.stdin))'; }

@test "AC5: a write into a dome gives the same effect, place and reversibility in both frontends" {
  p="$(payload Write "$(jq -cn --arg f "$WS/vaults/gallinero/a.md" '{file_path:$f,content:"x"}')")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Guardar como nota"* ]]
  [[ "$(card_lines "$b" | cut -d: -f1 | tr '\n' ' ')" == "Efecto Dónde Reversible " ]]
  [[ "$b" == *"Efecto: escribe en una cúpula sin pasar por una propuesta"* ]]
  [[ "$b" == *"vaults/gallinero/a.md"* ]]
  [[ "$(max_width "$b")" -le 70 ]]
  t="$(ts_reason "$p")"
  [[ "$b" == "$t" ]]
}

@test "AC5: a cloud read of an unattached dome says it cannot be taken back" {
  p="$(payload Read "$(jq -cn --arg f "$WS/vaults/gallinero/a.md" '{file_path:$f}')" true)"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Efecto: el contenido de la cúpula sale al proveedor de nube"* ]]
  [[ "$b" == *"Reversible: no; lo enviado no se recupera"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "AC5: a registry change and an unreadable command get their own card, equal in both" {
  p="$(payload Write "$(jq -cn --arg f "$WS/projects/savia-vaults/savia-vaults.domes.json" '{file_path:$f,content:"x"}')")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Efecto: cambia qué cúpulas protege este guard"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
  p="$(payload Bash '{"command":"cat '\''vaults/gallinero/a.md"}')"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Efecto: no se sabe; puede leer o escribir una cúpula"* ]]
  [[ "$b" == *"Dónde: la orden de esta llamada"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "negative: a path with line breaks or bidi controls cannot forge card lines" {
  evil="$WS/vaults/gallinero/a"$'\n'"Reversible: sí"$'\u202e'".md"
  p="$(payload Write "$(jq -cn --arg f "$evil" '{file_path:$f,content:"x"}')")"
  b="$(bash_reason "$p")"
  [[ "$(card_lines "$b" | grep -c '^Reversible:')" -eq 1 ]]
  [[ "$(card_lines "$b" | wc -l)" -eq 3 ]]
  [[ "$b" != *$'\u202e'* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "negative: a long path is cut from the left and every card line stays within 70 characters" {
  long="$WS/vaults/gallinero/$(printf 'ñ𝒳%.0s' {1..60})/fin.md"
  p="$(payload Write "$(jq -cn --arg f "$long" '{file_path:$f,content:"x"}')")"
  b="$(bash_reason "$p")"
  [[ "$(max_width "$b")" -le 70 ]]
  [[ "$b" == *"Dónde: …"*"/fin.md"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "negative: a deny carries no card and a call outside any dome says nothing" {
  sed -i 's/"N2"/"N3"/' "$WS/projects/savia-vaults/savia-vaults.domes.json"
  p="$(payload Read "$(jq -cn --arg f "$WS/vaults/gallinero/a.md" '{file_path:$f}')" true)"
  b="$(bash_reason "$p")"
  [[ -n "$b" && "$b" != *"Efecto:"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
  p="$(payload Write "$(jq -cn --arg f "$WS/src/a.txt" '{file_path:$f,content:"x"}')")"
  [[ -z "$(bash_reason "$p")" ]]
}

@test "the bash fallback ask without python3 is also a card" {
  mkdir -p "$WS/bin"
  for c in bash cat dirname grep mktemp rm timeout; do ln -s "$(command -v "$c")" "$WS/bin/$c"; done
  out="$(printf '%s' '{}' | env PATH="$WS/bin" CLAUDE_PROJECT_DIR="$WS" "$WS/bin/bash" "$HOOK")"
  r="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
  [[ "$r" == *"python3 no disponible"* ]]
  [[ "$r" == *$'\nEfecto: no se sabe; puede leer o escribir una cúpula'* ]]
  [[ "$r" == *$'\nReversible: no se sabe; trátalo como no reversible'* ]]
}

bash_payload() { payload Bash "$(jq -cn --arg c "$1" '{command:$c}')"; }

@test "P1: a shell command on the registry or the grant is never declared reversible" {
  reg="$WS/projects/savia-vaults"
  for c in "rm -rf $WS/projects" "rm -rf $reg" "rm -rf scripts/dome-grant.sh $WS/src" \
    "rm $WS/grants/gallinero.json" "sed -i s/a/b/ scripts/dome-grant.sh"; do
    p="$(bash_payload "$c")"
    b="$(bash_reason "$p")"
    echo "$c => $b"
    [[ "$b" == *"Reversible: no se sabe; trátalo como no reversible"* ]]
    [[ "$b" == *"Efecto: toca "*"; puede tocar más"* ]]
    [[ "$b" != *"abre hoy"* && "$b" != *"cambia qué cúpulas"* ]]
    [[ "$(max_width "$b")" -le 70 ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
  done
}

@test "P1: only a direct Write or Edit on the registry or the grant says it can be undone" {
  for t in Write Edit; do
    p="$(payload "$t" "$(jq -cn --arg f "$WS/projects/savia-vaults/savia-vaults.domes.json" '{file_path:$f,content:"x"}')")"
    b="$(bash_reason "$p")"
    [[ "$b" == *"Reversible: sí, si vuelves a dejar el registro como estaba"* ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
    p="$(payload "$t" "$(jq -cn --arg f "$WS/grants/gallinero.json" '{file_path:$f,content:"x"}')")"
    b="$(bash_reason "$p")"
    [[ "$b" == *"Reversible: sí, retirando la concesión"* ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
  done
  patch="*** Begin Patch"$'\n'"*** Delete File: $WS/projects/savia-vaults/savia-vaults.domes.json"$'\n'"*** End Patch"
  p="$(payload apply_patch "$(jq -cn --arg x "$patch" '{patchText:$x}')")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Reversible: no se sabe; trátalo como no reversible"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "P2-1: a copy out of a dome is not described as a plain write into it" {
  p="$(bash_payload "cp $WS/vaults/gallinero/a.md $WS/src/b.md")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Efecto: puede escribir, borrar o sacar contenido de una cúpula"* ]]
  [[ "$b" == *"Reversible: no se sabe; trátalo como no reversible"* ]]
  [[ "$(max_width "$b")" -le 70 ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "P2-2: with more than one path the card does not pick one" {
  other="$WS/src/a.txt"
  dome="$WS/vaults/gallinero"
  for c in "Write $(jq -cn --arg f "$other" --arg p "$dome/a.md" '{file_path:$f,path:$p,content:"x"}')" \
    "Grep $(jq -cn --arg f "$other" --arg p "$dome" '{file_path:$f,path:$p,pattern:"x"}')"; do
    p="$(payload "${c%% *}" "${c#* }" true)"
    b="$(bash_reason "$p")"
    [[ "$b" == *"Dónde: la orden de esta llamada; no se puede precisar la ruta"* ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
  done
  p="$(payload Bash "$(jq -cn --arg c "cp $dome/a.md $other" --arg p "$other" '{command:$c,path:$p}')")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Dónde: la orden de esta llamada"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
  # Un parche junto a una clave de ruta son dos rutas.
  patch="*** Begin Patch"$'\n'"*** Delete File: $dome/a.md"$'\n'"*** End Patch"
  p="$(payload apply_patch "$(jq -cn --arg f "$other" --arg x "$patch" '{file_path:$f,patchText:$x}')")"
  b="$(bash_reason "$p")"
  [[ "$b" == *"Dónde: la orden de esta llamada"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
  # La misma ruta repetida en dos claves sigue siendo una.
  p="$(payload Write "$(jq -cn --arg f "$dome/a.md" '{file_path:$f,filePath:$f,content:"x"}')")"
  [[ "$(bash_reason "$p")" == *"Dónde: "*"vaults/gallinero/a.md"* ]]
}

# El «Dónde» solo puede salir de una herramienta cuyas claves de ruta conoce el guard.
@test "P2-2: a tool the guard does not know, or no tool at all, gets no place" {
  dome="$WS/vaults/gallinero"
  for c in "mcp__fs__move_file $(jq -cn --arg f "$WS/src/a" --arg d "$dome/a" '{path:$f,destination:$d}')" \
    " $(jq -cn --arg c "rm -rf $dome" --arg f "$WS/src/a" '{command:$c,file_path:$f}')"; do
    p="$(payload "${c%% *}" "${c#* }")"
    b="$(bash_reason "$p")"
    echo "$b"
    [[ "$b" == *"Dónde: la orden de esta llamada; no se puede precisar la ruta"* ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
  done
}

@test "P2-3: a code point one engine does not know yet is kept by both, controls are not" {
  # U+088F y U+1FAEA: sin asignar en Unicode 16, asignados en 17; U+0378 sigue sin asignar en los dos.
  # U+E000 (privado) y U+200B (formato) se tapan.
  odd="$WS/vaults/gallinero/a"$'\u088f\U0001faea\u0378\ue000\u200b'".md"
  p="$(payload Write "$(jq -cn --arg f "$odd" '{file_path:$f,content:"x"}')")"
  b="$(bash_reason "$p")"
  echo "$b"
  [[ "$b" == *"vaults/gallinero/a"$'\u088f\U0001faea\u0378'"??.md"* ]]
  [[ "$b" == "$(ts_reason "$p")" ]]
}

@test "P2-4: a direct write naming two paths is not declared reversible" {
  reg="$WS/projects/savia-vaults/savia-vaults.domes.json"
  patch="*** Begin Patch"$'\n'"*** Delete File: $WS/src/a"$'\n'"*** End Patch"
  for i in "$(jq -cn --arg f "$reg" --arg p "$WS/src/x" '{file_path:$f,path:$p,content:"x"}')" \
    "$(jq -cn --arg f "$WS/grants/gallinero.json" --arg p "$WS/src/x" '{file_path:$f,path:$p,content:"x"}')" \
    "$(jq -cn --arg f "$reg" --arg x "$patch" '{file_path:$f,patchText:$x}')"; do
    p="$(payload Write "$i")"
    b="$(bash_reason "$p")"
    echo "$b"
    [[ "$b" == *"Reversible: no se sabe; trátalo como no reversible"* ]]
    [[ "$b" == *"; puede tocar más"* ]]
    [[ "$b" == "$(ts_reason "$p")" ]]
  done
}

# Los resultados «sobre una copia con el cambio» solo valen si se sabe qué cambio y sobre qué base.
@test "the evidence identifies the tested change by base commit and patch sha256" {
  doc="$REPO_ROOT/docs/evidence/SE-459-S3-tarjeta-dome-guard.md"
  grep -qE 'Base: `[0-9a-f]{40}`' "$doc"
  grep -qE 'sha256 del parche: `[0-9a-f]{64}`' "$doc"
}

# Mientras la evidencia no está en main (la rama que la escribe), lo que afirma tiene que ser cierto aquí.
# Fusionada, es un registro fechado y el código puede seguir cambiando.
@test "P1-1: while unmerged, the evidence names the objects and patch of the code in this branch" {
  cd "$REPO_ROOT"
  doc="docs/evidence/SE-459-S3-tarjeta-dome-guard.md"
  fork="$(git merge-base HEAD origin/main)" || skip "sin origin/main"
  git cat-file -e "$fork:$doc" 2>/dev/null && skip "la evidencia ya está en main"
  files=()
  while read -r name after; do
    f="$(git ls-files "*/$name" | grep -E '^(\.claude/hooks|scripts/opencode-plugin)/' | head -1)"
    files+=("$f")
    have="$(git hash-object "$f")"
    echo "$f: evidencia $after, rama ${have:0:9}"
    [[ "$have" == "$after"* ]]
  done < <(sed -nE 's/^\| `([^`]+)` \| `[0-9a-f]+\.\.([0-9a-f]+)` \|$/\1 \2/p' "$doc" | sed -E 's#^.*/##')
  [[ "${#files[@]}" -eq 5 ]]
  base="$(sed -nE 's/^Base: `([0-9a-f]{40})`.*/\1/p' "$doc")"
  want="$(grep -oE 'sha256 del parche: `[0-9a-f]{64}`' "$doc" | grep -oE '[0-9a-f]{64}')"
  [[ "$(git diff --no-color --no-ext-diff --full-index "$base" -- "${files[@]}" | sha256sum | cut -d' ' -f1)" == "$want" ]]
}
