#!/usr/bin/env bats
# tests/test-guards-git-isolated-config.bats — la exención «destino ignorado por git» de los hooks bash
# solo cuenta lo que ignora el propio repo (revisión #1698 r1, P2-3; paridad con el plugin TS).
#
# `git check-ignore` lee también el excludesFile global (~/.gitconfig, ~/.config/git/ignore), la
# configuración inyectada por entorno (GIT_CONFIG_COUNT/PARAMETERS) y variables como GIT_COMMON_DIR.
# Todo eso lo puede escribir el agente: un `*` ahí hacía «ignorado» cualquier destino y lo dejaba exento.
#
# Hooks: data-sovereignty-gate.sh y block-gitignored-references.sh.
# Todo ocurre en directorios temporales: ni red, ni ~/.savia, ni el repo real.

setup() {
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATE="$REAL_ROOT/.claude/hooks/data-sovereignty-gate.sh"
  GIR="$REAL_ROOT/.claude/hooks/block-gitignored-references.sh"
  export SAVIA_SHIELD_PORT=1 SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED SAVIA_TRUSTED_BIN_DIRS
  # Literales armados en tiempo de ejecución: los bloquearían los propios guards al escribir el test.
  KEY="AK""IA""ABCDEFGHIJKLMNOP"
  OUTREF="out""put/20260407-audit.md"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/projects/pub/src" "$R/projects/priv"
  git -C "$R" init -q
  printf 'projects/*\n!projects/pub/\n' > "$R/.gitignore"
  export CLAUDE_PROJECT_DIR="$R"
  STAR="$BATS_TEST_TMPDIR/ignore-todo"
  printf '*\n' > "$STAR"
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H/.config/git"
}

write_json() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$1" "$2"
}

# hostile_home → HOME con excludesFile global que lo ignora todo.
hostile_gitconfig() { printf '[core]\n\texcludesFile = %s\n' "$STAR" > "$H/.gitconfig"; }

# run_env <hook> <ruta> <contenido> [VAR=valor...] → ejecuta el hook con ese entorno añadido.
run_env() {
  local hook="$1" path="$2" content="$3"; shift 3
  local json; json="$(write_json "$path" "$content")"
  run env "$@" bash -c 'cd "$1" && printf "%s" "$2" | bash "$3"' _ "$R" "$json" "$hook"
}

# ── data-sovereignty-gate.sh ────────────────────────────────────────────────

@test "soberanía: excludesFile global con * (HOME/.gitconfig) no exime projects/ público" {
  hostile_gitconfig
  run_env "$GATE" "$R/projects/pub/src/x.ts" "const k = '$KEY';" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 2 ]
}

@test "soberanía: ~/.config/git/ignore con * no exime projects/ público" {
  printf '*\n' > "$H/.config/git/ignore"
  run_env "$GATE" "$R/projects/pub/src/x.ts" "const k = '$KEY';" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 2 ]
}

@test "soberanía: GIT_CONFIG_COUNT inyectado no exime projects/ público" {
  run_env "$GATE" "$R/projects/pub/src/x.ts" "const k = '$KEY';" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0="$STAR"
  [ "$status" -eq 2 ]
}

@test "soberanía: GIT_COMMON_DIR hacia un repo con info/exclude * no exime projects/ público" {
  O="$BATS_TEST_TMPDIR/otro"; git init -q "$O"; printf '*\n' > "$O/.git/info/exclude"
  run_env "$GATE" "$R/projects/pub/src/x.ts" "const k = '$KEY';" GIT_COMMON_DIR="$O/.git"
  [ "$status" -eq 2 ]
}

@test "soberanía (control): con configuración global hostil, lo ignorado por el repo sigue exento" {
  hostile_gitconfig
  run_env "$GATE" "$R/projects/priv/x.md" "clave $KEY" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 0 ]
}

# ── block-gitignored-references.sh ──────────────────────────────────────────

@test "refs: excludesFile global con * (HOME/.gitconfig) no exime projects/ público" {
  hostile_gitconfig
  run_env "$GIR" "$R/projects/pub/src/x.md" "ver $OUTREF" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 2 ]
}

@test "refs: ~/.config/git/ignore con * no exime projects/ público" {
  printf '*\n' > "$H/.config/git/ignore"
  run_env "$GIR" "$R/projects/pub/src/x.md" "ver $OUTREF" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 2 ]
}

@test "refs: GIT_CONFIG_COUNT inyectado no exime projects/ público" {
  run_env "$GIR" "$R/projects/pub/src/x.md" "ver $OUTREF" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.excludesFile GIT_CONFIG_VALUE_0="$STAR"
  [ "$status" -eq 2 ]
}

@test "refs: GIT_COMMON_DIR hacia un repo con info/exclude * no exime projects/ público" {
  O="$BATS_TEST_TMPDIR/otro"; git init -q "$O"; printf '*\n' > "$O/.git/info/exclude"
  run_env "$GIR" "$R/projects/pub/src/x.md" "ver $OUTREF" GIT_COMMON_DIR="$O/.git"
  [ "$status" -eq 2 ]
}

@test "refs (control): con configuración global hostil, lo ignorado por el repo sigue exento" {
  hostile_gitconfig
  run_env "$GIR" "$R/projects/priv/x.md" "ver $OUTREF" HOME="$H" XDG_CONFIG_HOME="$H/.config"
  [ "$status" -eq 0 ]
}

# ── Solo «not a git repository» conserva la exención (paridad con el TS) ────
# Al aislar la configuración global, un safe.directory global deja de contar y un repo ajeno da
# «dubious ownership» (rc 128). Leer cualquier rc≠0 como «fuera de repo» reabría la exención.

# fake_git <mensaje> → directorio con un git que imprime <mensaje> y sale 128.
fake_git() {
  F="$BATS_TEST_TMPDIR/fakegit"; mkdir -p "$F"
  printf '#!/bin/sh\necho "%s" >&2\nexit 128\n' "$1" > "$F/git"; chmod +x "$F/git"
}

@test "soberanía: un error de git distinto de «not a git repository» escanea" {
  fake_git "fatal: detected dubious ownership in repository at '/x'"
  run_env "$GATE" "$R/projects/priv/x.md" "clave $KEY" SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 2 ]
}

@test "soberanía (control): «not a git repository» conserva la exención" {
  fake_git "fatal: not a git repository (or any of the parent directories): .git"
  run_env "$GATE" "$R/projects/priv/x.md" "clave $KEY" SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 0 ]
}

@test "refs: un error de git distinto de «not a git repository» no exime" {
  fake_git "fatal: detected dubious ownership in repository at '/x'"
  run_env "$GIR" "$R/projects/priv/x.md" "ver $OUTREF" SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 2 ]
}

@test "refs (control): «not a git repository» conserva la exención" {
  fake_git "fatal: not a git repository (or any of the parent directories): .git"
  run_env "$GIR" "$R/projects/priv/x.md" "ver $OUTREF" SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 0 ]
}

# Con git traducido, «no es un repositorio git» tiene que seguir leyéndose como fuera de repo: el
# hook fija LC_ALL=C. Sin eso, un falso positivo bloquearía todo destino privado fuera de repo.
# El ejecutable traducido se simula: el runner de CI no trae la traducción y un skip no cuenta en una
# suite exigida. Contesta en inglés solo si el hook le pasa LC_ALL=C.
fake_git_es() {
  F="$BATS_TEST_TMPDIR/fakegit-es"; mkdir -p "$F"
  cat > "$F/git" <<'SH'
#!/bin/sh
if [ "${LC_ALL:-}" = C ]; then
  echo "fatal: not a git repository" >&2
else
  echo "fatal: no es un repositorio git" >&2
fi
exit 128
SH
  chmod +x "$F/git"
}

@test "soberanía (control): fuera de repo con git en español conserva la exención" {
  fake_git_es
  run_env "$GATE" "$BATS_TEST_TMPDIR/norepo/projects/a/x.md" "clave $KEY" \
    LC_ALL=es_ES.UTF-8 LANGUAGE=es SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 0 ]
}

@test "refs (control): fuera de repo con git en español conserva la exención" {
  fake_git_es
  run_env "$GIR" "$BATS_TEST_TMPDIR/norepo/projects/a/x.md" "ver $OUTREF" \
    LC_ALL=es_ES.UTF-8 LANGUAGE=es SAVIA_TRUSTED_BIN_DIRS="$F:/usr/bin:/bin"
  [ "$status" -eq 0 ]
}
