#!/usr/bin/env bats
# Ref: lección L17 (estado de sesión en artefactos públicos) — Check 9 de scripts/confidentiality-scan.sh.
# Las revisoras marcaron a mano el mismo P2 en las PR #1672 a #1675: un enlace de sesión de Claude en un
# artefacto público. Regla de la operadora: el estado de sesión nunca se versiona en el repo público.
# El check bloquea las líneas AÑADIDAS del diff con el enlace y da fichero y línea. Fuera de alcance:
# mensajes de commit (tráiler), cuerpos de PR y ficheros NOTAS de tests/.
# El enlace se construye por concatenación: este fichero no contiene la cadena literal.

REPO="$BATS_TEST_DIRNAME/.."
SCRIPT="scripts/confidentiality-scan.sh"
HOST="claude.ai"
LINK="https://${HOST}/code/session_""01AbCdEf23GhIj45KlMn"

setup() {
  T="$BATS_TEST_TMPDIR"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  R="$T/s"; mkdir -p "$R/scripts" "$R/.claude/hooks/lib"
  cp "$REPO/$SCRIPT" "$R/scripts/"
  cp "$REPO/.claude/hooks/lib/gate-result.sh" "$R/.claude/hooks/lib/"
  printf '#!/usr/bin/env bash\necho termino-vetado-xyz\n' > "$R/scripts/generate-blocklist.sh"
  printf 'uno\n' > "$R/doc.md"
  printf '#!/usr/bin/env bash\necho hola\n' > "$R/run.sh"
  git init -q -b main "$R"; G add -A; G commit -qm base
  G update-ref refs/remotes/origin/main HEAD
  G checkout -q -b pr
}

G() { git -C "$R" -c commit.gpgsign=false "$@"; }

# pr_commit — commitea lo pendiente en la rama de la PR y escanea en modo --pr.
pr_scan() {
  G add -A; G commit -qm cambio
  run bash "$R/scripts/confidentiality-scan.sh" --pr
}

@test "(a) enlace de sesión añadido en un .md: bloquea con fichero y línea" {
  printf 'uno\nver %s\n' "$LINK" > "$R/doc.md"
  pr_scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Enlace de sesión"* ]]
  [[ "$output" == *"FAIL doc.md:2"* ]]
  [[ "$output" == *'"result":"findings"'* ]]
}

@test "(b) enlace de sesión añadido en un .sh: bloquea con fichero y línea" {
  printf '#!/usr/bin/env bash\n# sesion: %s\necho hola\n' "$LINK" > "$R/run.sh"
  pr_scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Enlace de sesión"* ]]
  [[ "$output" == *"FAIL run.sh:2"* ]]
}

@test "(b2) enlace en un fichero de una ruta excluida (tests/) también bloquea" {
  mkdir -p "$R/tests"; printf 'a\nb\n%s\n' "$LINK" > "$R/tests/x.bats"
  pr_scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL tests/x.bats:3"* ]]
}

@test "(c) quitar el enlace (línea borrada) no bloquea" {
  printf 'uno\n%s\n' "$LINK" > "$R/doc.md"
  G add -A; G commit -qm con-enlace
  G update-ref refs/remotes/origin/main HEAD
  printf 'uno\n' > "$R/doc.md"
  pr_scan
  [ "$status" -eq 0 ]
  [[ "$output" != *"Enlace de sesión"* ]]
}

@test "(d) claude.ai/code sin session_ no bloquea" {
  printf 'uno\nhttps://%s/code y https://%s/code/session_\n' "$HOST" "$HOST" > "$R/doc.md"
  pr_scan
  [ "$status" -eq 0 ]
  [[ "$output" != *"Enlace de sesión"* ]]
}

@test "(e) el repo actual entero como diff de PR: 0 enlaces de sesión" {
  local empty base head
  git clone -q --shared --no-checkout "$REPO" "$T/full"
  mkdir -p "$T/full/scripts" "$T/full/.claude/hooks/lib"
  cp "$REPO/$SCRIPT" "$T/full/scripts/"
  cp "$REPO/.claude/hooks/lib/gate-result.sh" "$T/full/.claude/hooks/lib/"
  printf '#!/usr/bin/env bash\necho termino-vetado-xyz\n' > "$T/full/scripts/generate-blocklist.sh"
  empty=$(git -C "$T/full" hash-object -t tree /dev/null)
  base=$(git -C "$T/full" commit-tree "$empty" -m vacio)
  head=$(git -C "$T/full" commit-tree "$(git -C "$REPO" rev-parse HEAD^{tree})" -p "$base" -m todo)
  git -C "$T/full" update-ref refs/remotes/origin/main "$base"
  git -C "$T/full" update-ref --no-deref HEAD "$head"
  run bash "$T/full/scripts/confidentiality-scan.sh" --pr
  [[ "$output" == *"-- Check 9: Enlaces de sesión"* ]]
  [[ "$output" != *"Enlace de sesión de Claude"* ]]
}
