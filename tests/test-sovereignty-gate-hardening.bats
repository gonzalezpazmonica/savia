#!/usr/bin/env bats
# tests/test-sovereignty-gate-hardening.bats — segunda ronda de cierres del gate de soberanía.
#
#   1. Muchos bloques base64: un proceso base64+grep por bloque llevaba el gate hacia el timeout del
#      hook (15 s); 2500 bloques tardaban más de 7 s. Ahora se decodifican en un único proceso.
#   2. Daemon de Shield: si cualquier proceso respondía en su puerto y no decía «BLOCK», el gate salía
#      0 sin pasar las comprobaciones deterministas de secretos (y el daemon recorta el contenido y
#      exime projects/ por nombre). Ahora las regex deterministas se aplican siempre.
#   3. Exención por .gitignore: un ~/.gitconfig malformado hacía fallar `git rev-parse`, que se leía
#      como «fuera de todo repo», y el destino quedaba exento. Ahora git ignora la configuración global
#      y del sistema, y solo «not a git repository» cuenta como fuera de repo.
#   4. El clasificador se invoca con el bash que ejecuta el hook, no con el primero del PATH de
#      confianza (en macOS sería /bin/bash 3.2, que no entiende ${x^^}).
#   5. El mensaje del pre-commit no manda mover datos sensibles a projects/ (ya no los exime).
#
# Todo en directorios temporales; el daemon y bash se simulan con binarios falsos en un directorio de
# confianza explícito (SAVIA_TRUSTED_BIN_DIRS), sin red.

setup() {
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATE="$REAL_ROOT/.claude/hooks/data-sovereignty-gate.sh"
  PRECOMMIT="$REAL_ROOT/scripts/pre-commit-sovereignty.sh"
  export SAVIA_SHIELD_PORT=1 SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED SAVIA_TRUSTED_BIN_DIRS
  KEY="AK""IA""ABCDEFGHIJKLMNOP"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/output"
  export CLAUDE_PROJECT_DIR="$WS"
}

write_json() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$1" "$2"
}
gate() { write_json "$1" "$2" | bash "$GATE"; }

# gate_file <ruta destino> <fichero con el contenido>: para contenidos que no caben en argv.
gate_file() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":open(sys.argv[2]).read()}}))' "$1" "$2" | bash "$GATE"
}

# trusted_bin [patrón...]: directorio de confianza con todo /usr/bin y /bin enlazado salvo los nombres
# que casen con algún patrón (para quitarlos o sustituirlos por uno falso).
trusted_bin() {
  TB="$BATS_TEST_TMPDIR/tbin"
  mkdir -p "$TB"
  local f n pat skip
  for f in /usr/bin/* /bin/*; do
    n="${f##*/}"; skip=0
    for pat in "$@"; do [[ "$n" == $pat ]] && skip=1; done
    [[ $skip -eq 1 || -e "$TB/$n" ]] || ln -s "$f" "$TB/$n" 2>/dev/null || true
  done
  export SAVIA_TRUSTED_BIN_DIRS="$TB"
}

# fake_daemon <respuesta de /gate>: curl falso que da /health por bueno y responde a /gate.
fake_daemon() {
  trusted_bin curl
  printf '#!/bin/sh\ncase "$*" in *"/health"*) exit 0 ;; *"/gate"*) case "$*" in *@-*) cat >/dev/null ;; esac; printf "%%s" %s ;; esac\nexit 0\n' "'$1'" > "$TB/curl"
  chmod +x "$TB/curl"
}

fake_classifier() {
  mkdir -p "$WS/scripts"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\n' "$1" > "$WS/scripts/sovereignty-classify.sh"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\n' "$2" > "$WS/scripts/sovereignty-decide.sh"
  chmod +x "$WS/scripts/sovereignty-classify.sh" "$WS/scripts/sovereignty-decide.sh"
}

LONG_TEXT="Texto de prueba lo bastante largo para que el clasificador se consulte, sin secretos dentro."
GOOD_CLASS='{"label":"public","confidence":0.65,"deterministic_matches":[]}'

# ── 1. Muchos bloques base64 ────────────────────────────────────────────────

# many_blobs <n> <fichero> [con_clave]: n bloques base64 distintos; con_clave añade la clave codificada al final.
many_blobs() {
  python3 - "$1" "$2" "${3:-}" "$KEY" <<'PY'
import base64, sys
n, out, with_key, key = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
lines = [base64.b64encode(("relleno de prueba numero %08d sin nada" % i).encode()).decode() for i in range(n)]
if with_key:
    lines.append(base64.b64encode(("clave=" + key + " escondida en base64").encode()).decode())
open(out, "w").write("\n".join(lines) + "\n")
PY
}

@test "base64: 3000 bloques y la clave en el último bloquea en menos de 5 s" {
  many_blobs 3000 "$BATS_TEST_TMPDIR/c.txt" con_clave
  start=$SECONDS
  run gate_file "$WS/docs/x.md" "$BATS_TEST_TMPDIR/c.txt"
  elapsed=$((SECONDS - start))
  [ "$status" -eq 2 ]
  [[ "$output" == *base64* ]]
  [ "$elapsed" -lt 5 ]
}

@test "base64 (control): 3000 bloques sin clave permiten en menos de 5 s" {
  fake_classifier "$GOOD_CLASS" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  many_blobs 3000 "$BATS_TEST_TMPDIR/c.txt"
  start=$SECONDS
  run gate_file "$WS/docs/x.md" "$BATS_TEST_TMPDIR/c.txt"
  elapsed=$((SECONDS - start))
  [ "$status" -eq 0 ]
  [ "$elapsed" -lt 5 ]
}

@test "base64: sin python3 de confianza, la clave en el bloque 4 sigue bloqueando" {
  trusted_bin 'python3*'
  many_blobs 3 "$BATS_TEST_TMPDIR/c.txt" con_clave
  run gate_file "$WS/docs/x.md" "$BATS_TEST_TMPDIR/c.txt"
  [ "$status" -eq 2 ]
}

@test "base64: sin python3 de confianza y más bloques del tope, bloquea en vez de agotar el tiempo" {
  trusted_bin 'python3*'
  many_blobs 3000 "$BATS_TEST_TMPDIR/c.txt"
  start=$SECONDS
  run gate_file "$WS/docs/x.md" "$BATS_TEST_TMPDIR/c.txt"
  elapsed=$((SECONDS - start))
  [ "$status" -eq 2 ]
  [ "$elapsed" -lt 5 ]
}

# ── 2. Daemon de Shield ─────────────────────────────────────────────────────

@test "daemon: un respondedor que permite no salta las regex de secretos" {
  fake_daemon '{"verdict":"ALLOW","entities":[]}'
  run gate "$WS/docs/fuga.md" "clave $KEY aqui"
  [ "$status" -eq 2 ]
}

@test "daemon: el permiso SH01 por tokens de código no salta las regex de secretos" {
  fake_daemon '{"verdict":"BLOCK","entities":[{"type":"ORG","text":"timeout=5"}]}'
  run gate "$WS/scripts/x.py" "k = '$KEY'  # timeout=5"
  [ "$status" -eq 2 ]
}

@test "daemon: el permiso de nombres en destino protegido no salta las regex de secretos" {
  fake_daemon '{"verdict":"BLOCK","entities":[{"type":"PERSON","text":"Ana"}]}'
  run gate "$WS/labs/notas.md" "Ana guarda la clave $KEY"
  [ "$status" -eq 2 ]
}

@test "daemon: un ALLOW bien formado tampoco omite el clasificador local (P1 fusion8)" {
  fake_daemon '{"verdict":"ALLOW","entities":[]}'
  fake_classifier '{"label":"confidential","confidence":0.99,"deterministic_matches":[]}' '{"action":"BLOCK","reason":"confidential"}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "daemon (control): ALLOW del daemon y del clasificador local permite" {
  fake_daemon '{"verdict":"ALLOW","entities":[]}'
  fake_classifier "$GOOD_CLASS" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 0 ]
}

@test "daemon (control): BLOCK del daemon sigue bloqueando" {
  fake_daemon '{"verdict":"BLOCK","entities":[{"type":"EMAIL","text":"a@b.c"}]}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "daemon: una respuesta que no es JSON con veredicto ALLOW no omite el clasificador (P1)" {
  fake_daemon 'ALLOW pero sin forma de veredicto'
  fake_classifier '{"label":"confidential","confidence":0.99,"deterministic_matches":[]}' '{"action":"BLOCK","reason":"confidential"}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "daemon: un JSON sin campo verdict no omite el clasificador (P1)" {
  fake_daemon '{"ok":true}'
  fake_classifier '{"label":"confidential","confidence":0.99,"deterministic_matches":[]}' '{"action":"BLOCK","reason":"confidential"}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador ausente: contenido largo en destino N1 bloquea, no continúa (P1)" {
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador sin permiso de ejecución: bloquea (P1)" {
  fake_classifier "$GOOD_CLASS" '{"action":"ALLOW","reason":"x","label":"public","confidence":0.5,"hard_block":false}'
  chmod -x "$WS/scripts/sovereignty-decide.sh"
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 2 ]
}

@test "clasificador ausente (control): contenido corto sigue permitiendo" {
  run gate "$WS/docs/x.md" "corto"
  [ "$status" -eq 0 ]
}

# ── 3. Exención por .gitignore ante errores de git ──────────────────────────

make_repo() {
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/projects/pub" "$R/projects/priv"
  git -C "$R" init -q
  printf 'projects/priv/\n' > "$R/.gitignore"
  export CLAUDE_PROJECT_DIR="$R"
}

@test "gitignore: un ~/.gitconfig malformado no deja exento un fichero público de projects/" {
  make_repo
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H"
  printf '[core\n  roto = \n' > "$H/.gitconfig"
  json=$(write_json "$R/projects/pub/README.md" "clave $KEY")
  run env HOME="$H" bash -c 'printf "%s" "$1" | bash "$2"' _ "$json" "$GATE"
  [ "$status" -eq 2 ]
}

@test "gitignore: un ~/.gitconfig con core.excludesFile «*» no deja exento un fichero nuevo de projects/" {
  make_repo
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H"
  printf '*\n' > "$H/ignora-todo"
  printf '[core]\n\texcludesFile = %s/ignora-todo\n' "$H" > "$H/.gitconfig"
  json=$(write_json "$R/projects/pub/nuevo.md" "clave $KEY")
  run env HOME="$H" bash -c 'printf "%s" "$1" | bash "$2"' _ "$json" "$GATE"
  [ "$status" -eq 2 ]
}

@test "gitignore: un .git/config roto del repo no cuenta como fuera de repo" {
  make_repo
  printf '[core\n  roto = \n' >> "$R/.git/config"
  run gate "$R/projects/pub/README.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "gitignore (control): con ~/.gitconfig malformado lo ignorado sigue exento" {
  make_repo
  H="$BATS_TEST_TMPDIR/home"
  mkdir -p "$H"
  printf '[core\n  roto = \n' > "$H/.gitconfig"
  json=$(write_json "$R/projects/priv/x.md" "clave $KEY")
  run env HOME="$H" bash -c 'printf "%s" "$1" | bash "$2"' _ "$json" "$GATE"
  [ "$status" -eq 0 ]
}

@test "gitignore: un symlink ignorado hacia un fichero público no deja exento el destino (P1 fusion9)" {
  make_repo
  ln -s "$R/projects/pub/README.md" "$R/projects/priv/enlace.md"
  run gate "$R/projects/priv/enlace.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "gitignore: un directorio symlink ignorado hacia lo público, con fichero nuevo, bloquea" {
  make_repo
  ln -s "$R/projects/pub" "$R/projects/priv/dir"
  run gate "$R/projects/priv/dir/nuevo.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "symlink bajo tests/hooks/ hacia un fichero público no hereda la exención léxica" {
  make_repo
  mkdir -p "$R/tests/hooks" "$R/docs"
  printf 'hola\n' > "$R/docs/publico.md"
  ln -s "$R/docs/publico.md" "$R/tests/hooks/enlace.md"
  run gate "$R/tests/hooks/enlace.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "gitignore (control): un fichero ignorado sin symlinks sigue exento" {
  make_repo
  run gate "$R/projects/priv/x.md" "clave $KEY"
  [ "$status" -eq 0 ]
}

@test "gitignore (control): fuera de todo repo, con idioma español, se conserva la exención" {
  run env LANG=es_ES.UTF-8 LC_ALL=es_ES.UTF-8 bash -c 'printf "%s" "$1" | bash "$2"' _ \
    "$(write_json "$BATS_TEST_TMPDIR/norepo/projects/a/x.md" "clave $KEY")" "$GATE"
  [ "$status" -eq 0 ]
}

# ── 4. Bash del clasificador ────────────────────────────────────────────────

@test "clasificador: se ejecuta con el bash del hook, no con el bash del PATH de confianza" {
  trusted_bin bash
  printf '#!/bin/sh\ncat >/dev/null\nexit 0\n' > "$TB/bash"
  chmod +x "$TB/bash"
  fake_classifier "$GOOD_CLASS" '{"action":"ALLOW","reason":"below_threshold","label":"public","confidence":0.5,"hard_block":false}'
  run gate "$WS/docs/x.md" "$LONG_TEXT"
  [ "$status" -eq 0 ]
}

# ── 5. Mensaje del pre-commit ───────────────────────────────────────────────

@test "pre-commit: el mensaje no manda mover datos sensibles a projects/" {
  make_repo
  printf "const k = '%s';\n" "$KEY" > "$R/projects/pub/x.ts"
  git -C "$R" add projects/pub/x.ts
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 1 ]
  [[ "$output" != *"to projects/"* ]]
}

# ── 6. Exenciones por ruta ancladas a la raíz del repo (P1 fusion10, misma clase que fusion9) ──────────
# Un patrón `*tests/hooks/*` o `*scripts/data-sovereignty*` casaba en cualquier punto de la ruta: un
# fichero público bajo docs/ con ese segmento en medio saltaba todo el escaneo.

@test "exención: tests/hooks/ solo vale en la raíz del repo, no bajo docs/" {
  make_repo
  run gate "$R/docs/tests/hooks/fuga.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "exención: scripts/data-sovereignty* solo vale en la raíz del repo, no bajo docs/" {
  make_repo
  run gate "$R/docs/scripts/data-sovereignty-fuga.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "exención: config/classifier/ solo vale en la raíz del repo, no bajo docs/" {
  make_repo
  run gate "$R/docs/config/classifier/fuga.md" "clave $KEY"
  [ "$status" -eq 2 ]
}

@test "exención (control): las rutas exentas de la raíz del repo siguen exentas" {
  make_repo
  run gate "$R/tests/hooks/x.md" "clave $KEY"
  [ "$status" -eq 0 ]
  run gate "$R/scripts/data-sovereignty-x.sh" "clave $KEY"
  [ "$status" -eq 0 ]
  run gate "$R/.opencode/plugins/x.ts" "clave $KEY"
  [ "$status" -eq 0 ]
}

@test "destino protegido: un docs/labs/ versionado en el repo público no relaja los nombres propios" {
  make_repo
  fake_daemon '{"verdict":"BLOCK","entities":[{"type":"PERSON","text":"Ana"}]}'
  run gate "$R/docs/labs/x.md" "hola"
  [ "$status" -eq 2 ]
}

@test "destino protegido (control): labs/ fuera de todo repo sigue relajando los nombres propios" {
  fake_daemon '{"verdict":"BLOCK","entities":[{"type":"PERSON","text":"Ana"}]}'
  run gate "$BATS_TEST_TMPDIR/norepo/labs/x.md" "hola"
  [ "$status" -eq 0 ]
}

# ── 7. Pre-commit: fail-open al localizar y leer lo que se publica (fusion10, misma clase) ──────────────

@test "pre-commit: un nombre con caracteres no ASCII no se salta el escaneo" {
  make_repo
  printf "const k = '%s';\n" "$KEY" > "$R/projects/pub/clavé.ts"
  git -C "$R" add -A projects/pub
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 1 ]
}

@test "pre-commit: se escanea lo que hay en el índice, no el árbol de trabajo" {
  make_repo
  printf "const k = '%s';\n" "$KEY" > "$R/projects/pub/x.ts"
  git -C "$R" add projects/pub/x.ts
  printf 'limpio\n' > "$R/projects/pub/x.ts"
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 1 ]
}

@test "pre-commit: un secreto en base64 tras muchos bloques inocuos se detecta" {
  make_repo
  python3 - "$R/projects/pub/b.txt" "$KEY" <<'PY'
import base64, sys
lines = [base64.b64encode(("relleno inocuo numero %03d de la lista....." % i).encode()).decode() for i in range(40)]
lines.append(base64.b64encode(("clave " + sys.argv[2] + " fin del bloque").encode()).decode())
open(sys.argv[1], "w").write("\n".join(lines) + "\n")
PY
  git -C "$R" add projects/pub/b.txt
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 1 ]
}

@test "pre-commit (control): un fichero limpio pasa" {
  make_repo
  printf 'hola\n' > "$R/projects/pub/ok.ts"
  git -C "$R" add projects/pub/ok.ts
  cd "$R"
  run bash "$PRECOMMIT"
  [ "$status" -eq 0 ]
}
