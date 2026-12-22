#!/usr/bin/env bash
# ado-confirm.sh — puerta de confirmación para escrituras en Azure DevOps (Rule 3).
# Uso: ado_confirm_gate "<operación en una línea>"  (return 0 = aprobada, 1 = falta aprobación)
# Modelo: la aprobación es una FIRMA Ed25519 de (operación + nonce) hecha con una clave privada
# cifrada con una passphrase que solo conoce la persona (ado-approve.sh --init, en un TTY).
# La puerta solo guarda la clave pública: sin la passphrase no se puede fabricar una firma que
# verifique, ni con un PTY simulado ni escribiendo ficheros (la verificación usa python3 y openssl
# por ruta absoluta y con el entorno saneado: ni PATH ni LD_*/PYTHON* del agente la falsean). El nonce se renueva por operación pendiente y la
# aprobación se consume (un solo uso, caduca en ADO_APPROVAL_TTL, 900 s): no es reutilizable.
# Sin clave pública registrada, ninguna escritura puede aprobarse (falla cerrado).
# LÍMITE CONOCIDO: la garantía es DISUASIÓN ante un agente que sigue los guiones, no una barrera
# frente a un proceso hostil del mismo usuario del sistema: ese puede escribir en ~/.savia/ado-approver
# (sustituir la clave pública), o ejecutar `ado-approve.sh --init` bajo un PTY si aún no hay clave.
# Por eso la persona hace --init ella misma, una vez, y custodia ese directorio fuera del agente.
# El directorio del aprobador no se lee del entorno (ver ado_approver_dir). AZDEVOPS_APPROVAL_DIR
# solo desvía dónde se guardan pending/firma: sin la clave privada no produce una firma válida.
# Los campos de la operación se unen con espacios: dos operaciones con espacios en la ruta pueden colisionar.
# La operación debe ser de UNA línea: las multilínea se rechazan con error explícito.

# Ejecutables de confianza: ruta absoluta (nunca por PATH) y entorno saneado en el hijo. Si no están
# en /usr/bin ni /bin, falla cerrado (127).
_ado_bin() {
  local d
  for d in /usr/bin /bin; do [[ -x "$d/$1" ]] && { printf '%s' "$d/$1"; return 0; }; done
  return 127
}
# python3 aislado (-I), por ruta absoluta, sin variables LD_*/PYTHON*/GCONV_* ni PATH del agente.
_ado_py() {
  local py k
  py="$(_ado_bin python3)" || return 127
  (
    while IFS= read -r k; do
      case "$k" in LD_*|PYTHON*|GCONV_PATH|LOCPATH|NLSPATH|HOSTALIASES|RES_OPTIONS) unset "$k" ;; esac
    done < <(compgen -e)
    PATH=/usr/bin:/bin
    exec "$py" -I "$@"
  )
}

ado_approval_dir() { printf '%s' "${AZDEVOPS_APPROVAL_DIR:-${HOME:-/tmp}/.savia/ado-approvals}"; }
# El directorio del aprobador NO se toma de ninguna variable de entorno (ni AZDEVOPS_APPROVER_DIR,
# ni BATS_*, ni $HOME): sale de la base de datos de usuarios. No hay vía de prueba en producción;
# los tests usan una copia parcheada de este fichero (ver tests/test-aud2-integraciones-pm.bats).
ado_approver_dir() {
  local h
  h="$(_ado_py -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)' 2>/dev/null)" || h=""
  printf '%s' "${h:-/nonexistent}/.savia/ado-approver"
}

# 0 si el proceso corre bajo un agente (variables de entorno de Claude Code/OpenCode/Codex o un
# ancestro cuyo nombre lo delata). Impide que un agente con PTY ejecute `ado-approve.sh --init` y
# fije su propia clave de confianza. Sigue siendo disuasión: un proceso hostil que se desligue del
# árbol y limpie el entorno la evita (ver LÍMITE CONOCIDO).
ado_agent_context() {
  # Sin intérprete externo: ni PATH, ni PYTHONPATH, ni LD_PRELOAD/LD_AUDIT/LD_LIBRARY_PATH de un
  # proceso hijo pueden falsear el veredicto (Codex r4 P1). Todo se decide con builtins de bash:
  # entorno exportado y recorrido de ancestros por /proc. Falla cerrado: si no se puede leer
  # /proc, o el recorrido no llega a init, cuenta como agente.
  local k pid=$PPID stat comm i rest
  while IFS= read -r k; do
    case "$k" in
      CLAUDECODE|AI_AGENT|CODEX_SANDBOX|CLAUDE_CODE_*|OPENCODE*|CODEX_*) return 0 ;;
    esac
  done < <(compgen -e)
  [[ -r /proc/self/stat ]] || return 0
  for ((i = 0; i < 64; i++)); do
    [[ "$pid" =~ ^[0-9]+$ ]] || return 0
    ((pid <= 1)) && return 1
    IFS= read -r comm < "/proc/$pid/comm" 2>/dev/null || return 0
    IFS= read -r stat < "/proc/$pid/stat" 2>/dev/null || return 0
    case "${comm,,}" in claude|opencode|codex) return 0 ;; esac
    rest="${stat##*) }"      # "S ppid ..."
    rest="${rest#* }"
    pid="${rest%% *}"
  done
  return 0
}

ado_confirm_token() {
  _ado_py -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])' "$1"
}

# Consume la aprobación: 0 solo si existen pending (op+nonce) y ok (firma), es reciente y la firma
# sobre "op\nnonce" verifica con la clave pública. Siempre borra ok y pending; el consumo es un claim atómico (rename),
# seguro ante concurrencia.
ado_approval_consume() {  # <dir> <id> <op>
  local ssl; ssl="$(_ado_bin openssl)" || return 1
  _ado_py - "$1" "$2" "$3" "${ADO_APPROVAL_TTL:-900}" "$(ado_approver_dir)/pub.pem" "$ssl" <<'PY'
import os, stat, subprocess, sys, tempfile, time
d, ident, op, ttl, pub, ssl = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5], sys.argv[6]
pend, sig = f"{d}/pending-{ident}", f"{d}/ok-{ident}.sig"
# Claim atómico: rename() es atómico en POSIX; solo UN consumidor concurrente se lleva cada fichero
# (el resto recibe ENOENT y falla cerrado). Verificar y borrar ya no son pasos separables.
claim = f"{d}/.claim-{ident}-{os.getpid()}-{time.time_ns()}"
csig, cpend = claim + ".sig", claim + ".pending"
got_sig = got_pend = False
ok = False
try:
    try: os.rename(sig, csig); got_sig = True
    except OSError: pass
    try: os.rename(pend, cpend); got_pend = True
    except OSError: pass
    def regular(p):  # lstat: un enlace simbólico no cuenta como fichero del aprobador
        return stat.S_ISREG(os.lstat(p).st_mode)
    if got_sig and got_pend and regular(csig) and regular(cpend) and regular(pub):
        fresh = time.time() - os.stat(csig).st_mtime <= ttl
        lines = open(cpend, encoding="utf-8").read().split("\n")
        if fresh and lines[0] == op and len(lines) >= 2 and lines[1]:
            with tempfile.NamedTemporaryFile("w", delete=False, encoding="utf-8") as f:
                f.write(op + "\n" + lines[1]); msg = f.name
            try:
                r = subprocess.run([ssl, "pkeyutl", "-verify", "-pubin", "-inkey", pub, "-rawin",
                                    "-in", msg, "-sigfile", csig], capture_output=True,
                                   env={"PATH": "/usr/bin:/bin"})
                ok = r.returncode == 0
            finally:
                os.unlink(msg)
except OSError:
    ok = False
finally:
    for p, got in ((csig, got_sig), (cpend, got_pend)):
        if got:
            try: os.unlink(p)
            except OSError: pass
sys.exit(0 if ok else 1)
PY
}

ado_confirm_gate() {
  local op="$1" tok dir
  if [[ "$op" == *$'\n'* ]]; then
    echo "Error: la operación debe ser de una sola línea para poder mostrarla y aprobarla; reformula el valor (sin saltos de línea o compactado)." >&2
    return 1
  fi
  if [[ "$op" == *[[:cntrl:]]* ]]; then
    echo "Error: la operación contiene caracteres de control (retorno de carro, ESC, tabulador...) que falsearían lo que ve la persona al aprobar; quítalos del valor." >&2
    return 1
  fi
  tok="$(ado_confirm_token "$op")" || { echo "Error: no se pudo calcular el identificador de la operación" >&2; return 1; }
  [[ -n "$tok" ]] || return 1
  dir="$(ado_approval_dir)"
  ado_approval_consume "$dir" "$tok" "$op" && return 0
  mkdir -p "$dir" && printf '%s\n%s' "$op" "$(_ado_py -c 'import secrets;print(secrets.token_hex(16))')" > "$dir/pending-$tok" 2>/dev/null
  {
    echo "CONFIRMACIÓN REQUERIDA (Rule 3): escritura en Azure DevOps no ejecutada."
    echo "Operación: $op"
    echo "Primera vez: bash scripts/ado-approve.sh --init. Después relanzar esta misma orden."
    echo "La persona debe aprobarla en su terminal (con su passphrase): bash scripts/ado-approve.sh $tok"
  } >&2
  return 1
}
