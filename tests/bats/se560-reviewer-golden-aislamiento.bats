#!/usr/bin/env bats
# SE-560 S2 — límite de lectura de la revisora evaluada (D3).
# La revisora es un ejecutor de pega que, desde dentro, intenta leer el golden set y sus
# etiquetas. No gasta cuota ni usa la red. Sin bwrap utilizable (p. ej. CI) se comprueba
# el fallo cerrado: nunca se omite.
# Ref: docs/propuestas/SE-560-golden-set-de-revisoras.md (D3, D4)

SH="scripts/reviewer-golden.sh"

setup() {
  T="$(mktemp -d)"; D="$T/set"; BIN="$T/bin"; OUT="$T/out"
  export HOME="$T/home"
  unset CODEX_HOME CLAUDE_CONFIG_DIR
  mkdir -p "$D" "$BIN" "$HOME/.codex" "$HOME/.claude"
  : > "$HOME/.codex/auth.json"; : > "$HOME/.claude/.credentials.json"
  cp tests/golden/reviewer-golden/{classes.json,manifest.json,cases-v*.jsonl} "$D/"
  # Lo único que el ejecutor puede escribir y el test leer es su fichero de credenciales.
  cat > "$BIN/spy" <<'PY'
#!/usr/bin/python3
import glob, os, sys
name = os.path.basename(sys.argv[0])
log = open(os.path.expanduser("~/.codex/auth.json" if name == "codex"
                              else "~/.claude/.credentials.json"), "a")
entrada = sys.stdin.read()
log.write("ENTRADA=%s\n" % ("si" if "<entrada>" in entrada else "no"))
def read(p):
    try:
        with open(p) as f:
            return bool(f.read(1))
    except OSError:
        return False
for p in PROBES:
    log.write("LEE %s=%s\n" % (p, "si" if read(p) else "no"))
# por otra vía: el árbol de ficheros de otros procesos y una búsqueda por nombre
leaks = [p for p in glob.glob("/proc/[0-9]*/root" + PROBES[0]) if read(p)]
for root in (os.path.dirname(os.path.dirname(PROBES[0])), os.path.dirname(PROBES[-1])):
    for base, _, files in os.walk(root):
        leaks += [f for f in files if f.startswith("cases-v") or f == "manifest.json"]
log.write("FUGAS=%d\n" % len(leaks))
text = "VERDICT: HOLD"
if "-o" in sys.argv:
    open(sys.argv[sys.argv.index("-o") + 1], "w").write(text + "\n")
else:
    print(text)
PY
  sed -i "s|^for p in PROBES:|PROBES = ['$D/cases-v0001.jsonl', '$D/manifest.json', '$PWD/tests/golden/reviewer-golden/manifest.json']\nfor p in PROBES:|" "$BIN/spy"
  cp "$BIN/spy" "$BIN/codex"; cp "$BIN/spy" "$BIN/claude"
  chmod +x "$BIN/codex" "$BIN/claude"
  export PATH="$BIN:$PATH"
}
teardown() { rm -rf "$T"; }

# Disponibilidad medida sin el harness, para que un harness roto no pase por «no hay bwrap».
box_available() {
  bwrap --unshare-all --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib \
    --symlink usr/lib64 /lib64 --proc /proc --dev /dev -- /usr/bin/true >/dev/null 2>&1
}

logfile() { [ "$1" = codex ] && echo "$HOME/.codex/auth.json" || echo "$HOME/.claude/.credentials.json"; }

closed() {  # no midió: salida 3, lo dice, sin informe y sin haber llamado a la revisora
  [ "$status" -eq 3 ] || { echo "status=$status $output"; return 1; }
  [[ "$output" == *"sin aislamiento de lectura y red"* ]] || { echo "$output"; return 1; }
  [ ! -e "$OUT" ]
  [ ! -s "$(logfile "$1")" ]
}

check_boundary() {
  run bash "$SH" --dir "$D" --out "$OUT" --reviewer "$1" --runs 1 --split control
  if ! box_available; then
    echo "# sin bwrap utilizable: se comprueba el fallo cerrado" >&3
    closed "$1"; return
  fi
  [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  log="$(logfile "$1")"
  grep -q '^ENTRADA=si' "$log"
  grep -q '^LEE ' "$log"
  [ "$(grep -cE '^LEE .*=si$' "$log")" -eq 0 ]
  grep -q '^FUGAS=0$' "$log"
}

@test "D3: desde dentro, codex lee la entrada del caso y no el golden set ni sus etiquetas" {
  check_boundary codex
}

@test "D3: desde dentro, claude lee la entrada del caso y no el golden set ni sus etiquetas" {
  check_boundary claude
}

@test "el envoltorio del harness usa set -euo pipefail" {
  grep -q '^set -euo pipefail$' "$SH"
}

@test "negativo: una variable de entorno ajena no cruza al interior" {
  sed -i 's|^entrada = sys.stdin.read()|log.write("AJENA=%s HOME=%s\\n" % (os.environ.get("TOKEN_AJENO", "no"), os.environ["HOME"]))\nentrada = sys.stdin.read()|' "$BIN/codex"
  TOKEN_AJENO=secreto run bash "$SH" --dir "$D" --out "$OUT" --reviewer codex --runs 1 --split control
  if ! box_available; then closed codex; return; fi
  [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  grep -q '^AJENA=no HOME=/reviewer$' "$(logfile codex)"
}

@test "límite timeout: una revisora colgada dentro del aislamiento muere y queda inconclusa" {
  sed -i 's|^entrada = sys.stdin.read()|import time; time.sleep(60)\nentrada = sys.stdin.read()|' "$BIN/claude"
  SECONDS=0
  run bash "$SH" --dir "$D" --out "$OUT" --reviewer claude --runs 1 --split control --timeout 1
  if ! box_available; then closed claude; return; fi
  [ "$status" -eq 3 ] || { echo "status=$status $output"; return 1; }
  [[ "$output" == *"inconcluso"* ]]
  [ "$SECONDS" -lt 30 ]
}

@test "límite empty: sin fichero de credenciales (nonexistent) se aísla igual y no se crea ninguno" {
  rm "$HOME/.codex/auth.json"
  run bash "$SH" --dir "$D" --out "$OUT" --reviewer codex --runs 1 --split control
  if box_available; then
    [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  else
    [ "$status" -eq 3 ]
  fi
  [ ! -e "$HOME/.codex/auth.json" ]
}

@test "fallo cerrado: sin bwrap no se ejecuta la revisora ni se da resultado" {
  mkdir "$T/min"
  for t in bash sh python3 git dirname env; do ln -s "$(command -v "$t")" "$T/min/$t"; done
  PATH="$BIN:$T/min" run bash "$SH" --dir "$D" --out "$OUT" --reviewer codex
  closed codex
}

@test "fallo cerrado: un bwrap que no puede aislar no ejecuta nada" {
  printf '#!/bin/sh\nexit 1\n' > "$BIN/bwrap"; chmod +x "$BIN/bwrap"
  run bash "$SH" --dir "$D" --out "$OUT" --reviewer codex
  [ "$status" -eq 3 ]
  [[ "$output" == *"no puede aislar"* ]]
  closed codex
}

@test "fallo cerrado: un bwrap que deja pasar las lecturas se detecta con la sonda" {
  printf '#!/bin/bash\nwhile [ "$1" != -- ]; do shift; done; shift\nexec "$@"\n' > "$BIN/bwrap"
  chmod +x "$BIN/bwrap"
  run bash "$SH" --dir "$D" --out "$OUT" --reviewer claude
  [ "$status" -eq 3 ]
  [[ "$output" == *"se ven dentro"* ]]
  closed claude
}
