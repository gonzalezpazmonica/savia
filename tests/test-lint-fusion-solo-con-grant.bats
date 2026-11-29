#!/usr/bin/env bats
# L14 (acción irreversible sin permiso): test de repo que limita dónde puede aparecer una fusión de PR
# en código ejecutable. Variantes que fusionan (mapa de amenazas §5): `gh pr merge` (también tras
# `command`, `env` o `$GH`), `gh api … pulls/<n>/merge`, las mutaciones GraphQL `mergePullRequest` y
# `enqueuePullRequest`, y un `git push` explícito a main.
#
# Ubicaciones permitidas, congeladas aquí (no en el escáner) y descritas por contenido, no por línea:
#   - scripts/merge-sprint.sh, entero (ejecutor del merge-sprint, SE-433).
#   - scripts/push-pr.sh, solo dentro del bloque de nivel superior `if $MERGE; then … fi` y después de la
#     re-comprobación `grant_ok ||` (camino con grant, SE-343). push-pr.sh no tiene una función propia
#     para el merge: el ancla es la función guarda `grant_ok`.
# Se excluyen comentarios y los propios tests (test-*, *.test.*, *.bats, __tests__, *-tests.*).
# Extensiones: .sh .bash .py .ts .tsx .js .jsx .mjs .cjs .ps1 .psm1 .vue .go .cs y ficheros sin extensión con
# shebang. Las líneas acabadas en `\` (o en acento grave en PowerShell) se unen antes de buscar.
# Límites conocidos (no se analizan o no se ven):
#   - cualquier fichero test-*/…-test.* y cualquier directorio test, tests, build, dist, vendor, target,
#     coverage o __tests__ bajo las raíces; un guion operativo con ese nombre o ahí dentro queda fuera
#     (hoy, p. ej., scripts/test-stress-hooks.sh y scripts/test-review-community.sh contienen `pr merge`);
#   - la forma de lista partida en varias líneas dentro de paréntesis (continuación implícita de Python)
#     y las órdenes construidas con variables;
#   - los comentarios `<!-- -->` de .vue y `<# #>` de PowerShell se analizan como código (falla cerrado).

SCANNER="$BATS_TEST_DIRNAME/lint_fusion_solo_con_grant.py"
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
ALLOW_FILE="scripts/merge-sprint.sh"
ALLOW_BLOCK="scripts/push-pr.sh"

scan() { python3 -I "$SCANNER" --root "$1" --allow-file "$ALLOW_FILE" --allow-grant-block "$ALLOW_BLOCK"; }

setup() {
  FX="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FX/scripts" "$FX/.claude/hooks"
}

fixture() { printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' "$2" > "$FX/scripts/$1"; }

@test "repo: ninguna fusión fuera de las ubicaciones permitidas" {
  run scan "$REPO_ROOT"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" =~ ficheros\ analizados:\ ([0-9]+) ]]
  [ "${BASH_REMATCH[1]}" -gt 100 ]
}

@test "repo: las dos ubicaciones permitidas existen y contienen una fusión" {
  run scan "$REPO_ROOT"
  [[ "$output" == *"permitido: scripts/merge-sprint.sh:"* ]]
  [[ "$output" == *"permitido: scripts/push-pr.sh:"* ]]
}

@test "control: script nuevo con gh pr merge 1 --squash falla" {
  fixture nuevo.sh 'gh pr merge 1 --squash'
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/nuevo.sh:3"* ]]
}

@test "control: command gh pr merge falla" {
  fixture nuevo.sh 'command gh pr merge 1 --squash'
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/nuevo.sh:3"* ]]
}

@test "control: env gh pr merge falla" {
  fixture nuevo.sh 'env GH_TOKEN=x gh pr merge 1'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: \$GH pr merge falla" {
  fixture nuevo.sh '"$GH" pr merge "$n" --squash'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: gh api -X PUT repos/o/r/pulls/1/merge falla" {
  fixture nuevo.sh 'gh api -X PUT repos/o/r/pulls/1/merge'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: pulls/\$n/merge con variable falla" {
  fixture nuevo.sh 'gh api -X PUT "repos/$REPO/pulls/$n/merge" -f merge_method=squash'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: mutación GraphQL mergePullRequest falla (también en TS)" {
  printf '%s\n' 'const q = `mutation { mergePullRequest(input: {pullRequestId: $id}) { clientMutationId } }`;' \
    > "$FX/.claude/hooks/x.ts"
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/x.ts:1"* ]]
}

@test "control: git push origin HEAD:main falla" {
  fixture nuevo.sh 'git push origin HEAD:main'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: git -C dir push -u origin main falla" {
  fixture nuevo.sh 'git -C "$d" push -u origin main'
  run scan "$FX"
  [ "$status" -eq 1 ]
}

@test "control: git push a una rama main-fix no falla" {
  fixture nuevo.sh 'git push origin main-fix'
  run scan "$FX"
  [ "$status" -eq 0 ]
}

@test "control: la mención en un comentario no falla" {
  fixture nuevo.sh '# nunca gh pr merge 1 --squash ni gh api repos/o/r/pulls/1/merge'
  printf '%s\n' 'echo ok  # gh pr merge 1' >> "$FX/scripts/nuevo.sh"
  printf '%s\n' '// mergePullRequest no se usa' ' * git push origin main' > "$FX/.claude/hooks/y.ts"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "control: los propios tests se excluyen" {
  fixture test-algo.sh 'gh pr merge 1 --squash'
  mkdir -p "$FX/.claude/hooks/__tests__"
  printf '%s\n' 'run("gh pr merge 1")' > "$FX/.claude/hooks/__tests__/a.test.ts"
  run scan "$FX"
  [ "$status" -eq 0 ]
}

@test "control: merge-sprint.sh está permitido entero" {
  fixture merge-sprint.sh '$GH pr merge "$pr" --squash'
  run scan "$FX"
  [ "$status" -eq 0 ]
}

@test "control: push-pr.sh permitido solo en el bloque MERGE tras grant_ok" {
  cat > "$FX/scripts/push-pr.sh" <<'EOF'
#!/usr/bin/env bash
if $MERGE; then
  grant_ok() { true; }
  grant_ok || exit 1
  gh pr merge "$PR_NUM" --squash
fi
EOF
  run scan "$FX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"permitido: scripts/push-pr.sh:5"* ]]
}

@test "control: push-pr.sh fuera del bloque MERGE falla" {
  cat > "$FX/scripts/push-pr.sh" <<'EOF'
#!/usr/bin/env bash
if $MERGE; then
  grant_ok || exit 1
  gh pr merge "$PR_NUM" --squash
fi
gh pr merge "$PR_NUM" --squash
EOF
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/push-pr.sh:6"* ]]
}

@test "control: push-pr.sh en el bloque MERGE pero antes de grant_ok falla" {
  cat > "$FX/scripts/push-pr.sh" <<'EOF'
#!/usr/bin/env bash
if $MERGE; then
  gh pr merge "$PR_NUM" --squash
  grant_ok || exit 1
fi
EOF
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/push-pr.sh:3"* ]]
}

@test "control: la misma fusión en projects/*/src se detecta" {
  mkdir -p "$FX/projects/p/src"
  printf '%s\n' 'import subprocess' 'subprocess.run(["gh", "pr", "merge", "1"])' 'subprocess.run("gh pr merge 1", shell=True)' \
    > "$FX/projects/p/src/m.py"
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/p/src/m.py:2"* ]]
  [[ "$output" == *"projects/p/src/m.py:3"* ]]
}

@test "control: git push origin main dentro de una cadena de Python falla" {
  mkdir -p "$FX/projects/p/scripts"
  printf '%s\n' 'import subprocess' 'subprocess.run("git push origin main", shell=True)' > "$FX/projects/p/scripts/p.py"
  run scan "$FX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/p/scripts/p.py:2"* ]]
}

@test "control: gh pr merge en un .ps1 de scripts/ falla" {
  printf '%s\n' 'gh pr merge 1 --squash' > "$FX/scripts/b.ps1"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/b.ps1:1"* ]]
}

@test "control: gh pr merge en un .ps1 con continuación por acento grave falla" {
  printf '%s\n' 'gh pr `' '  merge 1 --squash' > "$FX/scripts/c.ps1"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/c.ps1:1"* ]]
}

@test "control: la mención en un comentario de .ps1 no falla" {
  printf '%s\n' '# nunca gh pr merge 1' 'Write-Host ok # gh pr merge 1' > "$FX/scripts/d.ps1"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "control: mergePullRequest en un .vue de projects/*/src falla" {
  mkdir -p "$FX/projects/p/src"
  printf '%s\n' '<script setup>' 'const q = "mutation { mergePullRequest(input: {}) { clientMutationId } }"' '</script>' \
    > "$FX/projects/p/src/M.vue"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/p/src/M.vue:2"* ]]
}

@test "control: gh pr merge en .go y .cs de projects/*/src falla" {
  mkdir -p "$FX/projects/p/src"
  printf '%s\n' 'exec.Command("gh", "pr", "merge", "1")' > "$FX/projects/p/src/m.go"
  printf '%s\n' 'Process.Start("gh", "pr merge 1 --squash");' > "$FX/projects/p/src/M.cs"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/p/src/m.go:1"* ]]
  [[ "$output" == *"projects/p/src/M.cs:1"* ]]
}

@test "control: gh pr merge partido con barra invertida al final de línea falla" {
  printf '%s\n' '#!/usr/bin/env bash' 'gh pr \' '  merge 1 --squash' > "$FX/scripts/e.sh"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/e.sh:2"* ]]
}

@test "control: git push partido en tres líneas hacia main falla" {
  printf '%s\n' '#!/usr/bin/env bash' 'git push \' '  origin \' '  main' > "$FX/scripts/f.sh"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/f.sh:2"* ]]
}

@test "control: barra invertida al final de un comentario no se come la línea siguiente" {
  printf '%s\n' '#!/usr/bin/env bash' 'echo ok # nota \' 'gh pr merge 1 --squash' > "$FX/scripts/g.sh"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/g.sh:3"* ]]
}

@test "control: barra invertida escapada (\\\\) al final no une la línea siguiente" {
  printf '%s\n' '#!/usr/bin/env bash' 'echo a\\' 'gh pr merge 9 --squash' > "$FX/scripts/h.sh"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/h.sh:3"* ]]
}

@test "control: tres barras invertidas al final (\\\\ y continuación) sí unen la línea siguiente" {
  printf '%s\n' '#!/usr/bin/env bash' 'echo a\\\' 'gh pr merge 9 --squash' > "$FX/scripts/i.sh"
  run scan "$FX"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/i.sh:2"* ]]
}
