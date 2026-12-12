#!/usr/bin/env bats
# Las suites que la propia PR añade o modifica entran en la CI de la PR.
# Hallazgo medido 2026-12-04: en 29 de las 30 últimas PR fusionadas, la CI no ejecutó la suite que la PR tocaba.
# Cubre scripts/ci-changed-suites.sh, scripts/ci-select-bats.sh (autoselección dentro de tests/bats/) y
# scripts/ci-run-suites.sh (un skip de una suite exigida cuenta como fallo).

setup() {
  REPO_SRC="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FIX="$(mktemp -d "${BATS_TMPDIR:-/tmp}/selprop.XXXXXX")"
  cd "$FIX"
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name t
  git config commit.gpgsign false
  mkdir -p scripts tests/bats tests/python tests/hooks docs
  cp "$REPO_SRC/scripts/ci-select-bats.sh" scripts/
  cp "$REPO_SRC/scripts/ci-changed-suites.sh" scripts/ 2>/dev/null || true
  cp "$REPO_SRC/scripts/ci-run-suites.sh" scripts/ 2>/dev/null || true
  printf '%s\n' '{"total_tests": 10, "core_tests": ["core.bats"], "mappings": {}, "dir_rules": {}}' > tests/bats/.deps.json
  printf '#!/usr/bin/env bats\n@test "core" { true; }\n' > tests/bats/core.bats
  printf '#!/usr/bin/env bats\n@test "viejo" { true; }\n' > tests/bats/viejo.bats
  printf '#!/usr/bin/env bats\n@test "raiz" { true; }\n' > tests/test-raiz.bats
  printf 'x = 1\n' > tests/python/helper.py
  echo hola > docs/a.md
  git add -A
  git commit -q -m base
  git checkout -q -b feat
}

teardown() {
  cd /
  rm -rf "$FIX"
}

commit_all() { git add -A; git commit -q -m cambio; }

@test "una suite modificada de tests/bats/ se autoselecciona" {
  echo '# cambio' >> tests/bats/viejo.bats
  commit_all
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 0 ]
  [[ " $output " == *" viejo.bats "* ]]
  [[ " $output " == *" core.bats "* ]]
}

@test "una suite nueva de tests/bats/ se autoselecciona" {
  printf '#!/usr/bin/env bats\n@test "n" { true; }\n' > tests/bats/nueva.bats
  commit_all
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 0 ]
  [[ " $output " == *" nueva.bats "* ]]
}

@test "una suite modificada en tests/*.bats entra en la lista de suites propias" {
  echo '# cambio' >> tests/test-raiz.bats
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "tests/test-raiz.bats" ]
}

@test "una suite en una subcarpeta de tests/ entra en la lista" {
  printf '#!/usr/bin/env bats\n@test "h" { true; }\n' > tests/hooks/test-h.bats
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "tests/hooks/test-h.bats" ]
}

@test "un tests/python/test_*.py modificado entra en la lista" {
  printf 'import unittest\n' > tests/python/test_a.py
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "tests/python/test_a.py" ]
}

@test "un .py de tests/python/ que no es una suite no entra" {
  echo 'x = 2' > tests/python/helper.py
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "una PR solo de docs no añade nada" {
  echo mas >> docs/a.md
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "core.bats" ]
}

@test "una suite borrada no falla ni aparece" {
  git rm -q tests/bats/viejo.bats tests/test-raiz.bats
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "core.bats" ]
}

@test "--outside-bats deja fuera las suites de tests/bats/ que ya elige el selector" {
  echo '# c' >> tests/bats/viejo.bats
  echo '# c' >> tests/test-raiz.bats
  commit_all
  run bash scripts/ci-changed-suites.sh --base main --outside-bats
  [ "$status" -eq 0 ]
  [ "$output" = "tests/test-raiz.bats" ]
}

@test "ci-run-suites ejecuta una suite bats que pasa" {
  run bash scripts/ci-run-suites.sh tests/test-raiz.bats
  [ "$status" -eq 0 ]
}

@test "ci-run-suites falla si una suite bats falla" {
  printf '#!/usr/bin/env bats\n@test "rojo" { false; }\n' > tests/test-rojo.bats
  run bash scripts/ci-run-suites.sh tests/test-raiz.bats tests/test-rojo.bats
  [ "$status" -eq 1 ]
  [[ "$output" == *"tests/test-rojo.bats"* ]]
}

@test "ci-run-suites cuenta un skip como fallo" {
  printf '#!/usr/bin/env bats\n@test "salta" { skip "sin runtime"; }\n' > tests/test-salta.bats
  run bash scripts/ci-run-suites.sh tests/test-salta.bats
  [ "$status" -eq 1 ]
  [[ "$output" == *"skip"* ]]
}

@test "ci-run-suites ejecuta una suite python que pasa y falla en una que salta" {
  printf 'import unittest\nclass T(unittest.TestCase):\n    def test_ok(self):\n        self.assertTrue(True)\n' > tests/python/test_ok.py
  printf 'import unittest\nclass T(unittest.TestCase):\n    @unittest.skip("sin runtime")\n    def test_s(self):\n        pass\n' > tests/python/test_skip.py
  run bash scripts/ci-run-suites.sh tests/python/test_ok.py
  [ "$status" -eq 0 ]
  run bash scripts/ci-run-suites.sh tests/python/test_skip.py
  [ "$status" -eq 1 ]
}

# Las suites estilo pytest (sin unittest.TestCase) existen en tests/python/ y el job instala pytest.
# CI_PYTHON permite apuntar a un intérprete con pytest cuando el python3 del sistema no lo trae.
@test "ci-run-suites ejecuta una suite python estilo pytest que pasa" {
  printf 'class TestX:\n    def test_a(self):\n        assert 1 == 1\n' > tests/python/test_pt_ok.py
  run bash scripts/ci-run-suites.sh tests/python/test_pt_ok.py
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK: tests/python/test_pt_ok.py"* ]]
}

@test "ci-run-suites resuelve los imports de scripts/ en suites python (como tests/python/test_automations_*)" {
  mkdir -p scripts/paquete_x
  printf 'VALOR = 7\n' > scripts/paquete_x/__init__.py
  printf 'from paquete_x import VALOR\n\ndef test_v():\n    assert VALOR == 7\n' > tests/python/test_pt_import.py
  run bash scripts/ci-run-suites.sh tests/python/test_pt_import.py
  [ "$status" -eq 0 ]
}

@test "ci-run-suites falla en una suite python estilo pytest con un assert falso" {
  printf 'class TestX:\n    def test_a(self):\n        assert 1 == 1\n\ndef test_b():\n    assert False\n' > tests/python/test_pt_rojo.py
  run bash scripts/ci-run-suites.sh tests/python/test_pt_rojo.py
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL: tests/python/test_pt_rojo.py"* ]]
  [[ "$output" == *"1 failed"* ]]
}

@test "ci-run-suites cuenta un skip de pytest como fallo" {
  printf 'import pytest\n\ndef test_s():\n    pytest.skip("sin runtime")\n' > tests/python/test_pt_skip.py
  run bash scripts/ci-run-suites.sh tests/python/test_pt_skip.py
  [ "$status" -eq 1 ]
  [[ "$output" == *"1 skipped"* ]]
}

@test "ci-run-suites falla si una suite python no ejecuta ningún test" {
  printf 'x = 1\n' > tests/python/test_vacia.py
  run bash scripts/ci-run-suites.sh tests/python/test_vacia.py
  [ "$status" -eq 1 ]
}

@test "ci-changed-suites falla en cerrado si git diff no puede listar" {
  rm -rf .git
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name t
  git add -A
  git commit -q -m unico
  run bash scripts/ci-changed-suites.sh --base no-existe
  [ "$status" -ne 0 ]
}

@test "ci-changed-suites rechaza una opción desconocida" {
  run bash scripts/ci-changed-suites.sh --base main --outside-bat
  [ "$status" -ne 0 ]
  [[ "$output" == *"--outside-bat"* ]]
}

@test "ci-run-suites sin argumentos no hace nada y sale con 0" {
  run bash scripts/ci-run-suites.sh
  [ "$status" -eq 0 ]
}

@test "si ci-changed-suites.sh falla, el selector pide FULL en vez de seguir sin las suites propias (P1 Codex #1788)" {
  echo '# cambio' >> tests/bats/viejo.bats
  commit_all
  printf '#!/usr/bin/env bash\necho tests/bats/viejo.bats\nexit 3\n' > scripts/ci-changed-suites.sh
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 1 ]
  [[ "$output" == *"FULL"* ]]
}

# --- Auditoría externa Codex (2026-12-11): selector de CI ---

@test "P1: base válida sin merge-base común pide FULL con código distinto de cero" {
  echo '# cambio' >> tests/bats/viejo.bats
  commit_all
  vacio=$(git hash-object -t tree /dev/null)
  git update-ref refs/heads/huerfana "$(git commit-tree "$vacio" -m raiz-distinta)"
  run bash scripts/ci-select-bats.sh --base huerfana
  [ "$status" -ne 0 ]
  [[ "$output" == *"FULL"* ]]
}

@test "P1: el selector rechaza nombres de suite con metacaracteres de shell (pide FULL)" {
  printf '#!/usr/bin/env bats\n@test "n" { true; }\n' > 'tests/bats/$(toca).bats'
  commit_all
  run bash -c 'bash scripts/ci-select-bats.sh --base main 2>/dev/null'
  [ "$status" -eq 1 ]
  [ "$output" = "FULL" ]
}

@test "P2: una suite con salto de línea en el nombre no se fragmenta en ci-changed-suites --nul" {
  nombre=$'tests/hooks/a\nb.bats'
  printf '#!/usr/bin/env bats\n@test "n" { true; }\n' > "$nombre"
  commit_all
  run bash -c 'bash scripts/ci-changed-suites.sh --base main --nul | tr "\0" "|"'
  [ "$status" -eq 0 ]
  [ "$output" = $'tests/hooks/a\nb.bats|' ]
}

@test "P2: el selector no deja pasar una suite de tests/bats con salto de línea (pide FULL)" {
  nombre=$'tests/bats/a\nb.bats'
  printf '#!/usr/bin/env bats\n@test "n" { true; }\n' > "$nombre"
  commit_all
  run bash scripts/ci-select-bats.sh --base main
  [ "$status" -eq 1 ]
  [[ "$output" == *"FULL"* ]]
}

@test "P2: ci-run-suites falla si una suite entregada no existe" {
  run bash scripts/ci-run-suites.sh absent.bats
  [ "$status" -ne 0 ]
  [[ "$output" == *"absent.bats"* ]]
}

# --- Revisión r1: un git diff fallido no se lee como «sin cambios» ---
# git envoltorio: falla solo el diff del selector (el de ci-changed-suites lleva --diff-filter).
git_diff_roto() {
  real=$(command -v git)
  mkdir -p "$FIX/fakebin"
  printf '#!/usr/bin/env bash\nif [[ "${1:-}" == diff && "$*" != *--diff-filter* ]]; then echo "fatal: diff roto" >&2; exit 128; fi\nexec %s "$@"\n' "$real" > "$FIX/fakebin/git"
  chmod +x "$FIX/fakebin/git"
  export PATH="$FIX/fakebin:$PATH"
}

@test "P2-1: git diff fallido con merge-base válido pide FULL, no «sin cambios»" {
  echo '# cambio' >> tests/bats/viejo.bats
  commit_all
  git_diff_roto
  run bash -c 'bash scripts/ci-select-bats.sh --base main 2>/dev/null'
  [ "$status" -eq 1 ]
  [ "$output" = "FULL" ]
}

@test "P2-1: git diff fallido en la rama de reserva HEAD~1 pide FULL" {
  echo '# cambio' >> tests/bats/viejo.bats
  commit_all
  git_diff_roto
  run bash -c 'bash scripts/ci-select-bats.sh --base no-existe 2>/dev/null'
  [ "$status" -eq 1 ]
  [ "$output" = "FULL" ]
}
