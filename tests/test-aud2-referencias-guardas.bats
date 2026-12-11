#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (referencias/whitelist): contenido tras 30 000 caracteres, lista
# vacía de proyectos, JSON malformado, symlink a un vault y fracciones ordinarias.
# Hooks: .claude/hooks/block-gitignored-references.sh y vault-frontmatter-gate.sh.

REFS="$BATS_TEST_DIRNAME/../.claude/hooks/block-gitignored-references.sh"
VAULT="$BATS_TEST_DIRNAME/../.claude/hooks/vault-frontmatter-gate.sh"

setup() {
  export SAVIA_HOOK_PROFILE="standard"
  export SAVIA_WORKSPACE_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d "$BATS_TEST_TMPDIR/repo.XXXX")"
  git init -q "$R"
  export CLAUDE_PROJECT_DIR="$R"
}

json() { jq -cn --arg f "$1" --arg c "$2" '{tool_input:{file_path:$f,content:$c}}'; }

@test "P1-2: referencia privada pasados 30000 caracteres se bloquea" {
  c="$(head -c 30001 /dev/zero | tr '\0' 'a') private-agent-memory/secret/MEMORY.md"
  run bash "$REFS" <<<"$(json "$R/README.md" "$c")"
  [ "$status" -eq 2 ]
}

@test "P1-2: la misma referencia al inicio sigue bloqueada" {
  run bash "$REFS" <<<"$(json "$R/README.md" "private-agent-memory/secret/MEMORY.md")"
  [ "$status" -eq 2 ]
}

@test "P1-3: .gitignore sin líneas !projects/ bloquea referencias a proyectos" {
  printf 'projects/*\n' > "$R/.gitignore"
  run bash "$REFS" <<<"$(json "$R/README.md" "See projects/private-client/notes.md")"
  [ "$status" -eq 2 ]
}

@test "P1-3: sin .gitignore también bloquea referencias a proyectos" {
  run bash "$REFS" <<<"$(json "$R/README.md" "See projects/private-client/notes.md")"
  [ "$status" -eq 2 ]
}

@test "P1-3: proyecto autorizado sigue permitido con whitelist vacía" {
  printf 'projects/*\n' > "$R/.gitignore"
  mkdir -p "$R/.claude"; printf 'private-client\n' > "$R/.claude/.project-authorizations"
  run bash "$REFS" <<<"$(json "$R/README.md" "See projects/private-client/notes.md")"
  [ "$status" -eq 0 ]
}

@test "P2-5: JSON malformado bloquea (referencias)" {
  run bash "$REFS" <<<'{broken'
  [ "$status" -eq 2 ]
}

@test "P2-5: JSON malformado bloquea (vault)" {
  run bash "$VAULT" <<<'{broken'
  [ "$status" -eq 2 ]
}

@test "P2-7: fracción ordinaria 7/100 no es un score" {
  run bash "$REFS" <<<"$(json "$R/docs.md" "The sample had 7/100 requests succeed.")"
  [ "$status" -eq 0 ]
}

@test "P2-7: score 87/100 con contexto sigue bloqueado" {
  run bash "$REFS" <<<"$(json "$R/docs.md" "Overall score 87/100 in the audit")"
  [ "$status" -eq 2 ]
  run bash "$REFS" <<<"$(json "$R/docs.md" "Result (87/100)")"
  [ "$status" -eq 2 ]
}

@test "P1-4: symlink a un vault no saca la nota del alcance" {
  W="$(mktemp -d "$BATS_TEST_TMPDIR/ws.XXXX")"
  mkdir -p "$W/projects/aurora_main/u/vault" "$W/scripts"
  cp "$SAVIA_WORKSPACE_DIR/scripts/vault-validate.py" "$W/scripts/"
  ln -s projects/aurora_main/u/vault "$W/docs-vault-alias"
  export SAVIA_WORKSPACE_DIR="$W" CLAUDE_PROJECT_DIR="$W"
  run bash "$VAULT" <<<"$(json "$W/docs-vault-alias/bad.md" "no frontmatter")"
  [ "$status" -eq 2 ]
}
