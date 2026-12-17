#!/usr/bin/env bats
# Regresión auditoría aud14-contribute: validación de privacidad exhaustiva
# y confirmación explícita antes de publicar issues.

setup() {
  export REPO_ROOT="${BATS_TEST_DIRNAME}/.."
  SCRIPT="$REPO_ROOT/scripts/contribute.sh"
  FAKE="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$FAKE"
  cat > "$FAKE/gh" <<'GH'
#!/bin/bash
if [ "$1" = "auth" ]; then exit 0; fi
echo "$@" >> "$GH_LOG"
GH
  chmod +x "$FAKE/gh"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  export PATH="$FAKE:$PATH"
  export PM_WORKSPACE_ROOT="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$PM_WORKSPACE_ROOT"
}

@test "validate bloquea URL de Azure DevOps" {
  run bash "$SCRIPT" validate 'ver https://dev.azure.com/empresa/proyecto/_workitems/edit/482'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Azure DevOps"* ]]
}

@test "validate bloquea visualstudio.com y work items" {
  run bash "$SCRIPT" validate 'https://empresa.visualstudio.com/p/_boards'
  [ "$status" -ne 0 ]
}

@test "validate bloquea marcadores de nivel de confidencialidad N3/N4" {
  run bash "$SCRIPT" validate 'perfil: evaluación confidencial N3.'
  [ "$status" -ne 0 ]
}

@test "validate bloquea referencias a projects/ output/ y CLAUDE.local.md" {
  run bash "$SCRIPT" validate 'ver projects/foo/specs/a.md'
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" validate 'copiado de output/20261201-informe.md'
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" validate 'según CLAUDE.local.md'
  [ "$status" -ne 0 ]
}

@test "email corporativo no se oculta por un gmail en el mismo texto" {
  run bash "$SCRIPT" validate 'a@gmail.com y juan@empresa.com'
  [ "$status" -ne 0 ]
}

@test "ruta personal no se oculta por /home/u/claude en el mismo texto" {
  run bash "$SCRIPT" validate '/home/u/claude/x y /home/u/secretos/y'
  [ "$status" -ne 0 ]
}

@test "contenido legítimo pasa" {
  run bash "$SCRIPT" validate 'Propuesta: mejorar el mensaje de error de scripts/contribute.sh'
  [ "$status" -eq 0 ]
}

@test "issue sin --confirm NO publica" {
  run bash "$SCRIPT" issue "Idea: mejora" "cuerpo limpio" "community"
  [ "$status" -ne 0 ]
  [ ! -s "$GH_LOG" ]
}

@test "issue con --confirm publica" {
  run bash "$SCRIPT" issue "Idea: mejora" "cuerpo limpio" "community" --confirm
  [ "$status" -eq 0 ]
  grep -q "issue create" "$GH_LOG"
}

@test "issue con --confirm pero contenido privado NO publica" {
  run bash "$SCRIPT" issue "Bug" "https://dev.azure.com/o/p/_workitems/edit/1" "community" --confirm
  [ "$status" -ne 0 ]
  [ ! -s "$GH_LOG" ]
}

@test "validate bloquea cada ruta excluida por community-protocol" {
  for s in 'ver profiles/users/ana/perfil.md' 'ver decision-log.md' 'ver pm-config.local.md' \
           'ver config.local/secrets' 'cargar .env' 'cargar .env.production' 'token en ruta.pat' 'ver mi.pat ahora'; do
    run bash "$SCRIPT" validate "$s"
    [ "$status" -ne 0 ] || { echo "pasó: $s"; return 1; }
  done
}

@test "validate bloquea connection strings" {
  for s in 'Server=db;Password=x' 'jdbc:mysql://h/db' 'mongodb+srv://u:p@h/db'; do
    run bash "$SCRIPT" validate "$s"
    [ "$status" -ne 0 ] || { echo "pasó: $s"; return 1; }
  done
}

@test "no hay falsos positivos por palabras parecidas" {
  run bash "$SCRIPT" validate 'el environment y un decision log general, profiles públicos'
  [ "$status" -eq 0 ]
}

@test "validate no distingue mayusculas en confidencial ni en rutas excluidas" {
  for s in 'Confidencial: no publicar' 'CONFIDENCIAL' 'ver Decision-Log.md' 'ver PROFILES/USERS/ana' \
           'ver TOKEN.PAT' 'ver Projects/X' 'ver PM-Config.Local.md' 'ver CONFIG.LOCAL/x' 'cargar .ENV'; do
    run bash "$SCRIPT" validate "$s"
    [ "$status" -ne 0 ] || { echo "pasó: $s"; return 1; }
  done
}

@test "mayusculas no provocan falsos positivos" {
  run bash "$SCRIPT" validate 'Environment, Decision Log, Profiles públicos y My-Projects'
  [ "$status" -eq 0 ]
}

@test "issue valida las labels: dominio privado NO publica" {
  run bash "$SCRIPT" issue "Idea: mejora" "cuerpo limpio" "dev.azure.com/org" --confirm
  [ "$status" -ne 0 ]
  [ ! -s "$GH_LOG" ]
}

@test "issue con labels normales publica" {
  run bash "$SCRIPT" issue "Idea: mejora" "cuerpo limpio" "bug,community,from-savia" --confirm
  [ "$status" -eq 0 ]
  grep -q -- "--label bug,community,from-savia" "$GH_LOG"
}

@test "comandos consumidores pasan --confirm a contribute.sh issue" {
  for f in contribute feedback; do
    while IFS= read -r l; do
      [[ "$l" == *"--confirm"* ]] || { echo "sin --confirm en $f.md: $l"; return 1; }
    done < <(grep 'contribute\.sh issue' "$REPO_ROOT/.claude/commands/$f.md")
  done
}

@test "contribute.md (bug) tiene paso de confirmar con el usuario" {
  run awk '/Contribute · Bug/{f=1} f&&/Confirmar con el usuario/{print "ok"; exit}' "$REPO_ROOT/.claude/commands/contribute.md"
  [ "$output" = "ok" ]
}
