#!/usr/bin/env bats
# fix1797-r2 (Codex, PR 1797): un escáner que sale con 0 sin haber analizado todo.
# lint-skill-shell-injection.sh y path-contain-lint.sh deben fallar cerrado (rc != 0 y el
# nombre del fichero o directorio en el mensaje) ante: directorio sin permiso de lectura,
# fichero ilegible y fallo del recorrido/analizador (python3 que muere).

REPO="${BATS_TEST_DIRNAME}/.."
SKILL="${REPO}/scripts/lint-skill-shell-injection.sh"
PCL="${REPO}/scripts/path-contain-lint.sh"

setup() {
  if [[ "$(id -u)" -eq 0 ]]; then skip "root ignora los permisos"; fi
  W="$(mktemp -d)"
  mkdir -p "${W}/s/.claude/skills/uno" "${W}/s/.claude/commands" "${W}/s/scripts"
  printf 'sin ejecucion\n' > "${W}/s/.claude/skills/uno/SKILL.md"
  printf 'sin ejecucion\n' > "${W}/s/.claude/commands/c.md"
  : > "${W}/s/scripts/path-contain.baseline"
  printf '#!/bin/bash\necho ok\n' > "${W}/s/scripts/a.sh"
}
teardown() {
  chmod -R u+rwx "$W" 2>/dev/null
  rm -rf "$W"
}

@test "skill-lint: arbol limpio completo pasa" {
  run bash "$SKILL" --root "${W}/s"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS: 2 ficheros"* ]]
}

@test "skill-lint: directorio sin permiso de lectura falla y lo nombra" {
  mkdir "${W}/s/.claude/skills/cerrado"
  printf 'x\n' > "${W}/s/.claude/skills/cerrado/SKILL.md"
  chmod 000 "${W}/s/.claude/skills/cerrado"
  run bash "$SKILL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cerrado"* ]]
}

@test "skill-lint: fichero ilegible falla y lo nombra" {
  printf 'x\n' > "${W}/s/.claude/skills/uno/aux.md"
  chmod 000 "${W}/s/.claude/skills/uno/aux.md"
  run bash "$SKILL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"aux.md"* ]]
}

@test "skill-lint: fallo del recorrido/analizador (python3 muere) da rc != 0" {
  mkdir "${W}/bin"
  printf '#!/bin/bash\nexit 7\n' > "${W}/bin/python3"; chmod +x "${W}/bin/python3"
  PATH="${W}/bin:$PATH" run bash "$SKILL" --root "${W}/s"
  [ "$status" -ne 0 ]
}

@test "skill-lint: enlace roto (no legible) falla y lo nombra" {
  ln -s /no/existe/jamas "${W}/s/.claude/commands/roto.md"
  run bash "$SKILL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"roto.md"* ]]
}

@test "path-contain-lint: arbol limpio pasa" {
  run bash "$PCL" --root "${W}/s"
  [ "$status" -eq 0 ]
}

@test "path-contain-lint: directorio sin permiso de lectura falla y lo nombra" {
  mkdir "${W}/s/scripts/cerrado"
  printf '#!/bin/bash\necho\n' > "${W}/s/scripts/cerrado/b.sh"
  chmod 000 "${W}/s/scripts/cerrado"
  run bash "$PCL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cerrado"* ]]
}

@test "path-contain-lint: fichero ilegible falla y lo nombra" {
  printf '#!/bin/bash\nrm -rf "$v"\n' > "${W}/s/scripts/b.sh"
  chmod 000 "${W}/s/scripts/b.sh"
  run bash "$PCL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"b.sh"* ]]
}

@test "path-contain-lint: fichero no UTF-8 con rm peligroso se analiza, no se salta" {
  printf '#!/bin/bash\n# \xff\xfe\nrm -rf "$v"\n' > "${W}/s/scripts/b.sh"
  run bash "$PCL" --root "${W}/s"
  [ "$status" -ne 0 ]
  [[ "$output" == *"scripts/b.sh"* ]]
}

@test "path-contain-lint: python3 que muere da rc != 0" {
  mkdir "${W}/bin"
  printf '#!/bin/bash\nexit 7\n' > "${W}/bin/python3"; chmod +x "${W}/bin/python3"
  PATH="${W}/bin:$PATH" run bash "$PCL" --root "${W}/s"
  [ "$status" -ne 0 ]
}
