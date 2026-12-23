#!/bin/bash
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"
# ────────────────────────────────────────────────────────────────────────────
# PreToolUse Hook: agent-dispatch-validate.sh
# Valida que los prompts enviados a subagentes contengan contexto requerido.
# Previene que agentes creen ficheros sin cumplir convenciones del proyecto.
# Profile tier: strict
# ────────────────────────────────────────────────────────────────────────────

INPUT=$(cat)
# Fail-closed: entrada vacía o JSON ilegible no se puede validar → se bloquea
# (en cualquier perfil: antes el JSON roto pasaba sin ninguna comprobación).
if [ -z "$INPUT" ] || ! printf '%s' "$INPUT" | jq -r '.tool_name // empty' >/dev/null 2>&1; then
  # JSON legible pero sin forma de objeto: mismo bloqueo, con el motivo exacto (#1822).
  if [ -n "$INPUT" ] && printf '%s' "$INPUT" | jq -e . >/dev/null 2>&1; then
    echo "BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed)." >&2
  else
    echo "BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed)." >&2
  fi
  exit 2
fi
TOOL_NAME=$(printf '%s' "$INPUT" | jq -r 'if type=="object" and (.tool_name|type)=="string" then .tool_name else empty end' 2>/dev/null) || TOOL_NAME=""

# ── SE-313 S7c: dispatch tracing (non-blocking) ──────────────────────────
# Resuelve el modelo del subagente, verifica contra config/model-registry.json
# y emite dispatch.resolved | dispatch.failed a telemetry-events.jsonl.
# Nunca bloquea: los errores de resolución se advierten y se registran.
# Se ejecuta ANTES del profile gate: la telemetría no depende del perfil.
if [ "$TOOL_NAME" = "Task" ] || [ "$TOOL_NAME" = "Agent" ]; then
  AGENT_TYPE=$(echo "$INPUT" | jq -r '.tool_input.agent // .tool_input.subagent_type // empty')
  if [ -n "$AGENT_TYPE" ]; then
    GATE="$CLAUDE_PROJECT_DIR/scripts/subagent-dispatch-gate.sh"
    if [ -x "$GATE" ]; then
      # El gate deriva el tier del frontmatter del agente si no se pasa --tier.
      bash "$GATE" --agent "$AGENT_TYPE" >/dev/null 2>&1 || \
        echo "⚠ [SE-313] dispatch de '$AGENT_TYPE' con modelo no resoluble — ver output/telemetry-events.jsonl" >&2
    fi
  fi
fi

# ── Fail-closed estructural (todos los perfiles salvo minimal) ───────────
# Corre antes del profile gate strict: entrada ilegible o malformada no pasa.
if [ "${SAVIA_HOOK_PROFILE:-standard}" != "minimal" ]; then
  if [ -z "$INPUT" ] || ! printf '%s' "$INPUT" | jq -e . >/dev/null 2>&1; then
    echo "BLOQUEADO [Agent Dispatch]: entrada vacía o JSON ilegible, no se puede validar (fail-closed)." >&2
    exit 2
  fi
  if [ -z "$TOOL_NAME" ]; then
    echo "BLOQUEADO [Agent Dispatch]: entrada JSON sin tool_name válido (fail-closed)." >&2
    exit 2
  fi
  if [ "$TOOL_NAME" = "Task" ] || [ "$TOOL_NAME" = "Agent" ]; then
    _ptype=$(printf '%s' "$INPUT" | jq -r 'if (.tool_input|type)=="object" then (.tool_input.prompt|type) else "null" end' 2>/dev/null)
    _pempty=$(printf '%s' "$INPUT" | jq -r 'if (.tool_input.prompt|type)=="string" and .tool_input.prompt=="" then "1" else "0" end' 2>/dev/null)
    if [ "$_ptype" = "null" ] || [ "$_pempty" = "1" ]; then
      echo "BLOQUEADO [Agent Dispatch]: falta tool_input.prompt en la invocación de agente (fail-closed)." >&2
      exit 2
    fi
    if [ "$_ptype" != "string" ]; then
      echo "BLOQUEADO [Agent Dispatch]: tool_input.prompt debe ser texto (fail-closed)." >&2
      exit 2
    fi
  fi
fi

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "strict"
fi

# Solo aplica al tool Task (subagentes)
if [ "$TOOL_NAME" != "Task" ] && [ "$TOOL_NAME" != "Agent" ]; then
  exit 0
fi

PROMPT=$(echo "$INPUT" | jq -r '.tool_input.prompt // empty')
if [ -z "$PROMPT" ]; then
  exit 0
fi

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
CHECKLIST="$PROJECT_DIR/docs/rules/domain/agent-dispatch-checklist.md"
WARNINGS=""
ERRORS=""

# ── Helper: comprobar si el prompt menciona un patrón ──────────────────
prompt_contains() {
  grep -qiE "$1" < <(echo "$PROMPT")
}

# ── Intención de solo lectura: marca explícita ───────────────────────────
# Las reglas 1-3 y 5 detectan menciones de rutas, no escrituras. Quien encarga
# un trabajo de solo lectura lo declara empezando el prompt con «[solo-lectura]»
# o «[read-only]». Sin la marca se aplican todas las comprobaciones. No se
# deduce de los verbos del texto: una lista de verbos de escritura siempre deja
# alguno fuera y falla en abierto (decisión de la operadora, 2026-10-29, #1412).
READ_ONLY=0
_prompt_head="${PROMPT#"${PROMPT%%[![:space:]]*}"}"
case "$_prompt_head" in
  "[solo-lectura]"*|"[read-only]"*) READ_ONLY=1 ;;
esac

# ── 1. Si el agente va a crear commands (.opencode/commands/) ────────────
if [ "$READ_ONLY" -eq 0 ] && prompt_contains 'commands/.*\.md|crear.*command|create.*command'; then
  if ! prompt_contains 'name:|^name:|frontmatter.*name'; then
    ERRORS+="⚠ DISPATCH: prompt crea commands pero no menciona campo 'name' en frontmatter.\n"
    ERRORS+="  Añadir al prompt: 'Frontmatter obligatorio: name, description'\n"
  fi
  if ! prompt_contains 'description:|frontmatter'; then
    ERRORS+="⚠ DISPATCH: prompt crea commands sin mencionar frontmatter requerido.\n"
  fi
  # Sugerir incluir ejemplo de comando existente
  if ! prompt_contains 'ejemplo|example|como.*existente|existing.*pattern|head.*commands'; then
    WARNINGS+="💡 DISPATCH: prompt crea commands sin referenciar un ejemplo existente como modelo.\n"
  fi
fi

# ── 2. Si el agente va a modificar CHANGELOG.md ───────────────────────
if [ "$READ_ONLY" -eq 0 ] && prompt_contains 'CHANGELOG|changelog'; then
  if ! prompt_contains 'versión actual|current version|última versión|latest version|top|inicio'; then
    WARNINGS+="💡 DISPATCH: prompt modifica CHANGELOG sin indicar leer la versión actual primero.\n"
  fi
  if ! prompt_contains 'descendente|descending|orden|order'; then
    ERRORS+="⚠ DISPATCH: prompt modifica CHANGELOG sin mencionar orden descendente de versiones.\n"
  fi
  if ! prompt_contains 'solo insertar|only insert|no reemplazar|nunca reemplazar|append|prepend'; then
    ERRORS+="⚠ DISPATCH: prompt modifica CHANGELOG sin prohibir reemplazo completo del fichero.\n"
  fi
fi

# ── 3. Si el agente va a crear skills (.opencode/skills/) ───────────────
if [ "$READ_ONLY" -eq 0 ] && prompt_contains 'skills/.*SKILL\.md|crear.*skill|create.*skill'; then
  if ! prompt_contains '150 líneas|150 lines|max.*150|≤.*150'; then
    WARNINGS+="💡 DISPATCH: prompt crea skills sin mencionar límite de 150 líneas.\n"
  fi
  if ! prompt_contains 'DOMAIN\.md|domain.*doc|clara.*philosophy'; then
    WARNINGS+="💡 DISPATCH: prompt crea skill sin mencionar DOMAIN.md (Clara Philosophy).\n"
  fi
fi

# ── 4. Si el agente va a hacer git push/PR/merge ─────────────────────
if prompt_contains 'git push|gh pr|merge'; then
  if ! prompt_contains 'validate-ci-local|pipeline|CI|lint'; then
    WARNINGS+="💡 DISPATCH: prompt incluye push/PR sin mencionar validación CI local previa.\n"
  fi
fi

# ── 5. Si el agente va a crear rules (docs/rules/) ────────────────
if [ "$READ_ONLY" -eq 0 ] && prompt_contains 'rules/.*\.md|crear.*rule|create.*rule'; then
  if ! prompt_contains '150 líneas|150 lines|max.*150|≤.*150'; then
    WARNINGS+="💡 DISPATCH: prompt crea rules sin mencionar límite de líneas.\n"
  fi
fi

# ── Output ─────────────────────────────────────────────────────────────
if [ -n "$ERRORS" ] || [ -n "$WARNINGS" ]; then
  echo "" >&2
  echo "═══ Agent Dispatch Validation ═══" >&2
  if [ -n "$ERRORS" ]; then
    echo -e "$ERRORS" >&2
  fi
  if [ -n "$WARNINGS" ]; then
    echo -e "$WARNINGS" >&2
  fi
  echo "Ref: docs/rules/domain/agent-dispatch-checklist.md" >&2
  echo "═════════════════════════════════" >&2

  # Errores bloquean (exit 2), warnings solo informan (exit 0)
  if [ -n "$ERRORS" ]; then
    exit 2
  fi
fi

exit 0
