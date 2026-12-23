#!/usr/bin/env bash
# primer-arranque-mac.sh — comprueba que Sonora puede arrancar en un Mac con Apple Silicon.
#
# Una sola orden, sin editar nada:
#   bash projects/savia-sonora/scripts/primer-arranque-mac.sh
#
# Siete pasos, cada uno con OK, FALTA, FALLO, AVISO, OMITIDO o NO PROBADO y qué hacer. Al final deja el informe en
# ~/sonora-primer-arranque.txt, sin correo, usuario, nombre del equipo ni rutas personales,
# para pegarlo a Savia.
#
# Qué NO hace: no usa privilegios de administrador, no borra nada tuyo, no cambia la cuenta
# de Claude, no descarga modelos de voz ni de Whisper (la app se arranca con
# HF_HUB_OFFLINE=1) y no instala nada salvo las librerías del proyecto con «uv sync --frozen».
# La grabación de prueba se queda en memoria y se descarta: no toca el disco.
#
# Opciones: --sin-audio (no suena ni graba) · --con-audio (suena y graba sin preguntar)
#           --sin-app (no arranca la app) · --ayuda
# Variables para pruebas: SONORA_APP_DIR, SONORA_INFORME, SONORA_ARRANQUE_SEGUNDOS.
#
# Compatible con el bash 3.2 que trae macOS.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="${SONORA_APP_DIR:-$SCRIPT_DIR/../app}"
INFORME="${SONORA_INFORME:-$HOME/sonora-primer-arranque.txt}"
ESPERA_APP="${SONORA_ARRANQUE_SEGUNDOS:-20}"
VENV_PY="$APP/.venv/bin/python"
CLAUDE_MEDIDA="2.1.330"
# Flags medidos en Linux en la medición de stream-json de SE-537 (§0 y §8). Esa medición
# llega con la medición de SE-537, PR #1678; hasta que se fusione no está en main.
FLAGS_CLAUDE="--print --input-format --output-format --verbose --include-partial-messages --replay-user-messages --model --setting-sources --strict-mcp-config --disable-slash-commands --permission-mode --permission-prompts"

AUDIO="preguntar"
CON_APP=1
for arg in "$@"; do
  case "$arg" in
    --sin-audio) AUDIO="no" ;;
    --con-audio) AUDIO="si" ;;
    --sin-app) CON_APP=0 ;;
    --ayuda|-h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opción desconocida: $arg (usa --ayuda)" >&2; exit 64 ;;
  esac
done

if [ "$(uname -s 2>/dev/null)" != "Darwin" ]; then
  echo "Esta comprobación solo funciona en macOS (este equipo es $(uname -s 2>/dev/null || echo desconocido))."
  echo "En Linux, Sonora se prueba con: bats tests/test-transcriptor.bats"
  exit 2
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/sonora-arranque.XXXXXX")"
APP_PID=""
limpiar() {
  if [ -n "$APP_PID" ] && kill -0 "$APP_PID" 2>/dev/null; then kill -KILL "$APP_PID" 2>/dev/null; fi
  rm -rf "$TMP"
}
trap limpiar EXIT

LINEAS="$TMP/lineas.txt"
: > "$LINEAS"
N_OK=0; N_FALTA=0; N_FALLO=0; N_OTROS=0

# Sustituye un texto literal por otro, sin regex: el dato nunca entra en el programa.
# awk lo lee de ENVIRON, que no reinterpreta barras (awk -v sí lo haría).
# Modos: todo (cada aparición) · prefijo (solo al inicio de la línea) · palabra (palabra
# entera: «mod» no toca «modelo» ni «--model»; límite = inicio, fin o un carácter fuera de
# [A-Za-z0-9_<>-]; «<» y «>» cuentan como palabra para no re-sanear «<usuario>»).
literal_sub() { # literal_sub <modo> <texto> <sustituto>
  LS_MODO="$1" LS_PAT="$2" LS_SUS="$3" awk '
    function es_palabra(c) { return c ~ /[A-Za-z0-9_<>-]/ }
    BEGIN { m = ENVIRON["LS_MODO"]; p = ENVIRON["LS_PAT"]; s = ENVIRON["LS_SUS"]; n = length(p) }
    {
      line = $0
      if (n == 0) { print line; next }
      if (m == "prefijo") {
        if (substr(line, 1, n) == p) line = s substr(line, n + 1)
        print line; next
      }
      out = ""; rest = line; prev = ""
      while ((i = index(rest, p)) > 0) {
        antes = (i > 1) ? substr(rest, i - 1, 1) : prev
        despues = substr(rest, i + n, 1)
        if (m == "todo" || (!es_palabra(antes) && !es_palabra(despues))) {
          out = out substr(rest, 1, i - 1) s
          prev = substr(p, n, 1); rest = substr(rest, i + n)
        } else {
          out = out substr(rest, 1, i)
          prev = substr(rest, i, 1); rest = substr(rest, i + 1)
        }
      }
      print out rest
    }'
}

# Quita del texto todo lo que identifica a la persona o al equipo
sanear() {
  local equipo usuario
  equipo="$(hostname -s 2>/dev/null || hostname 2>/dev/null || true)"
  usuario="${USER:-$(id -un 2>/dev/null || true)}"
  literal_sub todo "${HOME:-}" '~' |
  sed -E \
    -e 's#/Users/[^/ ]+#~#g' \
    -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<correo>/g' |
  { if [ -n "$equipo" ]; then literal_sub palabra "$equipo" '<equipo>'; else cat; fi; } |
  { if [ -n "$usuario" ]; then literal_sub palabra "$usuario" '<usuario>'; else cat; fi; }
}

# resultado <estado> <paso> <texto> [qué hacer]
resultado() {
  local estado="$1" paso="$2" texto="$3" hacer="${4:-}"
  case "$estado" in
    OK) N_OK=$((N_OK + 1)) ;;
    FALTA) N_FALTA=$((N_FALTA + 1)) ;;
    FALLO) N_FALLO=$((N_FALLO + 1)) ;;
    *) N_OTROS=$((N_OTROS + 1)) ;;
  esac
  {
    printf '[%s] %s. %s\n' "$estado" "$paso" "$texto"
    if [ -n "$hacer" ]; then printf '%s\n' "$hacer" | sed 's/^/        Qué hacer: /'; fi
  } | sanear | tee -a "$LINEAS"
}

detalle() { printf '        %s\n' "$1" | sanear | tee -a "$LINEAS"; }

echo "Sonora: comprobación de primer arranque en Mac"
echo "Solo instala las librerías del proyecto en app/.venv y escribe el informe en ~/sonora-primer-arranque.txt."
echo

# --- 1. macOS, Apple Silicon y versión -----------------------------------------------
VERSION_MAC="$(sw_vers -productVersion 2>/dev/null || echo '?')"
ARQ="$(uname -m 2>/dev/null || echo '?')"
CPU="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo '?')"
ROSETTA="$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)"
if [ "$ROSETTA" = "1" ]; then
  resultado FALLO 1 "macOS $VERSION_MAC, $CPU, pero la Terminal corre bajo Rosetta (emulación Intel)" \
    "En Finder, Aplicaciones > Utilidades > Terminal > Obtener información: desmarca «Abrir con Rosetta». Cierra la Terminal y vuelve a lanzar la orden."
elif [ "$ARQ" != "arm64" ]; then
  resultado FALLO 1 "macOS $VERSION_MAC en un procesador $ARQ ($CPU): Sonora en Mac necesita Apple Silicon (M1 o posterior)" \
    "Usa un Mac con chip Apple (M1 o posterior)."
else
  mayor="${VERSION_MAC%%.*}"
  case "$mayor" in
    ''|*[!0-9]*) resultado AVISO 1 "macOS $VERSION_MAC, $CPU ($ARQ): no pude leer la versión" ;;
    *) if [ "$mayor" -ge 13 ]; then
         resultado OK 1 "macOS $VERSION_MAC, $CPU ($ARQ)"
       else
         resultado FALLO 1 "macOS $VERSION_MAC, $CPU: demasiado antiguo para Sonora" \
           "Actualiza macOS a la versión 13 (Ventura) o posterior desde Ajustes del Sistema > General > Actualización de software."
       fi ;;
  esac
fi

# --- 2. Python 3.12, uv y librerías del proyecto ------------------------------------
ENTORNO_OK=0
if ! command -v uv >/dev/null 2>&1; then
  resultado FALTA 2 "uv no está instalado (gestiona Python y las librerías de Sonora)" \
    "Pega en la Terminal: brew install uv   (sin Homebrew: https://docs.astral.sh/uv/getting-started/installation/). Después vuelve a lanzar esta comprobación."
elif ! PY312="$(uv python find 3.12 2>/dev/null)" || [ -z "$PY312" ]; then
  resultado FALTA 2 "$(uv --version 2>/dev/null) instalado, pero falta Python 3.12" \
    "Pega en la Terminal: uv python install 3.12   y vuelve a lanzar esta comprobación."
else
  if ( cd "$APP" && uv sync --frozen --python 3.12 ) >"$TMP/uv-sync.log" 2>&1; then
    ENTORNO_OK=1
    resultado OK 2 "$(uv --version 2>/dev/null), Python 3.12 y librerías del proyecto instaladas (uv sync --frozen)"
  else
    resultado FALLO 2 "uv sync --frozen no terminó: las librerías de Sonora no están instaladas" \
      "Pega este informe a Savia: el final del error va debajo."
    tail -n 6 "$TMP/uv-sync.log" | while IFS= read -r l; do detalle "| $l"; done
  fi
fi
if [ "$ENTORNO_OK" = 1 ] && [ ! -x "$VENV_PY" ]; then
  ENTORNO_OK=0
  detalle "uv sync terminó pero no hay entorno en app/.venv; los pasos que lo usan no se prueban."
fi

# --- 3. CLI de Claude: versión, flags medidos y cuenta ------------------------------
if ! command -v claude >/dev/null 2>&1; then
  resultado FALTA 3 "La CLI de Claude (Claude Code) no está instalada" \
    "Instálala con la guía oficial (https://docs.claude.com/es/docs/claude-code/setup), inicia sesión con la cuenta de la empresa y vuelve a lanzar esta comprobación."
else
  VERSION_CLAUDE="$(claude --version 2>/dev/null | head -n 1 | sed 's/ *(Claude Code)//')"
  claude --help >"$TMP/claude-help.txt" 2>&1 || true
  FALTAN=""
  for f in $FLAGS_CLAUDE; do
    grep -q -- "$f" "$TMP/claude-help.txt" || FALTAN="$FALTAN $f"
  done
  if claude auth status --text >"$TMP/cuenta.txt" 2>/dev/null; then
    METODO="$(grep -i '^Login method:' "$TMP/cuenta.txt" | sed 's/^[^:]*: *//')"
  else
    METODO=""
  fi
  if [ -n "$FALTAN" ]; then
    resultado FALLO 3 "Claude Code $VERSION_CLAUDE no tiene estos flags que Sonora necesita:$FALTAN" \
      "Actualiza Claude Code (pega: claude update) y vuelve a lanzar esta comprobación."
  elif [ -z "$METODO" ]; then
    resultado FALTA 3 "Claude Code $VERSION_CLAUDE con los flags medidos, pero sin sesión iniciada" \
      "Pega: claude auth login   e inicia sesión con la cuenta de la empresa."
  else
    resultado OK 3 "Claude Code $VERSION_CLAUDE con los flags medidos en Linux; acceso: $METODO"
  fi
  case "$VERSION_CLAUDE" in
    "$CLAUDE_MEDIDA"*) ;;
    *) detalle "La medición de Linux se hizo con $CLAUDE_MEDIDA; aquí hay otra versión. No es un error, Savia lo tendrá en cuenta." ;;
  esac
  detalle "--permission-prompt-tool no sale en --help tampoco en Linux; se comprobará en la primera conversación."
  if [ -s "$TMP/cuenta.txt" ]; then
    echo "        Cuenta conectada (solo en pantalla, no va al informe):"
    sed 's/^/          /' "$TMP/cuenta.txt"
    echo "        En el Mac del trabajo debe ser la cuenta de la empresa. Si no lo es: claude auth logout y claude auth login."
  fi
fi

# --- 4. Permisos de micrófono, Accesibilidad y Monitorización de entrada -------------
TERMINAL_APP="la Terminal"
case "${TERM_PROGRAM:-}" in
  iTerm.app) TERMINAL_APP="iTerm" ;;
  vscode) TERMINAL_APP="Visual Studio Code" ;;
  Apple_Terminal|"") TERMINAL_APP="Terminal" ;;
  *) TERMINAL_APP="${TERM_PROGRAM}" ;;
esac
if [ "$ENTORNO_OK" != 1 ]; then
  resultado "NO PROBADO" 4 "Permisos de micrófono y Accesibilidad: necesita el paso 2"
else
  SONDA_PERMISOS='# SONDA_PERMISOS
import ctypes, ctypes.util
def mic():
    try:
        objc = ctypes.CDLL(ctypes.util.find_library("objc"))
        av = ctypes.CDLL("/System/Library/Frameworks/AVFoundation.framework/AVFoundation")
        objc.objc_getClass.restype = ctypes.c_void_p
        objc.objc_getClass.argtypes = [ctypes.c_char_p]
        objc.sel_registerName.restype = ctypes.c_void_p
        objc.sel_registerName.argtypes = [ctypes.c_char_p]
        send = objc.objc_msgSend
        send.restype = ctypes.c_long
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
        media = ctypes.c_void_p.in_dll(av, "AVMediaTypeAudio").value
        cls = objc.objc_getClass(b"AVCaptureDevice")
        sel = objc.sel_registerName(b"authorizationStatusForMediaType:")
        return str(send(cls, sel, media))
    except Exception:
        return "?"
def ax():
    try:
        lib = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
        lib.AXIsProcessTrusted.restype = ctypes.c_bool
        return "1" if lib.AXIsProcessTrusted() else "0"
    except Exception:
        return "?"
def im():
    try:
        lib = ctypes.CDLL("/System/Library/Frameworks/IOKit.framework/IOKit")
        lib.IOHIDCheckAccess.restype = ctypes.c_uint
        lib.IOHIDCheckAccess.argtypes = [ctypes.c_uint]
        return str(lib.IOHIDCheckAccess(1))
    except Exception:
        return "?"
print("mic=%s ax=%s im=%s" % (mic(), ax(), im()))'
  P="$("$VENV_PY" -I -c "$SONDA_PERMISOS" 2>/dev/null | tail -n 1)"
  MIC="$(printf '%s' "$P" | sed -n 's/.*mic=\([^ ]*\).*/\1/p')"
  AX="$(printf '%s' "$P" | sed -n 's/.*ax=\([^ ]*\).*/\1/p')"
  IM="$(printf '%s' "$P" | sed -n 's/.*im=\([^ ]*\).*/\1/p')"
  AJUSTES="Ajustes del Sistema > Privacidad y seguridad"
  PASOS=""; ESTADO=OK; RESUMEN=""
  case "$MIC" in
    3) RESUMEN="micrófono sí" ;;
    0) RESUMEN="micrófono aún sin pedir"; ESTADO=AVISO
       PASOS="${PASOS}Micrófono: macOS preguntará la primera vez que Sonora grabe; pulsa «Permitir».
" ;;
    2) RESUMEN="micrófono denegado"; ESTADO=FALTA
       PASOS="${PASOS}Micrófono: abre $AJUSTES > Micrófono y activa $TERMINAL_APP. Cierra $TERMINAL_APP del todo y vuelve a abrirla.
" ;;
    1) RESUMEN="micrófono bloqueado por un perfil de gestión"; ESTADO=FALLO
       PASOS="${PASOS}Micrófono: lo bloquea un perfil de gestión del equipo; desde aquí no se puede activar.
" ;;
    *) RESUMEN="micrófono sin comprobar"; ESTADO=AVISO ;;
  esac
  case "$AX" in
    1) RESUMEN="$RESUMEN, Accesibilidad sí" ;;
    0) RESUMEN="$RESUMEN, Accesibilidad no"; [ "$ESTADO" != FALLO ] && ESTADO=FALTA
       PASOS="${PASOS}Accesibilidad (atajos y pegar texto): abre $AJUSTES > Accesibilidad, pulsa «+», elige $TERMINAL_APP y actívala. Cierra $TERMINAL_APP y vuelve a abrirla.
" ;;
    *) RESUMEN="$RESUMEN, Accesibilidad sin comprobar"; [ "$ESTADO" = OK ] && ESTADO=AVISO ;;
  esac
  case "$IM" in
    0) RESUMEN="$RESUMEN, Monitorización de entrada sí" ;;
    1|2) RESUMEN="$RESUMEN, Monitorización de entrada no"; [ "$ESTADO" != FALLO ] && ESTADO=FALTA
       PASOS="${PASOS}Monitorización de entrada (escuchar el atajo de teclado): abre $AJUSTES > Monitorización de entrada, pulsa «+», elige $TERMINAL_APP y actívala. Cierra $TERMINAL_APP y vuelve a abrirla.
" ;;
    *) RESUMEN="$RESUMEN, Monitorización de entrada sin comprobar"; [ "$ESTADO" = OK ] && ESTADO=AVISO ;;
  esac
  resultado "$ESTADO" 4 "Permisos de $TERMINAL_APP: $RESUMEN" "$(printf '%s' "$PASOS" | sed '/^$/d')"
fi

# --- 5. Dispositivos de audio y prueba de sonido opcional ----------------------------
if [ "$ENTORNO_OK" != 1 ]; then
  resultado "NO PROBADO" 5 "Dispositivos de audio: necesita el paso 2"
else
  SONDA_DISPOSITIVOS='# SONDA_DISPOSITIVOS
import sounddevice as sd
LIMPIOS = ("macbook", "blackhole", "built-in", "integrad")
SUCIOS = (" de ", "\x27s", "’s", "iphone", "ipad")
def nombre(i):
    if i is None or i < 0:
        return "-"
    n = sd.query_devices(i)["name"]
    b = n.lower()
    return n if any(k in b for k in LIMPIOS) and not any(k in b for k in SUCIOS) else "externo"
devs = sd.query_devices()
ent = sum(1 for d in devs if d["max_input_channels"] > 0)
sal = sum(1 for d in devs if d["max_output_channels"] > 0)
di, do = sd.default.device
print("entradas=%d salidas=%d entrada=%s salida=%s" % (ent, sal, nombre(di) if ent else "-", nombre(do) if sal else "-"))'
  D="$("$VENV_PY" -I -c "$SONDA_DISPOSITIVOS" 2>"$TMP/sd.err" | tail -n 1)"
  ENT="$(printf '%s' "$D" | sed -n 's/.*entradas=\([0-9]*\).*/\1/p')"
  SAL="$(printf '%s' "$D" | sed -n 's/.*salidas=\([0-9]*\).*/\1/p')"
  N_ENT="$(printf '%s' "$D" | sed -n 's/.* entrada=\(.*\) salida=.*/\1/p')"
  N_SAL="$(printf '%s' "$D" | sed -n 's/.* salida=\(.*\)$/\1/p')"
  if [[ ! "$ENT" =~ ^[0-9]+$ ]] || [[ ! "$SAL" =~ ^[0-9]+$ ]]; then
    resultado FALLO 5 "No pude listar los dispositivos de audio (sounddevice)" \
      "Pega este informe a Savia: el final del error va debajo."
    tail -n 3 "$TMP/sd.err" | while IFS= read -r l; do detalle "| $l"; done
  elif [ "$ENT" -eq 0 ] || [ "$SAL" -eq 0 ]; then
    resultado FALTA 5 "Audio: $ENT entradas y $SAL salidas" \
      "Conecta o activa un micrófono y unos altavoces o auriculares (Ajustes del Sistema > Sonido) y vuelve a lanzar la comprobación."
  else
    HACER_SONIDO=0
    case "$AUDIO" in
      si) HACER_SONIDO=1 ;;
      preguntar)
        if [ -t 0 ]; then
          printf '¿Hago la prueba de sonido? Sonará un tono de 1 s y grabaré 2 s que no se guardan. [S/n] '
          read -r r
          case "$r" in n|N|no|No|NO) ;; *) HACER_SONIDO=1 ;; esac
        fi ;;
    esac
    BASE="Audio: $ENT entradas y $SAL salidas; por defecto entra «$N_ENT» y sale «$N_SAL»"
    if [ "$HACER_SONIDO" != 1 ]; then
      resultado OK 5 "$BASE (prueba de sonido no hecha)"
    else
      [ -t 0 ] && echo "Escucha el tono y, durante los 2 s siguientes, di algo en voz alta."
      SONDA_SONIDO='# SONDA_SONIDO
import numpy as np, sounddevice as sd
sr = 44100
t = np.arange(sr) / sr
try:
    sd.play((0.2 * np.sin(2 * np.pi * 440 * t)).astype("float32"), sr)
    sd.wait()
    tono = "ok"
except Exception:
    tono = "error"
try:
    rec = sd.rec(2 * sr, samplerate=sr, channels=1, dtype="float32")
    sd.wait()
    rms = float(np.sqrt(np.mean(np.square(rec))))
    del rec
    print("tono=%s rms=%.4f" % (tono, rms))
except Exception:
    print("tono=%s rms=error" % tono)'
      S="$("$VENV_PY" -I -c "$SONDA_SONIDO" 2>/dev/null | tail -n 1)"
      TONO="$(printf '%s' "$S" | sed -n 's/.*tono=\([^ ]*\).*/\1/p')"
      RMS="$(printf '%s' "$S" | sed -n 's/.*rms=\([^ ]*\).*/\1/p')"
      OIDO="sin preguntar"
      if [ -t 0 ] && [ "$TONO" = ok ]; then
        printf '¿Has oído el tono? [S/n] '
        read -r r
        case "$r" in n|N|no|No|NO) OIDO="no" ;; *) OIDO="oído" ;; esac
      fi
      if [ "$TONO" != ok ] || [ "$OIDO" = no ]; then
        resultado FALLO 5 "$BASE; el tono no se oyó (tono=$TONO)" \
          "Sube el volumen o elige la salida en Ajustes del Sistema > Sonido > Salida y repite."
      elif [ -z "$RMS" ] || [ "$RMS" = error ]; then
        resultado FALLO 5 "$BASE; la grabación de 2 s falló" \
          "Revisa el paso 4 (micrófono) y repite."
      elif [ "$RMS" = "0.0000" ]; then
        resultado FALLO 5 "$BASE; tono $OIDO, pero la grabación llegó en silencio absoluto (nivel $RMS)" \
          "macOS entrega silencio cuando falta el permiso de micrófono: revisa el paso 4 y repite."
      else
        resultado OK 5 "$BASE; tono $OIDO; grabación de 2 s con nivel $RMS, descartada sin guardarla"
      fi
    fi
  fi
fi

# --- 7 (antes). Caché de modelos: foto previa ----------------------------------------
# La app descarga donde dice huggingface_hub (HF_HUB_CACHE, si no HF_HOME/hub) pero
# borra en ~/.cache/huggingface/hub (model_manager.py): se miran todos los sitios.
HUBS="${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}
$HOME/.cache/huggingface/hub"
cache_modelos() {
  printf '%s\n' "$HUBS" | sort -u | while IFS= read -r hub; do
    [ -n "$hub" ] && [ -d "$hub" ] && ls -1 "$hub" 2>/dev/null
  done | grep -iE '^models--.*(whisper|kokoro)' | sort -u
  return 0
}
cache_modelos > "$TMP/cache-antes.txt"

# --- 6. Arranque de la app con tiempo límite y cierre --------------------------------
APP_CARGA_WHISPER=0
if [ "$CON_APP" != 1 ]; then
  resultado OMITIDO 6 "Arranque de la app: omitido con --sin-app"
elif [ "$ENTORNO_OK" != 1 ]; then
  resultado "NO PROBADO" 6 "Arranque de la app: necesita el paso 2"
else
  [ -t 1 ] && echo "Arrancando Sonora $ESPERA_APP s en modo prueba (sin descargar modelos). Puede abrirse una ventana: no la toques, se cerrará sola."
  ( cd "$APP" && HF_HUB_OFFLINE=1 exec "$VENV_PY" src-pyloid/main.py ) >"$TMP/app.log" 2>&1 &
  APP_PID=$!
  pasos=$((ESPERA_APP * 5)); i=0; VIVA=1
  while [ "$i" -lt "$pasos" ]; do
    if ! kill -0 "$APP_PID" 2>/dev/null; then VIVA=0; break; fi
    sleep 0.2; i=$((i + 1))
  done
  LISTA=0
  grep -q 'About to call app.run' "$TMP/app.log" && LISTA=1
  grep -q 'Loading model:' "$TMP/app.log" && APP_CARGA_WHISPER=1
  if [ "$VIVA" = 0 ]; then
    wait "$APP_PID" 2>/dev/null; rc=$?; APP_PID=""
    resultado FALLO 6 "La app se cerró sola antes de ${ESPERA_APP} s (código $rc)" \
      "Pega este informe a Savia: el final del registro va debajo."
    tail -n 6 "$TMP/app.log" | while IFS= read -r l; do detalle "| $l"; done
  else
    kill -TERM "$APP_PID" 2>/dev/null
    j=0
    while kill -0 "$APP_PID" 2>/dev/null && [ "$j" -lt 50 ]; do sleep 0.2; j=$((j + 1)); done
    if kill -0 "$APP_PID" 2>/dev/null; then
      kill -KILL "$APP_PID" 2>/dev/null; wait "$APP_PID" 2>/dev/null; APP_PID=""
      resultado FALLO 6 "La app arrancó pero no se cerró en 10 s tras pedírselo; la cerré a la fuerza" \
        "Pega este informe a Savia."
    else
      wait "$APP_PID" 2>/dev/null; APP_PID=""
      if [ "$LISTA" = 1 ]; then
        resultado OK 6 "La app arrancó, siguió viva ${ESPERA_APP} s y se cerró al pedírselo"
      else
        resultado FALLO 6 "La app siguió viva ${ESPERA_APP} s pero no llegó a su bucle principal" \
          "Pega este informe a Savia: el final del registro va debajo."
        tail -n 6 "$TMP/app.log" | while IFS= read -r l; do detalle "| $l"; done
      fi
    fi
  fi
fi

# --- 7. Ningún modelo en caché (caché fría) -----------------------------------------
cache_modelos > "$TMP/cache-despues.txt"
NUEVOS="$(comm -13 "$TMP/cache-antes.txt" "$TMP/cache-despues.txt" 2>/dev/null || true)"
N_MODELOS="$(wc -l < "$TMP/cache-despues.txt" | tr -d ' ')"
if [ -n "$NUEVOS" ]; then
  resultado FALLO 7 "La prueba dejó modelos nuevos en caché: $(printf '%s' "$NUEVOS" | tr '\n' ' ')" \
    "Pega este informe a Savia: la app no debe descargar nada sin que lo pidas."
elif [ "$N_MODELOS" -gt 0 ]; then
  resultado AVISO 7 "Ya hay $N_MODELOS modelos de voz o Whisper en caché; la prueba de caché fría no vale en este equipo" \
    "No he borrado nada. Si quieres la prueba en frío, díselo a Savia antes de tocar la caché."
  sed 's/^/          /' "$TMP/cache-despues.txt" | sanear | tee -a "$LINEAS"
elif [ "$APP_CARGA_WHISPER" = 1 ]; then
  resultado AVISO 7 "Ningún modelo en caché, pero al arrancar la app intenta cargar Whisper. Aquí no descargó nada porque la lancé sin red de modelos (HF_HUB_OFFLINE=1); abierta a mano lo descargaría sin pedirlo." \
    "No abras la app a mano todavía: pega este informe a Savia."
else
  resultado OK 7 "Ningún modelo en caché: la voz (Kokoro) y Whisper se descargarán solo cuando lo pidas en Ajustes"
fi
if [ "$APP_CARGA_WHISPER" = 1 ] && { [ -n "$NUEVOS" ] || [ "$N_MODELOS" -gt 0 ]; }; then
  detalle "Ojo: al arrancar, la app intenta cargar Whisper. Aquí no descargó nada porque la lancé sin red de modelos; abierta a mano lo descargaría sin pedirlo."
fi

# --- Informe -------------------------------------------------------------------------
REV="$(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo '?')"
{
  echo "Sonora — primer arranque en Mac"
  echo "Fecha: $(date '+%Y-%m-%d %H:%M')  ·  Revisión del repositorio: $REV"
  echo
  cat "$LINEAS"
  echo
  echo "Resumen: $N_OK OK, $N_FALTA FALTA, $N_FALLO FALLO, $N_OTROS otros (aviso, omitido o no probado)"
  echo "Este informe no lleva correo, usuario, nombre del equipo ni rutas personales. Pégalo a Savia."
} | sanear > "$INFORME"

echo
echo "Resumen: $N_OK OK, $N_FALTA FALTA, $N_FALLO FALLO, $N_OTROS otros."
RUTA_INFORME="$(printf '%s\n' "$INFORME" | literal_sub prefijo "${HOME:-}" '~')"
echo "Informe guardado en $RUTA_INFORME. Para copiarlo, pega: pbcopy < $RUTA_INFORME"
echo "Luego pégalo en la conversación con Savia."

[ $((N_FALTA + N_FALLO)) -eq 0 ]
