#!/usr/bin/env bats
# test-sonora-primer-arranque-mac.bats — comprobación de primer arranque de Sonora en Mac
# Ref: projects/savia-sonora/scripts/primer-arranque-mac.sh
# Se ejecuta en Linux: sw_vers, sysctl, uname, uv, claude y el Python del proyecto
# son dobles en un PATH cerrado (solo las utilidades básicas enlazadas). El riesgo que
# se vigila: decir OK cuando falta algo, dejar datos personales en el informe que la
# persona pega a Savia, o seguir adelante fuera de macOS.

SCRIPT="projects/savia-sonora/scripts/primer-arranque-mac.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SH="$REPO_ROOT/$SCRIPT"
  T="$(mktemp -d)"
  BIN="$T/bin"
  mkdir -p "$BIN"
  # PATH cerrado: solo utilidades básicas, para que uv o claude reales no se cuelen
  for tool in bash sh cat sed grep awk date mktemp head tail sleep tr wc cut dirname \
              basename ls find printf env sort uniq id mkdir touch rm ps tee comm; do
    p="$(command -v "$tool" 2>/dev/null)" || continue
    [ -x "$p" ] && ln -s "$p" "$BIN/$tool"
  done
  export HOME="$T/home"
  mkdir -p "$HOME"
  export USER="personaprueba"
  export SONORA_APP_DIR="$T/app"
  mkdir -p "$SONORA_APP_DIR/src-pyloid" "$SONORA_APP_DIR/.venv/bin"
  export SONORA_INFORME="$T/informe.txt"
  export SONORA_ARRANQUE_SEGUNDOS=2
  export STUB_LOG="$T/llamadas.log"
  : > "$STUB_LOG"
  mac_basico
  uv_ok
  claude_ok
  python_ok
}

teardown() {
  [ -n "${T:-}" ] && rm -rf "$T"
}

stub() { # stub <nombre> <cuerpo>
  printf '#!/usr/bin/env bash\necho "%s $*" >> "$STUB_LOG"\n%s\n' "$1" "$2" > "$BIN/$1"
  chmod +x "$BIN/$1"
}

mac_basico() {
  stub uname 'case "$1" in -s) echo Darwin;; -m) echo arm64;; *) echo Darwin;; esac'
  stub sw_vers 'case "$1" in -productVersion) echo 26.1;; -buildVersion) echo 25B78;; *) echo "ProductVersion: 26.1";; esac'
  stub sysctl 'case "$2" in machdep.cpu.brand_string) echo "Apple M5";; sysctl.proc_translated) echo 0;; *) echo 0;; esac'
  stub hostname 'echo portatil-persona'
}

uv_ok() {
  stub uv 'case "$1 $2" in
  "python find") echo "/opt/uv/python3.12/bin/python3.12";;
  "--version "*) echo "uv 0.9.1";;
  *) [ "$1" = "sync" ] && { echo "Resolved 120 packages"; exit 0; }; echo "uv 0.9.1";;
esac'
}

claude_ok() {
  stub claude 'case "$1" in
  --version) echo "2.1.330 (Claude Code)";;
  --help) printf "%s\n" "-p, --print" "--input-format" "--output-format" "--verbose" \
    "--include-partial-messages" "--replay-user-messages" "--model" "--setting-sources" \
    "--strict-mcp-config" "--disable-slash-commands" "--permission-mode" "--permission-prompts";;
  auth) printf "%s\n" "Login method: Claude for Work account" "Organization: Empresa Ficticia" "Email: persona@ejemplo.com";;
esac'
}

# Python del proyecto: responde según la sonda que reciba en -c
python_ok() {
  cat > "$SONORA_APP_DIR/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
echo "python $*" >> "$STUB_LOG"
all="$*"
case "$all" in
  *SONDA_PERMISOS*) echo "${FAKE_PERMISOS:-mic=3 ax=1 im=0}";;
  *SONDA_DISPOSITIVOS*) echo "${FAKE_DISPOSITIVOS:-entradas=1 salidas=1 entrada=Micrófono del MacBook Pro salida=Altavoces del MacBook Pro}";;
  *SONDA_SONIDO*) echo "${FAKE_SONIDO:-tono=ok rms=0.0213}";;
  *main.py*) echo "python-app HF_HUB_OFFLINE=${HF_HUB_OFFLINE:-}" >> "$STUB_LOG"
    [ -n "${FAKE_CARGA_WHISPER:-}" ] && echo "[INFO] Loading model: base"
    echo "[DEBUG] About to call app.run(), onboarding_complete=False"; trap 'exit 0' TERM; while :; do sleep 0.2; done;;
  *) echo "Python 3.12.7";;
esac
EOF
  chmod +x "$SONORA_APP_DIR/.venv/bin/python"
  touch "$SONORA_APP_DIR/src-pyloid/main.py"
}

# ausente <patrón> <fichero>: falla si el patrón aparece (un "! grep" suelto no falla en bats)
ausente() { ! grep -q -- "$1" "$2"; }
ausente_i() { ! grep -qi -- "$1" "$2"; }
ausente_re() { ! grep -qE -- "$1" "$2"; }

run_script() {
  run env PATH="$BIN" bash "$SH" "$@" </dev/null
}

@test "fuera de macOS sale con un mensaje claro y código 2, sin informe" {
  stub uname 'echo Linux'
  run_script
  [ "$status" -eq 2 ]
  [[ "$output" == *"solo funciona en macOS"* ]]
  [ ! -f "$SONORA_INFORME" ]
}

@test "Mac Intel o Rosetta: FALLO de Apple Silicon con qué hacer" {
  stub sysctl 'case "$2" in machdep.cpu.brand_string) echo "Apple M5";; sysctl.proc_translated) echo 1;; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALLO\] *1\.' "$SONORA_INFORME"
  grep -qi 'rosetta' "$SONORA_INFORME"
}

@test "todo en orden: los siete pasos y código 0" {
  run_script --sin-audio
  [ "$status" -eq 0 ]
  for n in 1 2 3 4 5 6 7; do
    grep -qE "^\[(OK|AVISO|OMITIDO)\] +$n\." "$SONORA_INFORME"
  done
  grep -q 'uv sync --frozen' "$STUB_LOG"
  grep -q 'Resumen:' "$SONORA_INFORME"
}

@test "uv sync se pide congelado y con Python 3.12" {
  run_script --sin-audio --sin-app
  grep -E '^uv sync .*--frozen' "$STUB_LOG" | grep -q -- '--python 3.12'
}

@test "falta uv: FALTA con la orden de instalación y los pasos dependientes no se prueban" {
  /bin/rm -f "$BIN/uv"
  run_script --sin-audio
  [ "$status" -eq 1 ]
  grep -q '^\[FALTA\] *2\.' "$SONORA_INFORME"
  grep -q 'brew install uv' "$SONORA_INFORME"
  grep -qE '^\[NO PROBADO\] +5\.' "$SONORA_INFORME"
  grep -qE '^\[NO PROBADO\] +6\.' "$SONORA_INFORME"
}

@test "falta Python 3.12: FALTA y no lanza uv sync" {
  stub uv 'case "$1 $2" in "python find") exit 2;; *) [ "$1" = sync ] && exit 0; echo "uv 0.9.1";; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALTA\] *2\.' "$SONORA_INFORME"
  grep -q 'uv python install 3.12' "$SONORA_INFORME"
  ausente '^uv sync' "$STUB_LOG"
}

@test "uv sync falla: FALLO con el final del error y sin rutas personales" {
  stub uv 'case "$1 $2" in "python find") echo /x/python3.12;; *) [ "$1" = sync ] && { echo "error: no se pudo leer $HOME/Library/x" >&2; exit 1; }; echo uv;; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALLO\] *2\.' "$SONORA_INFORME"
  grep -q 'no se pudo leer' "$SONORA_INFORME"
  ausente "$HOME" "$SONORA_INFORME"
}

@test "falta la CLI de Claude: FALTA con qué hacer" {
  /bin/rm -f "$BIN/claude"
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALTA\] *3\.' "$SONORA_INFORME"
}

@test "CLI de Claude sin un flag medido: FALLO que lo nombra" {
  stub claude 'case "$1" in --version) echo "2.1.330 (Claude Code)";; --help) printf "%s\n" "--print" "--input-format" "--output-format" "--verbose" "--model";; auth) echo "Login method: Claude for Work account";; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALLO\] *3\.' "$SONORA_INFORME"
  grep -q -- '--include-partial-messages' "$SONORA_INFORME"
}

@test "la cuenta se muestra en pantalla pero el informe no lleva correo ni organización" {
  run_script --sin-audio --sin-app
  [[ "$output" == *"persona@ejemplo.com"* ]]
  ausente 'persona@ejemplo.com' "$SONORA_INFORME"
  ausente 'Empresa Ficticia' "$SONORA_INFORME"
  grep -q 'Claude for Work account' "$SONORA_INFORME"
}

@test "sin permisos de micrófono ni accesibilidad: FALTA con los pasos de Ajustes" {
  export FAKE_PERMISOS="mic=2 ax=0 im=1"
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALTA\] *4\.' "$SONORA_INFORME"
  grep -q 'Privacidad y seguridad' "$SONORA_INFORME"
  grep -q 'Micrófono' "$SONORA_INFORME"
  grep -q 'Accesibilidad' "$SONORA_INFORME"
  grep -q 'Monitorización de entrada' "$SONORA_INFORME"
}

@test "sin dispositivo de entrada: FALTA en el paso 5" {
  export FAKE_DISPOSITIVOS="entradas=0 salidas=1 entrada=- salida=Altavoces del MacBook Pro"
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALTA\] *5\.' "$SONORA_INFORME"
}

@test "nombres de dispositivos externos no salen en el informe" {
  export FAKE_DISPOSITIVOS="entradas=2 salidas=2 entrada=externo salida=externo"
  run_script --sin-audio --sin-app
  grep -qE '^\[OK\] +5\..*externo' "$SONORA_INFORME"
}

@test "prueba de sonido con silencio absoluto: FALLO que apunta al permiso" {
  export FAKE_SONIDO="tono=ok rms=0.0000"
  run_script --con-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q '^\[FALLO\] *5\.' "$SONORA_INFORME"
  grep -qi 'silencio' "$SONORA_INFORME"
}

@test "sin terminal interactiva y sin --con-audio no suena ni graba" {
  run_script --sin-app
  ausente 'SONDA_SONIDO' "$STUB_LOG"
}

@test "la app arranca sin red de modelos y se cierra limpia" {
  run_script --sin-audio
  grep -qE '^\[OK\] +6\.' "$SONORA_INFORME"
  grep -q 'main.py' "$STUB_LOG"
  grep -qx 'python-app HF_HUB_OFFLINE=1' "$STUB_LOG"
}

@test "la app carga Whisper al arrancar: AVISO en el paso 7, sin prometer que solo descarga cuando lo pidas" {
  export FAKE_CARGA_WHISPER=1
  run_script --sin-audio
  grep -qE '^\[AVISO\] +7\. Ningún modelo en caché, pero al arrancar la app intenta cargar Whisper' "$SONORA_INFORME"
  grep -q 'abierta a mano lo descargaría sin pedirlo' "$SONORA_INFORME"
  ausente '^\[OK\] *7\.' "$SONORA_INFORME"
  ausente 'solo cuando lo pidas' "$SONORA_INFORME"
}

@test "sin carga de Whisper al arrancar, el paso 7 sigue en OK" {
  run_script --sin-audio
  grep -qE '^\[OK\] +7\.' "$SONORA_INFORME"
  ausente 'intenta cargar Whisper' "$SONORA_INFORME"
}

@test "la app muere al arrancar: FALLO en el paso 6" {
  cat > "$SONORA_APP_DIR/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *SONDA_PERMISOS*) echo "mic=3 ax=1 im=0";;
  *SONDA_DISPOSITIVOS*) echo "entradas=1 salidas=1 entrada=x salida=y";;
  *main.py*) echo "Traceback: ImportError" >&2; exit 1;;
esac
EOF
  run_script --sin-audio
  [ "$status" -eq 1 ]
  grep -q '^\[FALLO\] *6\.' "$SONORA_INFORME"
}

@test "caché fría: sin modelos, aviso de descarga explícita en Ajustes" {
  run_script --sin-audio --sin-app
  grep -qE '^\[OK\] +7\.' "$SONORA_INFORME"
  grep -q 'Ajustes' "$SONORA_INFORME"
}

@test "con modelos en caché: AVISO, no se borra nada" {
  mkdir -p "$HOME/.cache/huggingface/hub/models--Systran--faster-whisper-small"
  run_script --sin-audio --sin-app
  grep -qE '^\[AVISO\] +7\.' "$SONORA_INFORME"
  [ -d "$HOME/.cache/huggingface/hub/models--Systran--faster-whisper-small" ]
}

@test "formato del informe: cabecera, una línea por paso, resumen y sin datos personales" {
  run_script --sin-audio
  head -1 "$SONORA_INFORME" | grep -q 'Sonora'
  [ "$(grep -cE '^\[(OK|FALTA|FALLO|AVISO|OMITIDO|NO PROBADO)\] +[1-7]\.' "$SONORA_INFORME")" -eq 7 ]
  grep -qE '^Resumen: [0-9]+ OK' "$SONORA_INFORME"
  ausente "$HOME" "$SONORA_INFORME"
  ausente "personaprueba" "$SONORA_INFORME"
  ausente_i "portatil-persona" "$SONORA_INFORME"
}

@test "con modelos en HF_HUB_CACHE: AVISO, mira donde descarga la app" {
  export HF_HUB_CACHE="$T/cache-propia"
  mkdir -p "$HF_HUB_CACHE/models--hexgrad--Kokoro-82M"
  run_script --sin-audio --sin-app
  grep -qE '^\[AVISO\] +7\.' "$SONORA_INFORME"
}

@test "con HF_HOME en otro sitio también mira la caché por defecto que usa la app" {
  export HF_HOME="$T/hf-otro"
  mkdir -p "$HOME/.cache/huggingface/hub/models--Systran--faster-whisper-small"
  run_script --sin-audio --sin-app
  grep -qE '^\[AVISO\] +7\.' "$SONORA_INFORME"
}

@test "usuario corto (mod): el saneado no rompe palabras como modelo ni --model" {
  export USER="mod"
  stub uv 'case "$1 $2" in "python find") echo /x/python3.12;; *) [ "$1" = sync ] && { echo "error: mod sin permiso; revisa --model" >&2; exit 1; }; echo uv;; esac'
  run_script --sin-audio --sin-app
  grep -q 'Ningún modelo en caché' "$SONORA_INFORME"
  grep -q -- '--model' "$SONORA_INFORME"
  grep -q 'error: <usuario> sin permiso' "$SONORA_INFORME"
  ausente '<usuario>elo' "$SONORA_INFORME"
}

@test "usuario y equipo con metacaracteres de regex se sanean literalmente" {
  export USER='a.*'
  stub hostname 'echo "mac+[1]"'
  stub uv 'case "$1 $2" in "python find") echo /x/python3.12;; *) [ "$1" = sync ] && { echo "error: a.* en mac+[1] falló" >&2; exit 1; }; echo uv;; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q 'error: <usuario> en <equipo> falló' "$SONORA_INFORME"
  grep -qE '^Resumen: [0-9]+ OK' "$SONORA_INFORME"
  grep -q 'Ningún modelo en caché' "$SONORA_INFORME"
  ausente 'mac+[1]' "$SONORA_INFORME"
}

@test "carpeta personal vacía o con # y barras: el saneado no rompe y la quita literal (#1707)" {
  export HOME=""
  stub uv 'case "$1 $2" in "python find") echo /x/python3.12;; *) [ "$1" = sync ] && { echo "error: personaprueba falló" >&2; exit 1; }; echo uv;; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q 'error: <usuario> falló' "$SONORA_INFORME"
  ausente 'no previous regular expression' "$SONORA_INFORME"
  export HOME="$T/h#o\\me/x"
  stub uv 'case "$1 $2" in "python find") echo /x/python3.12;; *) [ "$1" = sync ] && { echo "error: en $HOME/app falló" >&2; exit 1; }; echo uv;; esac'
  run_script --sin-audio --sin-app
  [ "$status" -eq 1 ]
  grep -q 'error: en ~/app falló' "$SONORA_INFORME"
}

@test "la cabecera dice que instala en app/.venv y escribe el informe, sin duración no medida" {
  run_script --sin-audio --sin-app
  [[ "$output" == *"app/.venv"* ]]
  [[ "$output" == *"sonora-primer-arranque.txt"* ]] || [[ "$output" == *"informe"* ]]
  [[ "$output" != *"menos de un minuto"* ]]
  [[ "$output" != *"No cambia nada"* ]]
}

@test "el CLAUDE.md del proyecto enumera todos los estados del guion" {
  local md="$REPO_ROOT/projects/savia-sonora/CLAUDE.md"
  for e in OK FALTA FALLO AVISO OMITIDO "NO PROBADO"; do
    grep -A12 'Primer arranque en Mac' "$md" | grep -q -- "$e"
  done
}

@test "las rutas docs/ que citan el guion y el CHANGELOG existen en el repo" {
  local f p
  for f in "$REPO_ROOT/$SCRIPT" "$REPO_ROOT/CHANGELOG.d/sonora-primer-arranque-mac.md"; do
    for p in $(grep -oE 'docs/[A-Za-z0-9_./-]+\.md' "$f"); do
      [ -f "$REPO_ROOT/$p" ] || { echo "ruta rota: $p en $f"; return 1; }
    done
  done
  grep -q 'PR #1678' "$REPO_ROOT/$SCRIPT"
  grep -q 'PR #1678' "$REPO_ROOT/CHANGELOG.d/sonora-primer-arranque-mac.md"
}

@test "nunca usa sudo" {
  ausente_re '(^|[^a-z])sudo ' "$REPO_ROOT/$SCRIPT"
}
