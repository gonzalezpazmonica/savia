#!/usr/bin/env bats
# Auditoría externa aud3 (2026-12-14): restauración que pisa, verify sin
# referencia, copia legible por todos, enlaces como raíz. Todo en tmp.

SCRIPT="$BATS_TEST_DIRNAME/../scripts/memvid-backup.py"

setup() {
  T="$(mktemp -d)"
  mkdir -p "$T/src/sub"
  echo "uno" > "$T/src/e1.md"
  echo "anidado" > "$T/src/sub/n.md"
}

teardown() {
  rm -rf "$T"
}

@test "pack deja el archivo con permisos 0600" {
  umask 022
  python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json >/dev/null
  [ "$(stat -c %a "$T/b.tgz")" = "600" ]
}

@test "restore rechaza pisar un fichero existente y no lo modifica" {
  python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json >/dev/null
  mkdir -p "$T/out/src"
  echo "MAS RECIENTE" > "$T/out/src/e1.md"
  run python3 "$SCRIPT" restore --src "$T/b.tgz" --out "$T/out" --json
  [ "$status" -ne 0 ]
  [ "$(cat "$T/out/src/e1.md")" = "MAS RECIENTE" ]
}

@test "restore en destino nuevo sigue funcionando" {
  python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json >/dev/null
  run python3 "$SCRIPT" restore --src "$T/b.tgz" --out "$T/nuevo" --json
  [ "$status" -eq 0 ]
  [ "$(cat "$T/nuevo/src/e1.md")" = "uno" ]
}

@test "pack con raiz enlace simbolico se rechaza" {
  ln -s "$T/src" "$T/enlace"
  run python3 "$SCRIPT" pack --src "$T/enlace" --out "$T/b.tgz" --json
  [ "$status" -ne 0 ]
}

@test "pack de directorio vacio se rechaza" {
  mkdir "$T/vacio"
  run python3 "$SCRIPT" pack --src "$T/vacio" --out "$T/b.tgz" --json
  [ "$status" -ne 0 ]
}

@test "pack escribe sidecar sha256 y verify lo contrasta" {
  python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json >/dev/null
  [ -f "$T/b.tgz.sha256" ]
  run python3 "$SCRIPT" verify --src "$T/b.tgz" --json
  [ "$status" -eq 0 ]
}

@test "verify rechaza contenido alterado frente al sidecar" {
  python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json >/dev/null
  mkdir "$T/otro"; echo x > "$T/otro/f"
  tar czf "$T/b.tgz" -C "$T" otro
  run python3 "$SCRIPT" verify --src "$T/b.tgz" --json
  [ "$status" -ne 0 ]
}

@test "verify rechaza archivo sin sidecar" {
  tar czf "$T/s.tgz" -C "$T" src
  run python3 "$SCRIPT" verify --src "$T/s.tgz" --json
  [ "$status" -ne 0 ]
}

@test "verify rechaza archivo sin ficheros (solo directorio)" {
  mkdir "$T/d"
  tar czf "$T/d.tgz" -C "$T" d
  sha256sum "$T/d.tgz" | cut -d' ' -f1 > "$T/d.tgz.sha256"
  run python3 "$SCRIPT" verify --src "$T/d.tgz" --json
  [ "$status" -ne 0 ]
}

@test "pack declara en JSON que el archivo NO esta cifrado (aud3 r1 P1)" {
  run python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"encrypted": false'* ]]
  [[ "$output" == *"warning"* ]]
}

@test "pack en modo texto tambien declara encrypted: False (aud3 r1 P1)" {
  run python3 "$SCRIPT" pack --src "$T/src" --out "$T/b.tgz"
  [ "$status" -eq 0 ]
  [[ "$output" == *"encrypted: False"* ]]
}

@test "SKILL memvid documenta sidecar .sha256, migracion y falta de cifrado (aud3 r1 P2)" {
  S="$BATS_TEST_DIRNAME/../.claude/skills/memvid-backup/SKILL.md"
  grep -q '\.sha256' "$S"
  grep -qi 'sin cifrar' "$S"
  grep -qi 'migraci' "$S"
}

@test "CHANGELOG declara diferidos: cifrado de memvid y restore del export cifrado (aud3 r1)" {
  C="$BATS_TEST_DIRNAME/../CHANGELOG.d/20261216-rehacer-aud3-backup-rescate.md"
  grep -qi 'memvid.*sin cifrar' "$C"
  grep -qi 'export cifrado' "$C"
}
