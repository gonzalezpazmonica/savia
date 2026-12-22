#!/usr/bin/env bats
# Auditoría externa de compactación de memoria (2026-12-11): 3 P1 + 5 P2.
# Cada test reproduce la entrada exacta del hallazgo. Todo en BATS_TEST_TMPDIR:
# sin red, sin ~/.savia, sin repos reales.
# SCRIPTS: context-rotation.sh, memory-prune.sh, memory-decay.py,
#          memory-consolidate.py, savia-index.sh

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
  # memory-prune.sh solo acepta almacenes dentro del workspace.
  export PROJECT_ROOT="$T"
  export SAVIA_TEST_MODE=true
}

# Ejecuta python con os.replace roto: una escritura atómica falla sin tocar el origen.
_sitecustomize_replace_roto() {
  mkdir -p "$T/boom"
  cat > "$T/boom/sitecustomize.py" <<'PY'
import os
def _boom(*a, **k):
    raise OSError(28, "disco lleno simulado")
os.replace = _boom
PY
}

# ── P1: context-rotation daily ──────────────────────────────────────────────

_hot_viejo() {
  export MEMORY_DIR="$T/memory"
  mkdir -p "$MEMORY_DIR"
  echo "- [a.md](a.md) — a" > "$MEMORY_DIR/MEMORY.md"
  printf 'contenido valioso de sesion\n' > "$MEMORY_DIR/session-hot.md"
  touch -d '3 days ago' "$MEMORY_DIR/session-hot.md"
}

@test "P1 daily: si cp falla, no se trunca session-hot.md y sale distinto de 0" {
  _hot_viejo
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/cp"; chmod +x "$T/bin/cp"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/context-rotation.sh" daily
  [ "$status" -ne 0 ]
  grep -q 'contenido valioso de sesion' "$MEMORY_DIR/session-hot.md"
}

@test "P1 daily: si cp dice éxito pero no deja copia, no se trunca" {
  _hot_viejo
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nexit 0\n' > "$T/bin/cp"; chmod +x "$T/bin/cp"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/context-rotation.sh" daily
  [ "$status" -ne 0 ]
  grep -q 'contenido valioso de sesion' "$MEMORY_DIR/session-hot.md"
}

@test "P1 daily: camino feliz archiva y trunca" {
  _hot_viejo
  run bash "$REPO_ROOT/scripts/context-rotation.sh" daily
  [ "$status" -eq 0 ]
  ! grep -q 'contenido valioso' "$MEMORY_DIR/session-hot.md"
  grep -rq 'contenido valioso de sesion' "$MEMORY_DIR/archive/sessions"
}

# ── P1: memory-prune alias store/tombstone ──────────────────────────────────

_store_con_podable() {
  F="$T/s.jsonl"
  printf '%s\n' \
    '{"topic_key":"viejo","content":"x","confidence":0.1,"ts":"2020-01-01T00:00:00Z"}' \
    '{"topic_key":"bueno","content":"y","confidence":0.9,"ts":"2020-01-01T00:00:00Z"}' > "$F"
}

@test "P1 prune: --store y --tombstone iguales se rechazan y el almacén queda intacto" {
  _store_con_podable
  before=$(sha256sum "$F")
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$F"
  [ "$status" -eq 2 ]
  [ "$before" = "$(sha256sum "$F")" ]
}

@test "P1 prune: tombstone que es enlace simbólico al almacén se rechaza" {
  _store_con_podable
  ln -s "$F" "$T/t.jsonl"
  before=$(sha256sum "$F")
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/t.jsonl"
  [ "$status" -eq 2 ]
  [ "$before" = "$(sha256sum "$F")" ]
}

@test "P1 prune: tombstone que es enlace duro al almacén se rechaza" {
  _store_con_podable
  ln "$F" "$T/h.jsonl"
  before=$(sha256sum "$F")
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/h.jsonl"
  [ "$status" -eq 2 ]
  [ "$before" = "$(sha256sum "$F")" ]
}

# ── P1: atomicidad ──────────────────────────────────────────────────────────

@test "P1 prune: si falla el reemplazo atómico, el almacén no se toca y sale distinto de 0" {
  _store_con_podable
  _sitecustomize_replace_roto
  before=$(sha256sum "$F")
  PYTHONPATH="$T/boom" run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet \
    --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -ne 0 ]
  [[ "$output" == *"el clasificador falló"* ]]
  [ "$before" = "$(sha256sum "$F")" ]
}

@test "P1 decay: si falla el reemplazo atómico, el almacén no se toca y sale distinto de 0" {
  F="$T/d.jsonl"
  printf '%s\n' '{"topic_key":"a","content":"x","confidence":0.9,"ts":"2020-06-01T00:00:00Z"}' > "$F"
  _sitecustomize_replace_roto
  before=$(sha256sum "$F")
  PYTHONPATH="$T/boom" run python3 "$REPO_ROOT/scripts/memory-decay.py" --store "$F" --quiet
  [ "$status" -ne 0 ]
  [ "$before" = "$(sha256sum "$F")" ]
}

@test "P1 decay: camino feliz sigue reescribiendo el almacén" {
  F="$T/d.jsonl"
  printf '%s\n' '{"topic_key":"a","content":"x","confidence":0.9,"ts":"2024-06-01T00:00:00Z"}' > "$F"
  before=$(sha256sum "$F")
  run python3 "$REPO_ROOT/scripts/memory-decay.py" --store "$F" --quiet
  [ "$status" -eq 0 ]
  [ "$before" != "$(sha256sum "$F")" ]
}

@test "P1 prune: si falla el decaimiento, aborta sin podar" {
  _store_con_podable
  mkdir -p "$T/bin"
  cat > "$T/bin/python3" <<EOF
#!/bin/sh
case "\$1" in *memory-decay.py) exit 1 ;; esac
exec $(command -v python3) "\$@"
EOF
  chmod +x "$T/bin/python3"
  before=$(sha256sum "$F")
  PATH="$T/bin:$PATH" SAVIA_TEST_MODE=false run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet \
    --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -ne 0 ]
  [[ "$output" == *"memory-decay.py falló"* ]]
  [ "$before" = "$(sha256sum "$F")" ]
  [ ! -s "$T/tomb.jsonl" ]
}

# ── P2 bloqueante: protección por tipo y origen ─────────────────────────────

@test "P2 prune: feedback antiguo sin tier no se poda" {
  F="$T/s.jsonl"
  printf '%s\n' '{"type":"feedback","topic_key":"fb","content":"regla de la operadora","confidence":0.1,"ts":"2000-01-01"}' > "$F"
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -eq 0 ]
  grep -q 'regla de la operadora' "$F"
  [ ! -s "$T/tomb.jsonl" ]
}

@test "P2 prune: decisión y origin owner antiguos no se podan" {
  F="$T/s.jsonl"
  printf '%s\n' \
    '{"type":"decision","topic_key":"d","content":"decision firmada","confidence":0.1,"ts":"2000-01-01"}' \
    '{"origin":"owner","topic_key":"o","content":"dato de la operadora","confidence":0.1,"ts":"2000-01-01"}' > "$F"
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -eq 0 ]
  grep -q 'decision firmada' "$F"
  grep -q 'dato de la operadora' "$F"
  [ ! -s "$T/tomb.jsonl" ]
}

@test "P2 prune: entrada sin tipo ni origen sigue podándose" {
  _store_con_podable
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -eq 0 ]
  ! grep -q '"viejo"' "$F"
  grep -q '"viejo"' "$T/tomb.jsonl"
}

# ── P2: fallos del clasificador ─────────────────────────────────────────────

@test "P2 prune: si el clasificador falla, sale distinto de 0 y no toca el almacén" {
  _store_con_podable
  mkdir -p "$T/bin"
  cat > "$T/bin/python3" <<EOF
#!/bin/sh
[ "\$1" = "-" ] && exit 1
exec $(command -v python3) "\$@"
EOF
  chmod +x "$T/bin/python3"
  before=$(sha256sum "$F")
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet \
    --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -ne 0 ]
  [[ "$output" == *"el clasificador falló"* ]]
  [ "$before" = "$(sha256sum "$F")" ]
}

@test "P2 prune: una línea JSON que no es objeto se conserva sin romper el clasificador" {
  F="$T/s.jsonl"
  printf '%s\n' '[]' '{"topic_key":"viejo","content":"x","confidence":0.1,"ts":"2020-01-01T00:00:00Z"}' > "$F"
  run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet --store "$F" --tombstone "$T/tomb.jsonl"
  [ "$status" -eq 0 ]
  grep -qx '\[\]' "$F"
  grep -q '"viejo"' "$T/tomb.jsonl"
}

# ── P2 bloqueante: límite mensual ───────────────────────────────────────────

_grande() { # nombre, frontmatter extra
  { printf -- '---\nname: %s\n%b---\n' "$1" "$2"; head -c 30000 /dev/zero | tr '\0' 'x'; echo; } > "$MEMORY_DIR/$1.md"
  touch -d '90 days ago' "$MEMORY_DIR/$1.md"
  echo "- [$1]($1.md) — $1" >> "$MEMORY_DIR/MEMORY.md"
}

@test "P2 monthly: no archiva decisiones ni entradas de origen owner por antigüedad" {
  export MEMORY_DIR="$T/memory"; mkdir -p "$MEMORY_DIR"; : > "$MEMORY_DIR/MEMORY.md"
  _grande dec 'type: decision\n'
  _grande own 'type: project\norigin: owner\n'
  _grande pin 'type: project\npinned: true\n'
  run bash "$REPO_ROOT/scripts/context-rotation.sh" monthly
  [ -f "$MEMORY_DIR/dec.md" ]
  [ -f "$MEMORY_DIR/own.md" ]
  [ -f "$MEMORY_DIR/pin.md" ]
  grep -q 'dec.md' "$MEMORY_DIR/MEMORY.md"
  grep -q 'own.md' "$MEMORY_DIR/MEMORY.md"
}

@test "P2 monthly: una entrada project normal sigue archivándose por antigüedad" {
  export MEMORY_DIR="$T/memory"; mkdir -p "$MEMORY_DIR"; : > "$MEMORY_DIR/MEMORY.md"
  _grande vieja 'type: project\n'
  run bash "$REPO_ROOT/scripts/context-rotation.sh" monthly
  [ ! -f "$MEMORY_DIR/vieja.md" ]
  [ -f "$MEMORY_DIR/archive/retired/vieja.md" ]
}

# ── P2: consolidación ───────────────────────────────────────────────────────

_arbol_consolidate() {
  mkdir -p "$T/tree/scripts" "$T/tree/.claude/external-memory/auto"
  cp "$REPO_ROOT/scripts/memory-consolidate.py" "$T/tree/scripts/"
  printf '%s\n' '<!-- ENTRIES_START -->' "$1" '<!-- ENTRIES_END -->' \
    > "$T/tree/.claude/external-memory/auto/MEMORY.md"
}

@test "P2 consolidate: 'split' en una decisión real no la clasifica como prueba" {
  _arbol_consolidate '- decision: We split the migration after validating dual writes [decision/migration]'
  run python3 "$T/tree/scripts/memory-consolidate.py" --apply
  [ "$status" -eq 0 ]
  grep -q 'We split the migration' "$T/tree/.claude/external-memory/auto/MEMORY.md"
}

@test "P2 consolidate: una entrada de prueba explícita sigue eliminándose" {
  _arbol_consolidate '- decision: Test decision foo bar baz qux quux long enough [t/x]'
  run python3 "$T/tree/scripts/memory-consolidate.py" --apply
  [ "$status" -eq 0 ]
  ! grep -q 'Test decision' "$T/tree/.claude/external-memory/auto/MEMORY.md"
}

# ── P2: index compact ───────────────────────────────────────────────────────

_repo_indice() {
  R="$T/repo"
  git init -q -b main "$R"
  git -C "$R" config user.email t@t; git -C "$R" config user.name t
  mkdir -p "$R/.savia-index"
  printf '# Index: profiles\nana\tv1\nluis\tv1\nana\tv2\n' > "$R/.savia-index/profiles.idx"
  git -C "$R" add -A; git -C "$R" commit -q -m init
}

@test "P2 index compact: elimina claves duplicadas y cuenta lo eliminado" {
  _repo_indice
  run bash "$REPO_ROOT/scripts/savia-index.sh" compact "$R" profiles
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed 1"* ]]
  run git -C "$R" show main:.savia-index/profiles.idx
  [ "$(printf '%s\n' "$output" | grep -c '^ana')" -eq 1 ]
  [[ "$output" == *$'ana\tv2'* ]]
}

@test "P2 index compact: índice inexistente devuelve error, no éxito" {
  _repo_indice
  run bash "$REPO_ROOT/scripts/savia-index.sh" compact "$R" nada
  [ "$status" -ne 0 ]
}

# ── Revisión r1 ─────────────────────────────────────────────────────────────

@test "r1 P1 /index-compact: el comando pasa repo e índice a savia-index.sh compact" {
  run grep -E 'savia-index\.sh compact +"?\$?\{?(REPO|repo)[A-Za-z_}"]* +\{?(tipo|indice|index)' "$REPO_ROOT/.claude/commands/index-compact.md"
  [ "$status" -eq 0 ]
  run grep -E 'savia-index\.sh compact \{tipo\}' "$REPO_ROOT/.claude/commands/index-compact.md"
  [ "$status" -ne 0 ]
}

@test "r1 P2 daily: si cp falla a medias no queda copia parcial en archive/sessions" {
  _hot_viejo
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nhead -c 3 "$1" > "$2"\nexit 1\n' > "$T/bin/cp"; chmod +x "$T/bin/cp"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/context-rotation.sh" daily
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$MEMORY_DIR/archive/sessions")" ]
  grep -q 'contenido valioso de sesion' "$MEMORY_DIR/session-hot.md"
}

# ── r2 P1: el reemplazo atómico conserva el modo del almacén ────────────────

@test "r2 P1 decay: un almacén 0600 sigue en 0600 tras reescribirlo" {
  F="$T/d.jsonl"
  printf '%s\n' '{"topic_key":"a","content":"x","confidence":0.9,"ts":"2024-06-01T00:00:00Z"}' > "$F"
  chmod 600 "$F"
  before=$(sha256sum "$F")
  ( umask 022; run python3 "$REPO_ROOT/scripts/memory-decay.py" --store "$F" --quiet
    [ "$status" -eq 0 ] )
  [ "$before" != "$(sha256sum "$F")" ]
  [ "$(stat -c %a "$F")" = "600" ]
}

@test "r2 P1 prune --apply: un almacén 0600 sigue en 0600 tras podar" {
  _store_con_podable
  chmod 600 "$F"
  ( umask 022; run bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --quiet \
      --store "$F" --tombstone "$T/tomb.jsonl"
    [ "$status" -eq 0 ] )
  [ "$(stat -c %a "$F")" = "600" ]
}
