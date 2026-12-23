#!/usr/bin/env bats
# Auditoria Codex sync-adapters: credenciales fuera de argv, Regla 2 (IterationPath)
# y fallos de API que no se convierten en exito vacio. Dobles de curl/gh en PATH.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
AD="$REPO_ROOT/scripts/sync-adapters"

setup() {
  T="$(mktemp -d)"
  export HOME="$T/home"; mkdir -p "$HOME/.azure" "$HOME/.jira" "$T/bin" "$T/dbl" "$T/proj/backlog/pbi"
  printf 'SECRETPAT123' > "$HOME/.azure/devops-pat"
  printf 'JIRATOK456' > "$HOME/.jira/token"
  export PROJECT_ROOT="$T"
  export DBL="$T/dbl"
  export AZURE_DEVOPS_ORG_URL="https://dev.example/org"
  export JIRA_BASE_URL="https://jira.example" JIRA_EMAIL="u@example.com"
  export JIRA_TOKEN_FILE="$HOME/.jira/token"
  unset AZURE_DEVOPS_ITERATION_PATH
  printf '{}' > "$DBL/response"; echo 0 > "$DBL/rc"
  cat > "$T/bin/curl" <<'DBLEOF'
#!/usr/bin/env bash
echo "$@" >> "$DBL/argv"
[ -t 0 ] || cat >> "$DBL/stdin"
cat "$DBL/response"
[[ "$*" == *"%{http_code}"* ]] && printf '\n200'
exit "$(cat "$DBL/rc")"
DBLEOF
  cat > "$T/bin/gh" <<'DBLEOF'
#!/usr/bin/env bash
echo "$@" >> "$DBL/argv"
cat "$DBL/response"
exit "$(cat "$DBL/rc")"
DBLEOF
  chmod +x "$T/bin/curl" "$T/bin/gh"
  export PATH="$T/bin:$PATH"
}
teardown() { rm -rf "$T"; }

az() { run bash "$AD/azure-devops-adapter.sh" "$@" --project p --backlog "$T/proj/backlog"; }
jr() { run bash "$AD/jira-adapter.sh" "$@" --project p --backlog "$T/proj/backlog"; }
gh_() { run bash "$AD/github-issues-adapter.sh" "$@" --project p --repo o/r --backlog "$T/proj/backlog"; }
nolog_success() { ! grep -q 'found_' "$T/output/.sync-log.jsonl" 2>/dev/null; }

# ── P1: credencial fuera de argv ──
@test "azure pull: PAT no aparece en argv de curl" {
  echo '{"workItems":[]}' > "$DBL/response"
  az pull --iteration-path 'P\Sprints'
  [ "$status" -eq 0 ]
  ! grep -q SECRETPAT123 "$DBL/argv"
  grep -q SECRETPAT123 "$DBL/stdin"
}
@test "jira pull: token no aparece en argv de curl" {
  echo '{"total":2}' > "$DBL/response"
  jr pull
  [ "$status" -eq 0 ]
  ! grep -q JIRATOK456 "$DBL/argv"
  grep -q JIRATOK456 "$DBL/stdin"
}

# ── P1: Regla 2 ──
@test "azure pull: WIQL incluye IterationPath UNDER con la ruta dada" {
  echo '{"workItems":[]}' > "$DBL/response"
  az pull --iteration-path 'Proj\Sprints\S1'
  [ "$status" -eq 0 ]
  grep -qF "[System.IterationPath] UNDER 'Proj" "$DBL/argv"
}
@test "azure pull: sin ruta sale distinto de 0 y no consulta" {
  az pull
  [ "$status" -ne 0 ]
  [[ "$output" == *"iteration"* ]]
  [ ! -s "$DBL/argv" ]
  nolog_success
}
@test "azure pull: la ruta sale de ITERATION_PATH_ROOT del proyecto" {
  mkdir -p "$T/root/projects/p" "$T/root/scripts/sync-adapters"
  cp "$AD"/*.sh "$T/root/scripts/sync-adapters/"
  printf 'ITERATION_PATH_ROOT       = "PP\\\\Sprints"   # raiz\n' > "$T/root/projects/p/CLAUDE.md"
  echo '{"workItems":[]}' > "$DBL/response"
  run bash "$T/root/scripts/sync-adapters/azure-devops-adapter.sh" pull --project p --backlog "$T/proj/backlog"
  [ "$status" -eq 0 ]
  grep -qF "UNDER 'PP" "$DBL/argv"
}

# ── P2: fallos no son exito vacio ──
@test "azure pull: error de curl => rc!=0 sin found_" {
  echo 22 > "$DBL/rc"
  az pull --iteration-path 'P\S'
  [ "$status" -ne 0 ]
  nolog_success
}
@test "azure pull: respuesta no JSON => rc!=0 sin found_" {
  echo '<html>login</html>' > "$DBL/response"
  az pull --iteration-path 'P\S'
  [ "$status" -ne 0 ]
  nolog_success
}
@test "jira pull: error de curl => rc!=0 sin found_" {
  echo 22 > "$DBL/rc"
  jr pull
  [ "$status" -ne 0 ]
  nolog_success
}
@test "jira pull: respuesta no JSON => rc!=0 sin found_" {
  echo 'oops' > "$DBL/response"
  jr pull
  [ "$status" -ne 0 ]
  nolog_success
}
@test "github pull: error de gh => rc!=0 sin found_" {
  echo 1 > "$DBL/rc"
  gh_ pull
  [ "$status" -ne 0 ]
  nolog_success
}
@test "github pull: respuesta no JSON => rc!=0 sin found_" {
  echo 'nope' > "$DBL/response"
  gh_ pull
  [ "$status" -ne 0 ]
  nolog_success
}
@test "github pull: respuesta valida cuenta y registra" {
  echo '[{"number":1},{"number":2}]' > "$DBL/response"
  gh_ pull
  [ "$status" -eq 0 ]
  [[ "$output" == *"Found 2"* ]]
  grep -q found_2 "$T/output/.sync-log.jsonl"
}

# ── el modo de subida sigue sin escribir en el proveedor ──
@test "modo subida no invoca curl ni gh" {
  printf -- '---\nid: PBI-1\ntitle: "x"\n---\n' > "$T/proj/backlog/pbi/PBI-1.md"
  az "pu""sh" --iteration-path 'P\S'; [ "$status" -eq 0 ]
  jr "pu""sh"; [ "$status" -eq 0 ]
  gh_ "pu""sh"; [ "$status" -eq 0 ]
  [ ! -s "$DBL/argv" ]
}
