#!/usr/bin/env bats
# tests/test-repeat-tool-guard-privacy.bats — el contador de repeticiones no guarda órdenes en claro.
# Ref: docs/specs/SE-445-autonomous-execution-safeguards.spec.md
# Datos inventados; HOME y estado en el directorio temporal del test.

setup() {
  set -uo pipefail
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GUARD="$REAL_ROOT/scripts/repeat-tool-guard.py"
  export HOME="$BATS_TEST_TMPDIR/home"
  unset SAVIA_GUARD_BLOCKS_KEY
  ST="$BATS_TEST_TMPDIR/out/loop-guard"
  TOKEN="tok-inventado-7f3a9c"
  CMD="{\"command\":\"deploy --key $TOKEN\"}"
  mkdir -p "$HOME"
}

teardown() {
  chmod -R u+rwx "$BATS_TEST_TMPDIR" 2>/dev/null || true
}

pre() { # session [args]
  local args="$CMD"
  [ "$#" -ge 2 ] && args="$2"
  python3 "$GUARD" --mode pre --session "$1" --tool Bash --args "$args" --state-dir "$ST"
}
post() { python3 "$GUARD" --session "$1" --tool Bash --args "$CMD" --turn t1 --state-dir "$ST"; }

verdicts() { # session args... → P (pasa) o B (bloquea) por llamada
  local s="$1" a out=""; shift
  for a in "$@"; do
    if pre "$s" "$a" >/dev/null 2>&1; then out+=P; else out+=B; fi
  done
  echo "$out"
}

no_leak() { # ni el token ni la orden en ningún fichero del estado
  if grep -rqaF -e "$TOKEN" -e "deploy --key" "$ST"; then return 1; fi
}

mode_of() { stat -c %a "$1"; }

legacy() { # fichero count → estado del formato antiguo (orden en claro, 664)
  mkdir -p "$ST"
  python3 - "$1" "$2" "$CMD" <<'PY'
import json, sys, time
path, count, cmd = sys.argv[1], int(sys.argv[2]), sys.argv[3]
canon = json.dumps(json.loads(cmd), sort_keys=True, separators=(",", ":"))
chain = {"tool": "Bash", "canonical": canon, "count": count, "ts": time.time()}
json.dump({"-": chain, "otro-agente": dict(chain)}, open(path, "w"))
PY
  chmod 664 "$1"; chmod 775 "$ST"
}

@test "modo pre: ni la orden ni el token quedan en el estado" {
  pre s1; pre s1
  run pre s1
  [ "$status" -eq 2 ]
  no_leak
}

@test "modo post: ni la orden ni el token quedan en el estado" {
  post s2; post s2; post s2
  no_leak
}

@test "block: el mensaje de bloqueo no cita la orden (es lo que el plugin copia a su registro)" {
  pre s3; pre s3
  run pre s3
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOQUEADO"* && "$output" == *"Handback"* ]]
  [[ "$output" != *"$TOKEN"* && "$output" != *"deploy --key"* ]]
}

@test "lo guardado es un HMAC con la clave local, no un hash sin clave" {
  pre s4
  [ "$(mode_of "$HOME/.savia/guard-blocks.key")" = "600" ]
  python3 - "$ST/s4.pre.json" "$HOME/.savia/guard-blocks.key" "$CMD" <<'PY'
import hashlib, hmac, json, sys
state, key = json.load(open(sys.argv[1])), open(sys.argv[2]).read().strip().encode()
canon = json.dumps({"command": json.loads(sys.argv[3])["command"]}, sort_keys=True, separators=(",", ":"))
assert state["-"]["fp"] == hmac.new(key, canon.encode(), hashlib.sha256).hexdigest(), state
assert state["-"]["fp"] != hashlib.sha256(canon.encode()).hexdigest()
PY
}

@test "directorio 700 y ficheros 600 al nacer, con umask 002" {
  umask 002
  pre s5; post s5
  [ "$(mode_of "$ST")" = "700" ]
  [ -f "$ST/s5.pre.lock" ]
  for f in "$ST"/*; do [ "$(mode_of "$f")" = "600" ]; done
}

@test "los ya existentes con permisos abiertos se cierran al escribir" {
  legacy "$ST/s6.pre.json" 1
  echo '{}' > "$ST/vieja.json"; : > "$ST/s6.pre.lock"
  chmod 664 "$ST/vieja.json" "$ST/s6.pre.lock"
  pre s6
  [ "$(mode_of "$ST")" = "700" ]
  for f in "$ST"/*; do [ "$(mode_of "$f")" = "600" ]; done
}

@test "reject symlink: no escribe a través del lock" {
  mkdir -p "$ST"; echo intacto > "$BATS_TEST_TMPDIR/diana"
  ln -s "$BATS_TEST_TMPDIR/diana" "$ST/s7.pre.lock"
  run pre s7
  [ "$status" -eq 2 ]
  [ "$(cat "$BATS_TEST_TMPDIR/diana")" = "intacto" ]
}

@test "reject symlink: ni temporal ni estado" {
  mkdir -p "$ST"; echo '{}' > "$BATS_TEST_TMPDIR/diana"
  ln -s "$BATS_TEST_TMPDIR/diana" "$ST/s8.pre.json.tmp"
  ln -s "$BATS_TEST_TMPDIR/diana" "$ST/s8.pre.json"
  pre s8
  [ "$(cat "$BATS_TEST_TMPDIR/diana")" = "{}" ]
  [ ! -L "$ST/s8.pre.json" ]
}

@test "reject symlink: directorio de estado" {
  mkdir -p "$BATS_TEST_TMPDIR/ajeno" "$(dirname "$ST")"
  ln -s "$BATS_TEST_TMPDIR/ajeno" "$ST"
  run pre s9
  [ "$status" -eq 2 ]
  post s9
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/ajeno")" ]
}

@test "secuencias: el veredicto es el de siempre" {
  a='{"command":"ls /tmp"}'; b='{"command":"pwd"}'
  [ "$(verdicts q1 "$a" "$a" "$a" "$a")" = "PPBB" ]
  [ "$(verdicts q2 "$a" "$a" "$b" "$a" "$a" "$a")" = "PPPPPB" ]
  [ "$(verdicts q3 '{"command":"ls  /tmp","description":"x"}' '{"command":"ls /tmp "}' '{"command":"ls /tmp","timeout":9}')" = "PPB" ]
  [ "$(verdicts q4 "" "" "")" = "PPB" ]
  out=""
  for s in qa qb qa qb qa qb; do out+="$(verdicts "$s" "$a")"; done
  [ "$out" = "PPPPBB" ]
}

@test "missing state: la cadena empieza de cero y vuelve a bloquear" {
  pre e1; pre e1
  unlink "$ST/e1.pre.json"
  [ "$(verdicts e1 "$CMD" "$CMD" "$CMD")" = "PPB" ]
}

@test "invalid state: igual que antes (JSON roto reinicia, forma inválida bloquea)" {
  mkdir -p "$ST"; echo '{{ roto' > "$ST/e2.pre.json"
  [ "$(verdicts e2 "$CMD" "$CMD" "$CMD")" = "PPB" ]
  echo '[1]' > "$ST/e3.pre.json"
  run pre e3
  [ "$status" -eq 2 ]
}

@test "error al escribir el estado (boundary de permisos): bloquea y no repara permisos de propietaria" {
  [ "$(id -u)" -ne 0 ] || skip "root escribe igualmente"
  mkdir -p "$ST"; chmod 500 "$ST"
  run pre e4
  [ "$status" -eq 2 ]
  [ "$(mode_of "$ST")" = "500" ]
}

@test "missing key: clave local borrada entre llamadas: la tercera idéntica sigue bloqueada" {
  pre k1; pre k1
  unlink "$HOME/.savia/guard-blocks.key"
  run pre k1
  [ "$status" -eq 2 ]
  no_leak
}

@test "invalid key: usa una clave propia del estado y el veredicto no cambia" {
  mkdir -p "$HOME/.savia"; echo corta > "$HOME/.savia/guard-blocks.key"
  chmod 600 "$HOME/.savia/guard-blocks.key"
  [ "$(verdicts k2 "$CMD" '{"command":"pwd"}' "$CMD" "$CMD" "$CMD")" = "PPPPB" ]
  [ "$(mode_of "$ST/.key")" = "600" ]
  no_leak
}

@test "sin ninguna clave: no guarda nada de la orden y frena antes, nunca después" {
  mkdir -p "$HOME/.savia" "$ST"; echo corta > "$HOME/.savia/guard-blocks.key"
  echo corta > "$ST/.key"; chmod 600 "$HOME/.savia/guard-blocks.key" "$ST/.key"
  [ "$(verdicts k3 "$CMD" '{"command":"pwd"}' '{"command":"id"}')" = "PPB" ]
  no_leak
  python3 -c "import json; assert 'fp' not in json.load(open('$ST/k3.pre.json'))['-']"
}

@test "formato antiguo: la tercera idéntica se bloquea y la orden desaparece" {
  legacy "$ST/m1.pre.json" 2
  run pre m1
  [ "$status" -eq 2 ]
  no_leak
}

@test "formato antiguo: una llamada distinta no se bloquea" {
  legacy "$ST/m2.pre.json" 2
  run pre m2 '{"command":"pwd"}'
  [ "$status" -eq 0 ]
  no_leak
}

@test "formato antiguo en modo post: la cuenta sigue" {
  mkdir -p "$ST"
  python3 - "$ST/m3.json" "$CMD" <<'PY'
import json, sys
canon = json.dumps(json.loads(sys.argv[2]), sort_keys=True, separators=(",", ":"))
json.dump({"m3:::t1": {"turn": "t1", "tool": "Bash", "canonical": canon, "count": 2}}, open(sys.argv[1], "w"))
PY
  run post m3
  [[ "$output" == *"repeating the exact same tool call"* ]]
  no_leak
}

@test "una llamada recorre el directorio de estado una sola vez, en pre y en post" {
  pre w1; post w1
  python3 - "$GUARD" "$ST" <<'PY'
import os, runpy, sys
guard, st = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.dirname(guard))
real, seen = os.scandir, []
os.scandir = lambda p=".": (seen.append(os.fspath(p)), real(p))[1]
for extra in (["--mode", "pre"], ["--turn", "t1"]):
    seen.clear()
    sys.argv = [guard, "--session", "w1", "--tool", "Read", "--args", "{}", "--state-dir", st, *extra]
    assert runpy.run_path(guard)["main"]() == 0
    assert seen.count(st) == 1, (extra, seen)
PY
}

@test "empty args y directorio nonexistent: nace cerrado y la tercera bloquea" {
  [ ! -e "$ST" ]
  [ "$(verdicts z1 "" "" "")" = "PPB" ]
  [ "$(mode_of "$ST")" = "700" ]
}

idle() { touch -d '2 hours ago' "$@"; } # fichero sin escrituras recientes: su sesión ya no lo usa

scrub_in_order() { # ficheros… → la limpieza, en ese orden
  python3 -c 'import runpy, sys
runpy.run_path(sys.argv[1])["scrub_idle"](sys.argv[2:], b"k" * 32)' "$GUARD" "$@"
}

@test "estados antiguos inactivos de otras sesiones: pierden la orden al escribir otra, sin borrarse" {
  legacy "$ST/o1.pre.json" 2
  cp "$ST/o1.pre.json" "$ST/o2.json"; cp "$ST/o1.pre.json" "$ST/o3.pre.json.tmp"
  idle "$ST/o1.pre.json" "$ST/o2.json" "$ST/o3.pre.json.tmp"
  before="$(stat -c %Y "$ST/o1.pre.json")"
  pre otra
  no_leak
  [ -f "$ST/o2.json" ] && [ -f "$ST/o3.pre.json.tmp" ]
  [ "$(stat -c %Y "$ST/o1.pre.json")" = "$before" ]
  python3 - "$ST/o1.pre.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert sorted(s) == ["-", "otro-agente"] and all(c["count"] == 2 and c["tool"] == "Bash" and c["fp"] for c in s.values()), s
PY
}

@test "estado antiguo inactivo convertido: con ventana vigente su tercera llamada sigue bloqueada" {
  legacy "$ST/o4.pre.json" 2; idle "$ST/o4.pre.json"
  post otra
  no_leak
  run pre o4
  [ "$status" -eq 2 ]
}

@test "boundary: estado de otra sesión recién escrito (en uso) no se altera" {
  legacy "$ST/u1.pre.json" 1
  before="$(sha256sum < "$ST/u1.pre.json")"
  pre otra
  [ "$(sha256sum < "$ST/u1.pre.json")" = "$before" ]
}

@test "boundary: estado de otra sesión con su bloqueo tomado no se altera ni frena a quien escribe" {
  legacy "$ST/u2.pre.json" 1; idle "$ST/u2.pre.json"
  before="$(sha256sum < "$ST/u2.pre.json")"
  run timeout 20 flock "$ST/u2.pre.lock" python3 "$GUARD" --mode pre --session otra --tool Bash --args "$CMD" --state-dir "$ST"
  [ "$status" -eq 0 ]
  [ "$(sha256sum < "$ST/u2.pre.json")" = "$before" ]
}

@test "error en un estado ajeno (JSON roto, forma inválida, enlace): intacto y sin cambiar el veredicto" {
  mkdir -p "$ST"
  echo '{{ "canonical"' > "$ST/r1.json"; echo '["canonical"]' > "$ST/r2.json"
  legacy "$BATS_TEST_TMPDIR/diana" 1; ln -s "$BATS_TEST_TMPDIR/diana" "$ST/r3.json"
  idle "$ST/r1.json" "$ST/r2.json" "$BATS_TEST_TMPDIR/diana"
  before="$(cat "$ST/r1.json" "$ST/r2.json" "$BATS_TEST_TMPDIR/diana")"
  [ "$(verdicts otra "$CMD" "$CMD" "$CMD")" = "PPB" ]
  [ "$(cat "$ST/r1.json" "$ST/r2.json" "$BATS_TEST_TMPDIR/diana")" = "$before" ]
}

@test "boundary: un resto del temporal de nombre fijo no impide guardar; veredictos de siempre" {
  a='{"command":"ls /tmp"}'; b='{"command":"pwd"}'; c='{"command":"id"}'
  mkdir -p "$ST"
  mkdir "$ST/t1.pre.json.tmp"
  : > "$ST/t2.pre.json.tmp"; chmod 400 "$ST/t2.pre.json.tmp"
  ln -s "$BATS_TEST_TMPDIR/no/existe" "$ST/t3.pre.json.tmp"
  for s in t1 t2 t3; do
    [ "$(verdicts "$s" "$a" "$a" "$a" "$a" "$b" "$c")" = "PPBBPP" ]
  done
}

@test "invalid bytes en unos argumentos que no son JSON: bloquea a la tercera, no desde la primera" {
  a=$'x\xff'
  [ "$(verdicts t4 "$a" "$a" "$a")" = "PPB" ]
}

@test "el fragmento de CHANGELOG no cierra la lista de cambios de veredicto y cuenta los que ya no bloquean" {
  f="$REAL_ROOT/CHANGELOG.d/repeat-guard-estado-privado.md"
  if grep -qiE 'solo cambia en dos casos|nunca después' "$f"; then return 1; fi
  grep -qi 'temporal' "$f"
  grep -qi 'byte no válido' "$f"
}

@test "boundary: un estado inactivo sin orden en claro no se bloquea ni se vuelve a analizar" {
  pre v1; unlink "$ST/v1.pre.lock"; idle "$ST/v1.pre.json"
  pre otra
  [ ! -e "$ST/v1.pre.lock" ]
}

@test "boundary: cada llamada convierte como mucho 200 estados inactivos y la siguiente sigue" {
  legacy "$ST/base.json" 1
  for i in $(seq 1 205); do cp "$ST/base.json" "$ST/n$i.json"; done
  unlink "$ST/base.json"; idle "$ST"/n*.json
  pre otra
  [ "$(grep -l '"canonical"' "$ST"/n*.json | wc -l)" -eq 5 ]
  pre otra
  no_leak
}

@test "boundary: un estado inactivo que no se puede convertir no gasta el tope" {
  legacy "$ST/base.json" 1
  for i in $(seq 1 200); do echo '["canonical"]' > "$ST/a$i.json"; done
  mv "$ST/base.json" "$ST/z.json"
  scrub_in_order "$ST"/a*.json "$ST/z.json" # el convertible, el último
  if grep -q '"canonical"' "$ST/z.json"; then return 1; fi
}
