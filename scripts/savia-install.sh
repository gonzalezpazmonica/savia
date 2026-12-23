#!/usr/bin/env bash
# savia-install.sh — SPEC-CONSOLIDACION R4: bootstrap central idempotente.
#
# Orquesta todos los instaladores de Savia de forma idempotente y registra
# cada paso en el log de instalación (R3) para que el siguiente arranque
# pueda auto-corregir lo que haya fallado.
#
# Pasos:
#   1. memory-deps            (apt/pip deps opcionales — salto silencioso si no)
#   2. automations init-defaults + orquestador diario (loops "saltan solos")
#   3. opencode-install --link-only  (plugin savia-gates)
#   4. setup-merge-drivers     (reglas merge para .confidentiality-signature)
#   5. savia-memory-bootstrap  (store canónico ../.savia-memory)
#
# CRIT-001: nunca contacta proveedores cloud; si algo requiere red (deps,
# opencode download) y falla, se registra y se continua (la funcionalidad
# local crítica no depende de ello).
#
# Usage:
#   savia-install.sh [--skip-ollama] [--dry-run] [--log] [--quiet]
# Exit: 0 ok (idempotente) · 1 incompleto (algún paso falló o falta su guion)
#       · 2 usage
# Opcionales (su ausencia no falla y el mensaje final los nombra): memory-deps
# y crontab.
set -uo pipefail

ROOT="${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$ROOT" || exit 2
LOG="$ROOT/scripts/savia-bootstrap-log.sh"
DRY_RUN=0
QUIET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-ollama) SKIP_OLLAMA=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --quiet) QUIET=1 ;;
    --log) : ;;
    *) echo "usage: $0 [--skip-ollama] [--dry-run] [--quiet]" >&2; exit 2 ;;
  esac
  shift
done

# Cita un valor para sh: comillas simples, cada ' como '\''.
sh_quote() { local s=${1//\'/\'\\\'\'}; printf "'%s'" "$s"; }
say() { [[ "$QUIET" -eq 1 ]] || echo "$*"; }
log() {
  local step="$1" code="$2" msg="${3:-}"
  [[ -x "$LOG" ]] && bash "$LOG" write "$step" "$code" "$msg" >/dev/null 2>&1 || true
}
FAILED_STEPS=()
SKIPPED_OPTIONAL=()
missing_step() {
  # Guion de un paso obligatorio ausente o no ejecutable: cuenta como fallido.
  log "$1" 2 "script ausente"
  say "── $1: ⚠ fail (script ausente o no ejecutable)"
  FAILED_STEPS+=("$1")
}
run_step() {
  # run_step STEP DESC cmd...
  local step="$1" desc="$2"; shift 2
  say "── $step: $desc"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    say "   DRY-RUN: $*"
    log "$step" 0 "dry-run"
    return 0
  fi
  if "$@" >/dev/null 2>&1; then
    say "   ✓"
    log "$step" 0 "$desc"
  else
    say "   ⚠ fail (registrado, no bloquea)"
    log "$step" 1 "$desc"
    FAILED_STEPS+=("$step")
  fi
}

log "savia-install" 0 "start"
say "Savia install — bootstrap central (idempotente)"

# 0. Node runtime (CRIT-001, infra propia). SaviaVaults CLI (recall, cúpulas,
#    grafo) requiere node >= 22. Si no hay node en PATH, se instala en
#    ~/.savia/node (offline-ready tras primera descarga). Falla abierto si no
#    hay red y node falta (el resto del bootstrap continúa).
if ! command -v node >/dev/null 2>&1 && [[ ! -x "$HOME/.savia/node/bin/node" ]]; then
  say "── node-detect: node ausente — instalando en ~/.savia/node (infra propia)..."
  mkdir -p "$HOME/.savia/node"
  # Directorio propio 0700 (mktemp -d): sin nombre fijo en /tmp que otro usuario
  # pueda sembrar con un symlink que curl -o seguiría.
  NODE_TMP_ROOT="${TMPDIR:-/tmp}"
  NODE_TMP="$(mktemp -d "$NODE_TMP_ROOT/savia-node.XXXXXX" 2>/dev/null)" || NODE_TMP=""
  # Borrado contenido (L13): safe_rm_rf; sin la librería el temporal se deja (falla cerrado).
  node_tmp_clean() {
    [[ -n "$NODE_TMP" ]] || return 0
    # shellcheck source=lib/path-contain.sh
    if source "$(dirname "${BASH_SOURCE[0]}")/lib/path-contain.sh" 2>/dev/null; then
      safe_rm_rf "$NODE_TMP_ROOT" "$NODE_TMP" \
        || echo "WARN: no se pudo limpiar el temporal $NODE_TMP (safe_rm_rf falló o lo rechazó)" >&2
    else
      echo "WARN: path-contain.sh no disponible; temporal $NODE_TMP sin limpiar" >&2
    fi
    return 0  # la instalación no se aborta por la limpieza
  }
  if [[ -n "$NODE_TMP" ]] \
     && curl -fsSL --max-time 90 "https://nodejs.org/dist/v22.14.0/node-v22.14.0-linux-x64.tar.xz" -o "$NODE_TMP/node.tar.xz" 2>/dev/null \
     && tar -xJf "$NODE_TMP/node.tar.xz" -C "$HOME/.savia/node" --strip-components=1 2>/dev/null; then
    node_tmp_clean
    say "── node-detect: node $( "$HOME/.savia/node/bin/node" --version 2>/dev/null || echo '?') instalado local"
    log "node-detect" 0 "node instalado en ~/.savia/node"
  else
    node_tmp_clean
    say "── node-detect: no se pudo descargar node (sin red) — recall/grafo degradados hasta instalar node"
    log "node-detect" 3 "node ausente y descarga no disponible"
    FAILED_STEPS+=("node-detect")
  fi
else
  log "node-detect" 0 "node ya disponible ($(node --version 2>/dev/null || echo 'local'))"
fi
if [[ -x "$HOME/.savia/node/bin/node" ]]; then
  export PATH="$HOME/.savia/node/bin:$PATH"
  log "node-detect" 0 "node en PATH desde ~/.savia/node"
fi

# 1. memory deps opcionales
if [[ -x "$ROOT/scripts/install-memory-deps.sh" ]]; then
  run_step "memory-deps" "deps de memoria (vector)" bash "$ROOT/scripts/install-memory-deps.sh"
else
  log "memory-deps" 2 "script ausente"
  SKIPPED_OPTIONAL+=("memory-deps")
fi

# 2. automations defaults + orquestador diario ("saltan solos")
if [[ -x "$ROOT/scripts/savia-automations.sh" ]]; then
  run_step "automations-defaults" "tareas por defecto" bash "$ROOT/scripts/savia-automations.sh" init-defaults
  # orquestador diario (P8): cron humano "daily 08:30" ya normalizado por R1
  have_orch=$("$ROOT/scripts/savia-automations.sh" list 2>/dev/null | grep -c "sagi-orquestador-diario" || true)
  if [[ "$have_orch" -eq 0 ]]; then
    run_step "orchestrator-daily" "orquestador SAGI diario (LLM local)" \
      env SAVIA_AUTOMATIONS_DIR="$ROOT/.savia/automations" "$ROOT/scripts/savia-automations.sh" create \
        --name sagi-orquestador-diario --schedule 'daily 08:30' \
        --instructions 'Ejecutar el orquestador SAGI con LLM local (bash scripts/savia-orchestrator.sh --task "consolidar aprendizaje" --decide llm --iterations 1). CRIT-001: solo Ollama 127.0.0.1:11434, NUNCA cloud.'
  else
    log "orchestrator-daily" 0 "ya existe"
  fi
  # materializar next_run
  run_step "automations-compute" "recalcular next_run (R1)" bash "$ROOT/scripts/savia-automations.sh" compute
else
  missing_step "automations"
fi

# 3. plugin opencode savia-gates
if [[ -x "$ROOT/scripts/opencode-install.sh" ]]; then
  run_step "opencode-link" "plugin savia-gates" bash "$ROOT/scripts/opencode-install.sh" --link-only
else
  missing_step "opencode"
fi

# 4. merge drivers
if [[ -x "$ROOT/scripts/setup-merge-drivers.sh" ]]; then
  run_step "merge-drivers" "driver .confidentiality-signature" bash "$ROOT/scripts/setup-merge-drivers.sh"
else
  missing_step "merge-drivers"
fi

# 5. memory bootstrap (store canónico)
if [[ -x "$ROOT/scripts/savia-memory-bootstrap.sh" ]]; then
  run_step "memory-bootstrap" "store canónico ../.savia-memory" bash "$ROOT/scripts/savia-memory-bootstrap.sh"
else
  missing_step "memory-bootstrap"
fi

# 6. crontab físico para automations (P8: ejecución en el momento, no solo al
#    abrir sesión). Opcional: si no hay crontab disponible, falla abierto.
if command -v crontab >/dev/null 2>&1; then
  marker="# >>> savia-automations-run-due >>>"
  end_marker="# <<< savia-automations-run-due <<<"
  # cron ejecuta la línea con sh: la ruta va citada para sh, nunca en crudo.
  q_root="$(sh_quote "$ROOT")"
  q_log="$(sh_quote "$ROOT/output/install-logs/automations.log")"
  entry="*/30 * * * * cd $q_root && bash scripts/savia-automations.sh run-due --max 2 >> $q_log 2>&1"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "automations-cron" 0 "dry-run"
    say "── automations-cron: crontab run-due (idempotente) ✓"
  # Remove old block then append new (idempotente)
  elif ( crontab -l 2>/dev/null | awk -v s="$marker" -v e="$end_marker" '
        $0==s {skip=1; next} $0==e {skip=0; next} skip==0 {print}
      '
      printf '%s\n%s\n%s\n' "$marker" "$entry" "$end_marker"
    ) | crontab - 2>/dev/null; then
    log "automations-cron" 0 "crontab run-due cada 30 min instalado"
    say "── automations-cron: crontab run-due (idempotente) ✓"
  else
    log "automations-cron" 1 "crontab rechazó la entrada run-due"
    say "── automations-cron: ⚠ fail (crontab rechazó la entrada)"
    FAILED_STEPS+=("automations-cron")
  fi
else
  log "automations-cron" 2 "crontab no disponible (opcional)"
  say "── automations-cron: crontab no disponible (opcional, usa SessionStart)"
  SKIPPED_OPTIONAL+=("automations-cron")
fi

say ""
skipped=""
[[ ${#SKIPPED_OPTIONAL[@]} -eq 0 ]] || skipped=" (opcionales omitidos: ${SKIPPED_OPTIONAL[*]})"
if [[ ${#FAILED_STEPS[@]} -eq 0 ]]; then
  log "savia-install" 0 "done"
  say "Savia install completado.$skipped Ver: output/install-logs/ o ~/.savia/install.log"
else
  log "savia-install" 1 "done con fallos: ${FAILED_STEPS[*]}"
  # A stderr y también con --quiet: un fallo no se silencia.
  echo "Savia install incompleto, pasos fallidos: ${FAILED_STEPS[*]}$skipped. Ver: output/install-logs/ o ~/.savia/install.log" >&2
  exit 1
fi
exit 0