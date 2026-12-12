#!/usr/bin/env bats
# tests/bats/test-block-pat-file-write-aud2.bats
# Auditoría externa 2026-12-11: el guard PAT debe mirar el CONTENIDO de la
# escritura y fallar cerrado cuando no hay ruta evaluable. Valores de ejemplo
# construidos en tiempo de ejecución (sin credenciales reales).

SCRIPT="$BATS_TEST_DIRNAME/../../.claude/hooks/block-pat-file-write.sh"

setup() {
  # Las rutas del hook son relativas a la raiz del repo: no depender del cwd.
  cd "$BATS_TEST_DIRNAME/../.." || return 1
  export CLAUDE_PROJECT_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export SAVIA_HOOK_PROFILE="standard"
  unset SAVIA_PAT_BLOCK
}

_fake_azure_pat() { printf 'abcdefghij%.0s' 1 2 3 4 5 6 | cut -c1-52 | tr 'hij' '234'; }
_fake_ghp()       { printf 'ghp_%s' "$(printf 'a1B2%.0s' 1 2 3 4 5 6 7 8 9)"; }

@test "AUD: PAT de Azure DevOps (52 chars base32) en fichero ordinario → bloquea" {
  pat="$(_fake_azure_pat)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"notes.txt\",\"content\":\"pat=%s\"}}" "$1" | bash "$2"' _ "$pat" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: token ghp_ en new_string de un Edit ordinario → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"src/app.py\",\"new_string\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: cabecera de clave privada PEM en el contenido → bloquea" {
  hdr="-----BEGIN RSA PRI""VATE KEY-----"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"k.txt\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$hdr" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: JSON truncado con file_path sensible → bloquea (fail-closed)" {
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"scripts/devops-pat\"" | bash "$1"' _ "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: contenido sin ruta evaluable → bloquea (fail-closed)" {
  run bash -c 'printf "{\"tool_input\":{\"content\":\"hola\"}}" | bash "$1"' _ "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: sin jq en el PATH sigue detectando la ruta sensible" {
  run bash -c 'D=$(mktemp -d); for b in bash cat timeout python3 git dirname basename tr printf env head sed grep cut; do p=$(command -v $b) && ln -s "$p" "$D/$b"; done; echo "{\"tool_input\":{\"file_path\":\"scripts/devops-pat\"}}" | PATH="$D" "$D/bash" "$1"' _ "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD: texto normal en un fichero ordinario sigue permitido" {
  run bash -c 'echo "{\"tool_input\":{\"file_path\":\"notes.txt\",\"content\":\"nota sobre compat y patched, abc123\"}}" | bash "$1"' _ "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "AUD: ficheros bajo tests/ con valores de ejemplo siguen permitidos" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"tests/fixtures/x.txt\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "AUD: master switch off sigue desactivando el guard" {
  tok="$(_fake_ghp)"
  export SAVIA_PAT_BLOCK=off
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"a.txt\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 0 ]
}

# ── Revisión r1: el escaneo de contenido no hereda excepciones de nombre ─────

@test "AUD-R1: token en docs/ (versionado y publico) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"docs/guia.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R1: token en src/latest-notes.txt (subcadena test-) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"src/latest-notes.txt\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R1: token en scripts/contest-x.md (versionado, subcadena test-) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"scripts/contest-x.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

# ── Revisión r2: huecos de contenido en rutas versionadas de docs/ ───────────

@test "AUD-R2: token en docs/secrets/x.md (git no lo ignora) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"docs/secrets/x.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R2: token en docs/tests/x.md (solo exime el tests/ de la raiz) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"docs/tests/x.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R2: ruta absoluta docs/tests/x.md bloquea y tests/x.txt de la raiz sigue permitido" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"%s/docs/tests/x.md\",\"content\":\"%s\"}}" "$3" "$1" | bash "$2"' _ "$tok" "$SCRIPT" "$CLAUDE_PROJECT_DIR"
  [ "$status" -eq 2 ]
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"%s/tests/fixtures/x.txt\",\"content\":\"%s\"}}" "$3" "$1" | bash "$2"' _ "$tok" "$SCRIPT" "$CLAUDE_PROJECT_DIR"
  [ "$status" -eq 0 ]
}

# ── Revisión r3: la exención de tests/ no se esquiva con ../ ni con mayúsculas ─

@test "AUD-R3: tests/../docs/guia.md (relativa) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"tests/../docs/guia.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R3: <raiz>/tests/../docs/guia.md (absoluta) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"%s/tests/../docs/guia.md\",\"content\":\"%s\"}}" "$3" "$1" | bash "$2"' _ "$tok" "$SCRIPT" "$CLAUDE_PROJECT_DIR"
  [ "$status" -eq 2 ]
}

@test "AUD-R3: tests/a/../fixtures/x.txt sigue dentro de tests/ → permitido" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"tests/a/../fixtures/x.txt\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "AUD-R3: TESTS/x.md (otro directorio en Linux) → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"TESTS/x.md\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 2 ]
}

@test "AUD-R3: ../ que sale de la raiz hacia tests/ ajeno no exime → bloquea" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"%s/../tests/x.md\",\"content\":\"%s\"}}" "$3" "$1" | bash "$2"' _ "$tok" "$SCRIPT" "$CLAUDE_PROJECT_DIR"
  [ "$status" -eq 2 ]
}

@test "AUD-R1: ficheros .bats con valores de ejemplo siguen permitidos" {
  tok="$(_fake_ghp)"
  run bash -c 'printf "{\"tool_input\":{\"file_path\":\"scripts/x.bats\",\"content\":\"%s\"}}" "$1" | bash "$2"' _ "$tok" "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "AUD-R1: docs/ sin credenciales sigue permitido" {
  run bash -c 'echo "{\"tool_input\":{\"file_path\":\"docs/guia.md\",\"content\":\"texto normal\"}}" | bash "$1"' _ "$SCRIPT"
  [ "$status" -eq 0 ]
}
