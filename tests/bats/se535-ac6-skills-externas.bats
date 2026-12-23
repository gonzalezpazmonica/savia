#!/usr/bin/env bats
# SE-535 AC-6 (RESTO-535-a) — ningún guion enlaza con `ln -s` un directorio de
# skills ni clona un repositorio de skills sin commit fijado (40 hex en la misma
# orden o en la línea siguiente). El detector se prueba sobre casos sembrados y
# después sobre los guiones versionados del repositorio. Resuelve las variables
# asignadas en el mismo fichero, y en un guion que enlaza skills exige commit fijado
# a todos sus clones, lleve o no «skill» la URL.
# Límites: análisis línea a línea, sin seguir flujo, `source` ni continuaciones
# `\`; un clone sin «skill» en un guion que no enlaza skills no se detecta.
# Tampoco se resuelven: una asignación que no es la primera de su línea
# (`local a=1 DEST=…/skills`), una tras un operador (`[ … ] || DEST=…/skills`)
# ni se reconoce la opción larga `ln --symbolic`.
# Ref: docs/specs/SE-535-*.spec.md (AC-6)

setup_file() {
  REPO_ROOT="$(git rev-parse --show-toplevel)"
  export REPO_ROOT
}

# detect <fichero...> → imprime `ruta:línea: KIND` por hallazgo; sale 1 si hay alguno.
detect() {
  python3 -I - "$@" <<'PYEOF'
import re, sys
POS = r"(?:^|[;&|(`\s]|\$\()"
LN = re.compile(POS + r"ln\s+-[A-Za-z]*s[A-Za-z]*\s.*(?:skills?(?:[/\s\"']|$)|\$\{?\w*(?i:skill))")
CLONE = re.compile(POS + r"git(?:\s+-C\s+\S+)?\s+clone\s")
SKILL = re.compile(r"(?i:skill)")
ASSIGN = re.compile(r"^(?:(?:export|local|readonly|declare)\s+(?:-\w+\s+)?)?([A-Za-z_]\w*)=(\"[^\"]*\"|'[^']*'|[^\s;&|]*)")
VAR = re.compile(r"\$(?:\{(\w+)(?::?-([^}]*))?\}|([A-Za-z_]\w*))")
SHA = re.compile(r"\b[0-9a-f]{40}\b")
SKIP = re.compile(r"^(?:#|(?:echo|printf|log_[a-z_]+)\s)")
def expand(text, env):
    def one(m):
        name = m.group(1) or m.group(3)
        if name in env:
            return env[name]
        return m.group(2) if m.group(2) is not None else m.group(0)
    return VAR.sub(one, text)

found = False
for path in sys.argv[1:]:
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError as e:
        print(f"{path}: ERROR {e}"); found = True; continue
    env, code = {}, []
    for i, raw in enumerate(lines):
        line = raw.strip()
        if SKIP.match(line):
            continue
        m = ASSIGN.match(line)
        if m:
            value = m.group(2)
            if value[:1] in ('"', "'"):
                value = value[1:-1]
            env[m.group(1)] = expand(value, env)
        # La original se conserva: expandir borra el nombre de la variable, que delata skills.
        code.append((i, expand(line, env) + " ;; " + line))
    expanded = dict(code)
    links = [i for i, line in code if LN.search(line)]
    for i, line in code:
        if i in links:
            print(f"{path}:{i+1}: SKILL_SYMLINK"); found = True
        clone = CLONE.search(line)
        if clone and (links or SKILL.search(line[clone.end():])) and not SHA.search(line):
            if not SHA.search(expanded.get(i + 1, "")):
                print(f"{path}:{i+1}: SKILL_CLONE_UNPINNED"); found = True
sys.exit(1 if found else 0)
PYEOF
}

@test "AC-6 sembrado: ln -s hacia .claude/skills se detecta" {
  f="$BATS_TEST_TMPDIR/a.sh"
  printf '#!/bin/bash\nln -s "$SRC/foo" "$HOME/.claude/skills/foo"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.sh:2: SKILL_SYMLINK"* ]]
}

@test "AC-6 sembrado: git clone de un repo de skills sin commit fijado se detecta" {
  f="$BATS_TEST_TMPDIR/b.sh"
  printf '#!/bin/bash\nset -e\ngit clone https://example.invalid/acme/agent-skills "$D"\necho ok\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"b.sh:3: SKILL_CLONE_UNPINNED"* ]]
}

@test "AC-6 sembrado: clone en la última línea del fichero también se detecta" {
  f="$BATS_TEST_TMPDIR/c.sh"
  printf 'cd /tmp && git -C /tmp clone https://example.invalid/skills.git x' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL_CLONE_UNPINNED"* ]]
}

@test "AC-6 limpio: clone con checkout de 40 hex en la línea siguiente no se reporta" {
  f="$BATS_TEST_TMPDIR/d.sh"
  printf 'git clone https://example.invalid/skills.git x\ngit -C x checkout 0123456789abcdef0123456789abcdef01234567\n' > "$f"
  run detect "$f"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "AC-6 limpio: comentarios, echo y enlaces ajenos a skills no se reportan" {
  f="$BATS_TEST_TMPDIR/e.sh"
  printf '# ln -s x ~/.claude/skills/y\nln -s a b\necho "usa git clone de skills"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 0 ]
}

@test "AC-6 sembrado: el instalador retirado (líneas 6, 8, 30 y 50) se detecta" {
  f="$BATS_TEST_TMPDIR/ua.sh"
  cat > "$f" <<'EOF'
UA_REPO="https://github.com/Lum1104/Understand-Anything"
SKILLS_DIR="$HOME/.agents/skills"
  git clone --depth 1 "$UA_REPO" "$UA_DIR"
  ln -sfn "$skill_dir" "$SKILLS_DIR/$skill_name" 2>/dev/null && \
EOF
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ua.sh:3: SKILL_CLONE_UNPINNED"* ]]
  [[ "$output" == *"ua.sh:4: SKILL_SYMLINK"* ]]
}

@test "AC-6 sembrado: enlace al directorio de skills guardado en una variable" {
  f="$BATS_TEST_TMPDIR/v.sh"
  printf 'DEST="${DEST:-$HOME/.agents/skills}"\nln -sfn "$d" "$DEST/$n"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"v.sh:2: SKILL_SYMLINK"* ]]
}

@test "AC-6 sembrado: enlace a una variable de skills definida fuera del fichero" {
  f="$BATS_TEST_TMPDIR/w.sh"
  printf 'ln -sfn "$d" "$SKILLS_DIR/$n"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"w.sh:1: SKILL_SYMLINK"* ]]
}

@test "AC-6 sembrado: clone de una URL de skills guardada en una variable" {
  f="$BATS_TEST_TMPDIR/u.sh"
  printf 'export REPO=https://example.invalid/acme/agent-skills\ngit clone "$REPO" x\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"u.sh:2: SKILL_CLONE_UNPINNED"* ]]
}

@test "AC-6 limpio: commit de 40 hex guardado en una variable cuenta como fijado" {
  f="$BATS_TEST_TMPDIR/p.sh"
  printf 'REV=0123456789abcdef0123456789abcdef01234567\ngit clone https://example.invalid/skills.git x\ngit -C x checkout "$REV"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 0 ]
}

@test "AC-6 limpio: clone ajeno sin enlaces a skills no se reporta" {
  f="$BATS_TEST_TMPDIR/q.sh"
  printf 'REPO=https://example.invalid/acme/tool\ngit clone "$REPO" x\nln -s "$x" "$HOME/bin/tool"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 0 ]
}

@test "AC-6 sembrado: el nombre de la variable delata skills aunque su valor sea opaco" {
  # Las dos primeras semillas las detectaba el detector anterior a resolver variables.
  local seeds=(
    'skills="$1"|ln -s "$d" "$skills"|SKILL_SYMLINK'
    'agent_skills_repo="$1"|git clone "$agent_skills_repo" x|SKILL_CLONE_UNPINNED'
    'SKILLS_DIR="$1"|ln -sfn "$d" "$SKILLS_DIR/$n"|SKILL_SYMLINK'
    'SKILLS_DIR="${1:-$HOME/.agents/skills}"|ln -sfn "$d" "$SKILLS_DIR/$n"|SKILL_SYMLINK'
    'SKILLS_DIR="$(get_dir)"|ln -sfn "$d" "$SKILLS_DIR/$n"|SKILL_SYMLINK'
  )
  local seed assign cmd kind missed=0
  f="$BATS_TEST_TMPDIR/n.sh"
  for seed in "${seeds[@]}"; do
    IFS='|' read -r assign cmd kind <<< "$seed"
    printf '%s\n%s\n' "$assign" "$cmd" > "$f"
    run detect "$f"
    if [[ "$status" -ne 1 || "$output" != *"n.sh:2: $kind"* ]]; then
      echo "no detectado: $assign ; $cmd"; missed=1
    fi
  done
  [ "$missed" -eq 0 ]
}

@test "AC-6 sembrado: valor por defecto de un parámetro posicional" {
  f="$BATS_TEST_TMPDIR/x.sh"
  printf 'DEST="${1:-$HOME/.agents/skills}"\nln -sfn "$d" "$DEST/$n"\n' > "$f"
  run detect "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"x.sh:2: SKILL_SYMLINK"* ]]
}

@test "AC-6 repositorio: ningún guion versionado enlaza o clona skills sin fijar" {
  cd "$REPO_ROOT"
  mapfile -t files < <(git ls-files '*.sh' '*.bash')
  [ "${#files[@]}" -gt 0 ]
  run detect "${files[@]}"
  echo "$output"
  [ "$status" -eq 0 ]
}
