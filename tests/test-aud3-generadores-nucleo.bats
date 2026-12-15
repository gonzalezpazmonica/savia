#!/usr/bin/env bats
# Auditoría externa aud3 de los generadores del núcleo (critical-facts, savia-core,
# medidor de contexto): cada hallazgo con la entrada exacta que lo reproduce.
# Todo ocurre en directorios temporales; ningún test toca ~/.savia ni la red.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GUARD="${AUD3_GUARD:-$REPO/scripts/validate-critical-facts-cap.sh}"
  GENCF="$REPO/scripts/generate-critical-facts.sh"
  GENCORE="$REPO/scripts/generate-savia-core.py"
  T="$BATS_TEST_TMPDIR"
}

# Árbol de arranque mínimo y limpio, con git para que el medidor funcione.
tree() {
  local d="$1"
  mkdir -p "$d/docs" "$d/.claude/profiles/savia-x"
  printf '# W\n@docs/critical-facts.md\n' > "$d/CLAUDE.md"
  cp "$REPO/docs/critical-facts.md" "$d/docs/critical-facts.md"
  git -C "$d" init -q 2>/dev/null
}

# PATH sin una herramienta concreta.
path_without() {
  local d="$T/bin-$1" t; mkdir -p "$d"
  for t in awk bash cat cut dirname basename git grep head mktemp rm sed sort wc cmp diff mv tr python3 env ls; do
    [[ "$t" == "$1" ]] || ln -sf "$(command -v "$t")" "$d/$t"
  done
  echo "$d"
}

# ── P1: importaciones anidadas de critical-facts.md ──────────────────────────

@test "P1: ruta personal en una nota importada desde critical-facts.md falla clean-clone" {
  tree "$T/t"
  printf '\n@docs/nota.md\n' >> "$T/t/docs/critical-facts.md"
  echo "ruta sintética /home/zzfixture/secreto" > "$T/t/docs/nota.md"
  run bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/nota.md"* ]]
}

@test "P1: referencia en prosa (mitad de línea) también se recorre" {
  tree "$T/t"
  printf '\nVer también @docs/nota.md para el detalle.\n' >> "$T/t/docs/critical-facts.md"
  echo "ruta sintética /home/zzfixture/secreto" > "$T/t/docs/nota.md"
  run bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/nota.md"* ]]
}

@test "P1: una referencia dentro de un bloque de código no se recorre" {
  tree "$T/t"
  printf '\n```\n@docs/nota.md\n```\n' >> "$T/t/docs/critical-facts.md"
  echo "ruta sintética /home/zzfixture/secreto" > "$T/t/docs/nota.md"
  run bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -eq 0 ]
}

@test "P1: import con nombre Unicode (@docs/niño.md) también se recorre" {
  tree "$T/t"
  printf '\n@docs/niño.md\n' >> "$T/t/docs/critical-facts.md"
  echo "ruta sintética /home/zzfixture/secreto" > "$T/t/docs/niño.md"
  run bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -eq 1 ]
  [[ "$output" == *"niño.md"* ]]
}

# ── P2 bloqueante: cierre duplicado en savia-core ────────────────────────────

core_root() {
  R="$T/core"
  mkdir -p "$R/.claude/profiles" "$R/docs/rules/domain"
  cp "$REPO/.claude/profiles/savia.md" "$R/.claude/profiles/"
  for f in radical-honesty caveman-default autonomous-safety savia-core; do
    cp "$REPO/docs/rules/domain/$f.md" "$R/docs/rules/domain/"
  done
  cp "$REPO/CLAUDE.md" "$R/CLAUDE.md"
}

@test "P2: cierre duplicado tras la primera prohibición se rechaza sin escribir" {
  core_root
  F="$R/docs/rules/domain/radical-honesty.md"
  n=$(grep -n '^1\. \*\*No filler' "$F" | head -1 | cut -d: -f1)
  sed -i "${n}a <!-- /savia-core:prohibiciones -->" "$F"
  before="$(sha256sum "$R/docs/rules/domain/savia-core.md")"
  run env SAVIA_CORE_ROOT="$R" python3 "$GENCORE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"prohibiciones"* ]]
  [ "$before" = "$(sha256sum "$R/docs/rules/domain/savia-core.md")" ]
  run env SAVIA_CORE_ROOT="$R" python3 "$GENCORE" --check
  [ "$status" -eq 1 ]
}

@test "P2: cierre que precede a la apertura se rechaza" {
  core_root
  F="$R/docs/rules/domain/radical-honesty.md"
  n=$(grep -n '<!-- savia-core:obligaciones -->' "$F" | head -1 | cut -d: -f1)
  sed -i "${n}i <!-- /savia-core:obligaciones -->" "$F"
  run env SAVIA_CORE_ROOT="$R" python3 "$GENCORE" --check
  [ "$status" -eq 1 ]
}

# ── P2: destino enlazado ─────────────────────────────────────────────────────

@test "P2: el generador no escribe a través de un enlace simbólico" {
  core_root
  echo "12345" > "$T/objetivo.txt"
  rm "$R/docs/rules/domain/savia-core.md"
  ln -s "$T/objetivo.txt" "$R/docs/rules/domain/savia-core.md"
  run env SAVIA_CORE_ROOT="$R" python3 "$GENCORE"
  [ "$status" -eq 1 ]
  [ "$(cat "$T/objetivo.txt")" = "12345" ]
}

# ── P2: integridad de critical-facts.md ──────────────────────────────────────

cf_ws() { mkdir -p "$T/ws/docs"; cp "$REPO/docs/critical-facts.md" "$T/ws/docs/"; }

@test "P2: sin marcador END el generador se niega y conserva el fichero" {
  cf_ws
  sed -i '/CRITICAL_FACTS_END/d' "$T/ws/docs/critical-facts.md"
  before="$(sha256sum "$T/ws/docs/critical-facts.md" | cut -d' ' -f1)"
  run bash -c "cd '$T/ws' && bash '$GENCF'"
  [ "$status" -ne 0 ]
  [ "$before" = "$(sha256sum "$T/ws/docs/critical-facts.md" | cut -d' ' -f1)" ]
}

@test "P2: sin marcador END --check devuelve error" {
  cf_ws
  sed -i '/CRITICAL_FACTS_END/d' "$T/ws/docs/critical-facts.md"
  run bash -c "cd '$T/ws' && bash '$GENCF' --check"
  [ "$status" -ne 0 ]
}

@test "P2: dos START en la misma línea se rechazan en generador y validador" {
  cf_ws
  sed -i 's#<!-- CRITICAL_FACTS_START -->#<!-- CRITICAL_FACTS_START --><!-- CRITICAL_FACTS_START -->#' "$T/ws/docs/critical-facts.md"
  run bash -c "cd '$T/ws' && bash '$GENCF' --check"
  [ "$status" -ne 0 ]
  run bash "$GUARD" "$T/ws/docs/critical-facts.md"
  [ "$status" -eq 1 ]
}

# ── P2: errores de generación ignorados ──────────────────────────────────────

@test "P2: sin fichero de entrada el generador falla y no crea un documento vacío" {
  mkdir -p "$T/ws/docs"
  run bash -c "cd '$T/ws' && bash '$GENCF'"
  [ "$status" -ne 0 ]
  [ ! -s "$T/ws/docs/critical-facts.md" ]
  [[ "$output" != *"Regenerated"* ]]
}

@test "P2: si no se puede reemplazar el destino no se anuncia éxito" {
  cf_ws
  sed -i 's/Tono/Tonos/' "$T/ws/docs/critical-facts.md"
  chmod a-w "$T/ws/docs"
  run bash -c "cd '$T/ws' && bash '$GENCF'"
  chmod u+w "$T/ws/docs"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Regenerated"* ]]
}

# ── P2: tope de tokens abierto ante errores ──────────────────────────────────

words_file() {
  { echo "<!-- CRITICAL_FACTS_START -->"; for i in $(seq 1 "$1"); do echo -n "w$i "; done; echo; echo "<!-- CRITICAL_FACTS_END -->"; } > "$2"
}

@test "P2: sin wc el tope falla en vez de dar éxito con cero tokens" {
  words_file 10 "$T/a.md"
  run env PATH="$(path_without wc)" bash "$GUARD" "$T/a.md"
  [ "$status" -ne 0 ]
}

@test "P2: sin awk el tope falla en vez de dar éxito" {
  words_file 10 "$T/a.md"
  run env PATH="$(path_without awk)" bash "$GUARD" "$T/a.md"
  [ "$status" -ne 0 ]
}

@test "P2: un tope con cero a la izquierda (08) se lee en decimal" {
  words_file 200 "$T/a.md"
  run env CRITICAL_FACTS_TOKEN_CAP=08 bash "$GUARD" "$T/a.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cap=8"* ]]
}

# ── P2: privacidad ante herramientas ausentes ────────────────────────────────

@test "P2: sin sed el clean-clone no da PASS (ruta personal sintética)" {
  tree "$T/t"
  echo 'ruta sintética /home/zzfixture/dato' >> "$T/t/docs/critical-facts.md"
  run env PATH="$(path_without sed)" bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}

@test "P2: sin grep el clean-clone no da PASS" {
  tree "$T/t"
  mkdir -p "$T/t/.claude/profiles/users/zz-fixture"
  echo '- **Usuario activo**: zz-fixture' >> "$T/t/docs/critical-facts.md"
  run env PATH="$(path_without grep)" bash "$GUARD" --clean-clone --root "$T/t"
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}
