#!/usr/bin/env bats
# SE-466 / SE-442 c: Savia Shield exige Python 3.11 para que filelock llegue a 4.3.0,
# la primera versión sin avisos en OSV. Los locks de Shield y de pip-audit no bajan de
# ahí y el instalador para antes de instalar nada con un Python más antiguo.
# Sin red ni instalaciones: python3, curl y ollama son dobles que anotan sus llamadas.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

SCRIPT="scripts/savia-shield-setup.sh"

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  WORK="$BATS_TEST_TMPDIR"
  mkdir -p "$WORK/bin" "$WORK/home" "$WORK/proj/.claude"
  echo 'data-sovereignty-gate' > "$WORK/proj/.claude/settings.json"
  CALLS="$WORK/calls.log"
  : > "$CALLS"
  REAL_PY="$(command -v python3)"
}

teardown() {
  cd "$ROOT"
}

# Sale 0 solo si $1 tiene pins de filelock y todos son >= 4.3.0.
filelock_floor() {
  python3 -I - "$1" <<'PY'
import re, sys
pins = re.findall(r"^filelock==([0-9]+)\.([0-9]+)\.([0-9]+)", open(sys.argv[1]).read(), re.M)
bad = [".".join(p) for p in pins if tuple(map(int, p)) < (4, 3, 0)]
print("pins:", len(pins), "bajo el mínimo:", bad)
sys.exit(1 if not pins or bad else 0)
PY
}

# Doble de python3 con la versión $1.$2. La comparación de versiones del instalador
# la evalúa el intérprete real con sys.version_info sustituido.
# $3: código de salida de «-m pip»; $4: de «-m spacy download es_core_news_md»
# (0 por defecto); $5: versión de parche (9 por defecto).
fake_python() {
  cat > "$WORK/bin/python3" <<STUB
#!/usr/bin/env bash
echo "python3 \$*" >> "$CALLS"
case "\$*" in
  --version) echo "Python $1.$2.${5:-9}" ;;
  *version_info*) exec "$REAL_PY" -c "import sys; sys.version_info = ($1, $2, ${5:-9}, 'final', 0); \$2" ;;
  "-m pip "*) exit ${3:-0} ;;
  "-m spacy download es_core_news_md") exit ${4:-0} ;;
  *presidio_analyzer*|*spacy.load*) exit 1 ;;
esac
STUB
  chmod +x "$WORK/bin/python3"
}

# El resto de herramientas que instalan o arrancan algo, también dobladas.
fake_tools() {
  local t
  for t in pip ollama winget brew; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "%s"\n' "$t" "$CALLS" > "$WORK/bin/$t"
  done
  printf '#!/usr/bin/env bash\necho "curl $*" >> "%s"\necho qwen2.5:7b\n' "$CALLS" > "$WORK/bin/curl"
  chmod +x "$WORK/bin/"*
}

run_setup() {
  cd "$WORK/proj"
  run env HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" bash "$ROOT/$SCRIPT"
  echo "$output"
  cat "$CALLS"
}

assert_nothing_done() {
  [ "$status" -eq 1 ]
  [[ "$output" == *"Python 3.11 o superior"* ]]
  [[ "$output" == *"No se ha instalado ni cambiado nada"* ]]
  [[ "$output" == *"Qué hacer"* ]]
  [[ "$output" != *"instalado y operativo"* ]]
  [[ "$output" != *"[2/6]"* ]]
  # «! grep» a mitad de función no la hace fallar (set -e ignora las negadas).
  if grep -qE '^(pip|ollama|winget|brew|curl) |^python3 -m ' "$CALLS"; then return 1; fi
  [ -z "$(ls -A "$WORK/home")" ]
}

# ── Mínimo de filelock ────────────────────────────────────────────────────────

@test "el lock de Shield resuelve filelock >= 4.3.0" {
  run filelock_floor "$ROOT/scripts/requirements/shield-presidio.lock.txt"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "el lock de pip-audit de la CI resuelve filelock >= 4.3.0" {
  run filelock_floor "$ROOT/.github/requirements/pip-audit.lock.txt"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "caso negativo: la rama antigua para Python 3.10 (filelock 4.1.0) no pasa" {
  printf 'filelock==4.1.0 ; python_full_version < "3.11"\nfilelock==4.3.1\n' > "$WORK/lock.txt"
  run filelock_floor "$WORK/lock.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"4.1.0"* ]]
}

@test "caso negativo: filelock 4.2.4 queda justo bajo el límite" {
  printf 'filelock==4.2.4\n' > "$WORK/lock.txt"
  run filelock_floor "$WORK/lock.txt"
  [ "$status" -eq 1 ]
}

@test "caso negativo: un lock vacío o inexistente no pasa el mínimo" {
  : > "$WORK/vacio.txt"
  run filelock_floor "$WORK/vacio.txt"
  [ "$status" -eq 1 ]
  run filelock_floor "$WORK/no-existe.txt"
  [ "$status" -ne 0 ]
}

@test "el lock de Shield se genera para Python 3.11 y no conserva ramas anteriores" {
  lock="$ROOT/scripts/requirements/shield-presidio.lock.txt"
  grep -q -- '--python-version 3.11 --generate-hashes' "$lock"
  if grep -qE "python_full_version < '3\.(10|11)'" "$lock"; then return 1; fi
}

# ── Instalador ────────────────────────────────────────────────────────────────

@test "instalador: con Python 3.10 para antes de instalar nada" {
  fake_python 3 10
  fake_tools
  run_setup
  assert_nothing_done
  [[ "$output" == *"Python 3.10.9"* ]]
}

@test "instalador: un Python mucho más antiguo (3.8) también para" {
  fake_python 3 8
  fake_tools
  run_setup
  assert_nothing_done
}

@test "instalador: sin python3 para y lo dice" {
  fake_tools
  mkdir -p "$WORK/nopy"
  for t in bash dirname uname grep; do ln -s "$(command -v "$t")" "$WORK/nopy/$t"; done
  cd "$WORK/proj"
  run env HOME="$WORK/home" PATH="$WORK/nopy" "$WORK/nopy/bash" "$ROOT/$SCRIPT"
  echo "$output"
  assert_nothing_done
  [[ "$output" == *"ningún python3"* ]]
}

@test "instalador: con Python 3.11 sigue e instala Presidio desde el lock con hashes" {
  fake_python 3 11
  fake_tools
  run_setup
  [ "$status" -eq 0 ]
  grep -q '^python3 -m pip install --require-hashes -r .*shield-presidio.lock.txt' "$CALLS"
  if grep -q '^pip ' "$CALLS"; then return 1; fi
  [[ "$output" == *"Presidio instalado"* ]]
  [[ "$output" == *"instalado y operativo"* ]]
}

@test "instalador: si pip falla no da Presidio ni Shield por instalados" {
  fake_python 3 11 1
  fake_tools
  run_setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"No se pudo instalar Presidio"* ]]
  [[ "$output" != *"OK"*" Presidio instalado"* ]]
  [[ "$output" != *"instalado y operativo"* ]]
  if grep -q 'spacy download' "$CALLS"; then return 1; fi
}

@test "boundary: filelock 4.3.0 exacto pasa el mínimo" {
  printf 'filelock==4.3.0\n' > "$WORK/lock.txt"
  run filelock_floor "$WORK/lock.txt"
  [ "$status" -eq 0 ]
}

@test "boundary: Python 3.11.0 se acepta" {
  fake_python 3 11 0 0 0
  fake_tools
  run_setup
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"*"Python 3.11.0"* ]]
}

@test "boundary: Python 3.10.99 se rechaza" {
  fake_python 3 10 0 0 99
  fake_tools
  run_setup
  assert_nothing_done
}

# Los avisos salen por check_ok, check_warn y check_fail: un fallo no puede salir como OK.
@test "fail: si no se descarga el modelo español se marca FAIL y Shield no sale operativo" {
  fake_python 3 11 0 1
  fake_tools
  run_setup
  [[ "$output" == *"WARN"*"Descargando spaCy modelo espanol"* ]]
  [[ "$output" == *"FAIL"*"No se pudo descargar es_core_news_md"* ]]
  [[ "$output" != *"instalado y operativo"* ]]
  [[ "$output" == *"errores encontrados"* ]]
  [ "$status" -eq 1 ]
}

# ── Los propios tests detectan una instalación indebida ──────────────────────

# Ejecuta los tests de este fichero que casen con $2 contra una copia del
# instalador a la que se añade la línea $3 delante de la primera que case con $1.
run_against_mutant() {
  local mut="$WORK/mut"
  mkdir -p "$mut/tests" "$mut/scripts"
  cp "$BATS_TEST_FILENAME" "$mut/tests/floor.bats"
  cp -r "$ROOT/scripts/lib" "$mut/scripts/"
  awk -v pat="$1" -v add="$3" '!done && $0 ~ pat { print add; done=1 } { print }' \
    "$ROOT/$SCRIPT" > "$mut/$SCRIPT"
  grep -qF -- "$3" "$mut/$SCRIPT"
  run env -i HOME="$WORK/home" PATH="$PATH" TMPDIR="$WORK" "$BATS_ROOT/bin/bats" -f "$2" "$mut/tests/floor.bats"
  echo "$output"
}

@test "mutante: instalar antes de comprobar la versión pone en rojo el caso 3.10" {
  run_against_mutant '^# 1[.] Python' 'con Python 3[.]10 para antes' \
    'pip install algo; python3 -m pip install algo'
  [ "$status" -eq 1 ]
  [[ "$output" == *"not ok 1 "* ]]
}

@test "mutante: un pip suelto en la rama 3.11 pone en rojo el caso 3.11" {
  run_against_mutant '^# 2[.] jq' 'con Python 3[.]11 sigue' 'pip install algo'
  [ "$status" -eq 1 ]
  [[ "$output" == *"not ok 1 "* ]]
}

# ── Documentación ────────────────────────────────────────────────────────────

@test "docs: todos los documentos de Shield piden Python 3.11+, ninguno otro mínimo" {
  cd "$ROOT"
  run grep -nE 'Python 3\.[0-9]+\+' docs/savia-shield*.md
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -ge 18 ]
  local line otros=()
  for line in "${lines[@]}"; do
    [[ "$line" == *"Python 3.11+"* ]] || otros+=("$line")
  done
  printf '%s\n' "${otros[@]}"
  [ "${#otros[@]}" -eq 0 ]
}

# Sin pipefail, «pip ... | tail» devolvería 0 y el fallo de pip pasaría por bueno.
@test "el instalador mantiene set -uo pipefail" {
  grep -q '^set -uo pipefail' "$ROOT/$SCRIPT"
}
