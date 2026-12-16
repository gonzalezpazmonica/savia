#!/usr/bin/env bash
# ado-confirm.sh — puerta de confirmación para escrituras en Azure DevOps (Rule 3).
# Uso: ado_confirm_gate "<operación en una línea>"  (return 0 = aprobada, 1 = falta aprobación)
# Modelo: la aprobación es una FIRMA Ed25519 de (operación + nonce) hecha con una clave privada
# cifrada con una passphrase que solo conoce la persona (ado-approve.sh --init, en un TTY).
# La puerta solo guarda la clave pública: sin la passphrase no se puede fabricar una aprobación,
# ni con un PTY simulado ni escribiendo ficheros. El nonce se renueva por operación pendiente y la
# aprobación se consume (un solo uso, caduca en ADO_APPROVAL_TTL, 900 s): no es reutilizable.
# Sin clave pública registrada, ninguna escritura puede aprobarse (falla cerrado).
# LÍMITE CONOCIDO: la garantía es DISUASIÓN ante un agente que sigue los guiones, no una barrera
# frente a un proceso hostil del mismo usuario del sistema: ese puede escribir en ~/.savia/ado-approver
# (sustituir la clave pública), o ejecutar `ado-approve.sh --init` bajo un PTY si aún no hay clave.
# Por eso la persona hace --init ella misma, una vez, y custodia ese directorio fuera del agente.
# El directorio del aprobador no se lee del entorno (ver ado_approver_dir).
# Los campos de la operación se unen con espacios: dos operaciones con espacios en la ruta pueden colisionar.
# La operación debe ser de UNA línea: las multilínea se rechazan con error explícito.

ado_approval_dir() { printf '%s' "${AZDEVOPS_APPROVAL_DIR:-${HOME:-/tmp}/.savia/ado-approvals}"; }
# El directorio del aprobador NO se toma de ninguna variable de entorno (ni AZDEVOPS_APPROVER_DIR,
# ni BATS_*, ni $HOME): sale de la base de datos de usuarios. No hay vía de prueba en producción;
# los tests usan una copia parcheada de este fichero (ver tests/test-aud2-integraciones-pm.bats).
ado_approver_dir() {
  local h
  h="$(python3 -I -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)' 2>/dev/null)" || h=""
  printf '%s' "${h:-/nonexistent}/.savia/ado-approver"
}

# 0 si el proceso corre bajo un agente (variables de entorno de Claude Code/OpenCode/Codex o un
# ancestro cuyo nombre lo delata). Impide que un agente con PTY ejecute `ado-approve.sh --init` y
# fije su propia clave de confianza. Sigue siendo disuasión: un proceso hostil que se desligue del
# árbol y limpie el entorno la evita (ver LÍMITE CONOCIDO).
ado_agent_context() {
  # Falla cerrado: solo el veredicto explícito HUMANO devuelve 1; cualquier otro resultado (python3
  # ausente, error, salida vacía) cuenta como agente.
  # El intérprete y timeout se toman de rutas absolutas del sistema, no de PATH (un python3 falso en
  # PATH podría imprimir HUMANO), y con límite de 5 s (un cuelgue cuenta como agente).
  local v py="" tm="" c
  for c in /usr/bin/python3 /bin/python3; do [[ -x "$c" ]] && { py="$c"; break; }; done
  for c in /usr/bin/timeout /bin/timeout; do [[ -x "$c" ]] && { tm="$c"; break; }; done
  [[ -n "$py" && -n "$tm" ]] || return 0
  v="$("$tm" 5 "$py" -I - 2>/dev/null <<'PY'
import os
def verdict():
    for k in os.environ:
        if k in ("CLAUDECODE", "AI_AGENT", "CODEX_SANDBOX") or k.startswith(("CLAUDE_CODE_", "OPENCODE", "CODEX_")):
            return "AGENTE"
    pid = os.getppid()
    for _ in range(64):
        if pid <= 1: break
        try:
            comm = open(f"/proc/{pid}/comm").read().strip().lower()
            stat = open(f"/proc/{pid}/stat").read()
            pid = int(stat.rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
        if comm in ("claude", "opencode", "codex"):
            return "AGENTE"
    return "HUMANO"
print(verdict())
PY
)" || return 0
  [[ "$v" == "HUMANO" ]] && return 1
  return 0
}

ado_confirm_token() {
  python3 -I -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])' "$1"
}

# Consume la aprobación: 0 solo si existen pending (op+nonce) y ok (firma), es reciente y la firma
# sobre "op\nnonce" verifica con la clave pública. Siempre borra ok y pending.
ado_approval_consume() {  # <dir> <id> <op>
  python3 -I - "$1" "$2" "$3" "${ADO_APPROVAL_TTL:-900}" "$(ado_approver_dir)/pub.pem" <<'PY'
import os, subprocess, sys, tempfile, time
d, ident, op, ttl, pub = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
pend, sig = f"{d}/pending-{ident}", f"{d}/ok-{ident}.sig"
ok = False
try:
    if os.path.isfile(sig) and os.path.isfile(pend) and os.path.isfile(pub):
        fresh = time.time() - os.stat(sig).st_mtime <= ttl
        lines = open(pend, encoding="utf-8").read().split("\n")
        if fresh and lines[0] == op and len(lines) >= 2 and lines[1]:
            with tempfile.NamedTemporaryFile("w", delete=False, encoding="utf-8") as f:
                f.write(op + "\n" + lines[1]); msg = f.name
            try:
                r = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", pub, "-rawin",
                                    "-in", msg, "-sigfile", sig], capture_output=True)
                ok = r.returncode == 0
            finally:
                os.unlink(msg)
finally:
    for p in (sig, pend):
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
  mkdir -p "$dir" && printf '%s\n%s' "$op" "$(python3 -I -c 'import secrets;print(secrets.token_hex(16))')" > "$dir/pending-$tok" 2>/dev/null
  {
    echo "CONFIRMACIÓN REQUERIDA (Rule 3): escritura en Azure DevOps no ejecutada."
    echo "Operación: $op"
    echo "La persona debe aprobarla en su terminal (con su passphrase): bash scripts/ado-approve.sh $tok"
    echo "(primera vez: bash scripts/ado-approve.sh --init). Después relanzar esta misma orden."
  } >&2
  return 1
}
