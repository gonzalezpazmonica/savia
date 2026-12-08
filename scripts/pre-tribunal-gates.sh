#!/usr/bin/env bash
# pre-tribunal-gates.sh — SE-251: deterministic pre-tribunal gates
#
# Usage:
#   bash scripts/pre-tribunal-gates.sh --decision <merge|deploy|devops> --context <json>
#   bash scripts/pre-tribunal-gates.sh --help
#
# Exit codes:
#   0  PASS — all gates passed, tribunal can be invoked
#   1  BLOCK — a gate failed, escalate to human
#   2  SKIP — decision type not classified as critical, normal flow
#
# Output JSON:
#   {"gate":"G1","verdict":"BLOCK","reason":"...","escalate_to":"human"}
#   {"gate":"ALL","verdict":"PASS","reason":"all gates passed"}
#
# Reference: SE-251 docs/propuestas/SE-251-hard-gates-pre-tribunal.md

set -uo pipefail

DECISION=""
CONTEXT_JSON="{}"
PRETRIBUNAL_GATES_ENABLED="${PRETRIBUNAL_GATES_ENABLED:-true}"
RISK_GATE_THRESHOLD="${RISK_GATE_THRESHOLD:-0.8}"
SPEC_GATE_ENABLED="${SPEC_GATE_ENABLED:-true}"
# Rutas junto a este guion, no relativas al directorio actual: G2 no puede
# depender de desde dónde se invoque la puerta.
_PTG_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RISK_SCORING_SCRIPT="$_PTG_DIR/risk-scoring.sh"
SAVIA_ENV_SCRIPT="$_PTG_DIR/savia-env.sh"
G2_GITHUB_REVIEWER="$_PTG_DIR/lib/g2_github_reviewer.py"

show_usage() {
  cat <<USG
Usage: pre-tribunal-gates.sh --decision <type> [--context <json>] [OPTIONS]

SE-251: Deterministic pre-tribunal gates for high-impact decisions.

Decision types:
  merge    PR merge to main/develop
  deploy   Infrastructure deployment
  devops   Write to Azure DevOps (PBI, sprint changes)

Options:
  --decision <type>     Decision type (required)
  --context <json>      JSON context with keys: spec_status, risk_score, source_branch, target_branch
  --help, -h            Show this help

Exit codes:
  0  PASS — proceed with tribunal
  1  BLOCK — escalate to human, skip tribunal
  2  SKIP — decision not critical, normal flow

Environment:
  PRETRIBUNAL_GATES_ENABLED=true   Set to false to disable all gates (tests)
  RISK_GATE_THRESHOLD=0.8          G3 risk score threshold
  SPEC_GATE_ENABLED=true           Set to false for projects without mandatory specs

Examples:
  pre-tribunal-gates.sh --decision merge --context '{"spec_status":"APPROVED","source_branch":"nido/se248"}'
  pre-tribunal-gates.sh --decision deploy --context '{"risk_score":0.9}'
  pre-tribunal-gates.sh --decision unknown-type
USG
}

emit_result() {
  local gate="$1" verdict="$2" reason="$3"
  printf '{"gate":"%s","verdict":"%s","reason":"%s","escalate_to":"%s"}\n' \
    "$gate" "$verdict" "$reason" "$([ "$verdict" = "BLOCK" ] && echo "human" || echo "none")"
}

# Parse args
while [[ $# -gt 0 ]]; do
  case "$1" in
    --decision)  DECISION="${2:-}"; shift 2 ;;
    --context)   CONTEXT_JSON="${2:-{}}"; shift 2 ;;
    --help|-h)   show_usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; show_usage >&2; exit 1 ;;
  esac
done

if [[ -z "$DECISION" ]]; then
  echo "ERROR: --decision is required" >&2
  show_usage >&2
  exit 1
fi

# SKIP if disabled
if [[ "$PRETRIBUNAL_GATES_ENABLED" == "false" ]]; then
  emit_result "ALL" "PASS" "gates disabled via PRETRIBUNAL_GATES_ENABLED=false"
  exit 0
fi

# SKIP for unrecognized decision types
case "$DECISION" in
  merge|deploy|devops) ;;
  *)
    emit_result "SKIP" "SKIP" "decision type '$DECISION' not classified as critical"
    exit 2
    ;;
esac

# Helper: extract JSON field (bash-only, no jq required)
json_field() {
  local json="$1" field="$2"
  echo "$json" | grep -oP "\"${field}\"\\s*:\\s*\"?[^,}\"]+\"?" | grep -oP ':\s*"?\K[^,"}\s]+' | head -1
}

# ── G1: Spec Approval Gate ────────────────────────────────────────────────────
if [[ "$SPEC_GATE_ENABLED" == "true" && "$DECISION" == "merge" ]]; then
  spec_status=$(json_field "$CONTEXT_JSON" "spec_status")
  if [[ -n "$spec_status" ]]; then
    case "$spec_status" in
      APPROVED|IMPLEMENTED) ;;  # pass
      PROPOSED|DRAFT|NONE|"")
        emit_result "G1" "BLOCK" "spec_status=$spec_status — feature requires APPROVED spec before merge"
        exit 1
        ;;
    esac
  fi
fi

# ── G2: Autonomous Reviewer Gate ─────────────────────────────────────────────
# Fail-closed: sin savia-env.sh no hay forma de resolver la revisora → bloquea.
if [[ ! -f "$SAVIA_ENV_SCRIPT" ]]; then
  emit_result "G2" "BLOCK" "savia-env.sh not found next to the gate — cannot resolve reviewer"
  exit 1
fi
{
  # La variable SAVIA_AUTONOMOUS_REVIEWER no autentica a nadie: cualquier agente puede
  # prefijarla al invocar esta puerta. Tampoco autentica el fichero de preferencias de la
  # persona: un agente con el mismo UID lo puede escribir. El handle se lee de ahí
  # (savia-env.sh, que ya lo filtra) y solo vale si GitHub confirma que tiene permiso write,
  # maintain o admin sobre este repositorio y no es un bot ni la identidad del agente
  # (scripts/lib/g2_github_reviewer.py).
  reviewer=$(env -u SAVIA_AUTONOMOUS_REVIEWER -u AUTONOMOUS_REVIEWER bash "$SAVIA_ENV_SCRIPT" reviewer 2>/dev/null || true)
  # @local-user es el centinela de savia-env.sh para «sin revisora»: nunca una
  # identidad. Se compara sin espacios ni comillas alrededor.
  reviewer_bare=$(printf '%s' "$reviewer" | tr -d '[:space:]"'\''')
  if [[ -z "$reviewer_bare" || "$reviewer_bare" == "@local-user" ]]; then
    emit_result "G2" "BLOCK" "AUTONOMOUS_REVIEWER unresolvable — cannot proceed without reviewer"
    exit 1
  fi
  # Criterio (HOLD #1796 r3): G2 no acepta del entorno nada que cambie qué se ejecuta o qué se
  # cree. Los ayudantes se resuelven solo en /usr/bin y /usr/local/bin, por ruta fija: sin PATH
  # ni variables. G2_PYTHON, G2_GH y G2_GIT solo valen en el modo de prueba (G2_TEST_DIR:
  # directorio propio, real y sin escritura ajena, bajo TMPDIR o /tmp) y hacia rutas dentro de
  # él; fuera de ese modo, fijarlas es un error y falla cerrado.
  # Límite: un proceso con el mismo usuario, fuera de Claude Code, puede modificar cualquier
  # comprobación local (esta puerta, TMPDIR, el remoto). La autoridad real es el permiso de
  # GitHub más el grant de la operadora; la solución de fondo es la credencial de SE-488
  # (docs/migracion-revisora-fuera-workspace.md).
  g2_test_dir=""
  if [[ -n "${G2_TEST_DIR:-}" && "$G2_TEST_DIR" == /* && ! -L "$G2_TEST_DIR" && -d "$G2_TEST_DIR" \
        && -O "$G2_TEST_DIR" ]]; then
    g2_td_real=$(cd -P -- "$G2_TEST_DIR" 2>/dev/null && pwd -P) || g2_td_real=""
    g2_tmp_real=$(cd -P -- "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P) || g2_tmp_real=""
    g2_td_mode=$(command -p stat -c '%a' "$G2_TEST_DIR" 2>/dev/null || true)
    if [[ -n "$g2_td_real" && -n "$g2_tmp_real" && "$g2_td_real" != "$g2_tmp_real" \
          && "$g2_td_real" == "${g2_tmp_real%/}"/* && "$g2_td_mode" =~ ^[0-7]*[0145][0145]$ ]]; then
      g2_test_dir="$g2_td_real"
    fi
  fi
  if [[ -z "$g2_test_dir" && ( -n "${G2_PYTHON:-}" || -n "${G2_GH:-}" || -n "${G2_GIT:-}" ) ]]; then
    emit_result "G2" "BLOCK" "G2_PYTHON, G2_GH o G2_GIT fijadas en el entorno fuera del modo de prueba: G2 no acepta del entorno que se ejecuta. Desfijalas"
    exit 1
  fi
  g2_py=""
  if [[ -n "${G2_PYTHON:-}" ]]; then
    g2_py_real=$(command -p realpath -- "$G2_PYTHON" 2>/dev/null || true)
    [[ "$G2_PYTHON" == /* && -n "$g2_py_real" && "$g2_py_real" == "$g2_test_dir"/* ]] && g2_py="$G2_PYTHON"
  else
    for c in /usr/bin/python3 /usr/local/bin/python3; do
      [[ -x "$c" ]] && { g2_py="$c"; break; }
    done
  fi
  if [[ -z "$g2_py" || ! -f "$g2_py" || ! -x "$g2_py" || ! -f "$G2_GITHUB_REVIEWER" ]]; then
    emit_result "G2" "BLOCK" "falta python3 en /usr/bin o /usr/local/bin, o g2_github_reviewer.py junto a la puerta: no se puede validar la revisora en GitHub"
    exit 1
  fi
  # Nonce aleatorio por ejecución: el validador debe devolverlo en su línea de veredicto.
  # Prueba que el validador se ejecutó; NO es un secreto. Sin /usr/bin/od cae a $RANDOM
  # (15 bits por bloque, predecible) y eso basta para esa función.
  g2_nonce=""
  [[ -x /usr/bin/od ]] && g2_nonce=$(/usr/bin/od -An -N16 -tx1 /dev/urandom 2>/dev/null)
  g2_nonce="${g2_nonce//[[:space:]]/}"
  while [[ ${#g2_nonce} -lt 32 ]]; do g2_nonce+=$(printf '%04x' "$RANDOM"); done
  g2_nonce="${g2_nonce:0:32}"
  # El handle va como argumento (nunca por shell); el validador lo comprueba antes de tocar nada.
  g2_msg=$("$g2_py" -I "$G2_GITHUB_REVIEWER" "$reviewer_bare" "$_PTG_DIR" "$g2_nonce" 2>/dev/null); g2_rc=$?
  g2_login_want="${reviewer_bare#@}"
  g2_verdict=0
  if [[ "$g2_rc" -eq 0 ]]; then
    while IFS= read -r g2_line; do
      if [[ "$g2_line" =~ ^G2_OK\ nonce=([0-9a-f]{32})\ login=([A-Za-z0-9-]+)\ permission=(write|maintain|admin)$ ]] \
         && [[ "${BASH_REMATCH[1]}" == "$g2_nonce" ]] \
         && [[ "${BASH_REMATCH[2],,}" == "${g2_login_want,,}" ]]; then
        g2_verdict=1
      fi
    done <<< "$g2_msg"
    if [[ "$g2_verdict" -ne 1 ]]; then
      emit_result "G2" "BLOCK" "el validador de GitHub salio con 0 sin linea de veredicto valida (nonce y login): no se da por ejecutado"
      exit 1
    fi
  else
    # Sin comillas, barras ni saltos de línea: el motivo va dentro de un JSON.
    g2_msg=$(printf '%s' "${g2_msg:-el validador de GitHub fallo sin mensaje}" | tr -d '"\\' | tr '\n\r\t' '   ')
    emit_result "G2" "BLOCK" "$g2_msg"
    exit 1
  fi
}

# ── G3: Risk Score Gate ───────────────────────────────────────────────────────
# Fail-closed: si la clave risk_score aparece, su valor y el umbral tienen que
# ser números finitos. Cualquier otra cosa (texto, null, NaN, inf, lista, vacío
# o un fallo de Python) bloquea. Antes, un valor no numérico hacía fallar a
# Python con exit 1, que se leía como «no supera el umbral» y el gate pasaba.
risk_score=$(json_field "$CONTEXT_JSON" "risk_score")
if [[ -n "$risk_score" || "$CONTEXT_JSON" =~ \"risk_score\"[[:space:]]*: ]]; then
  # Values go in as argv, never inside the Python source (they come from --context).
  # Exit 0 = pasa, 3 = supera el umbral, 4 = umbral inválido; cualquier otro = valor inválido.
  python3 -c '
import math, sys
def num(s):
    try:
        v = float(s)
    except (TypeError, ValueError):
        return None
    return v if math.isfinite(v) else None
t = num(sys.argv[2])
if t is None:
    sys.exit(4)
r = num(sys.argv[1])
if r is None:
    sys.exit(5)
sys.exit(3 if r > t else 0)
' "$risk_score" "$RISK_GATE_THRESHOLD" 2>/dev/null
  rc=$?
  case "$rc" in
    0) ;;
    3) emit_result "G3" "BLOCK" "risk_score=$risk_score > threshold=$RISK_GATE_THRESHOLD"; exit 1 ;;
    4) emit_result "G3" "BLOCK" "RISK_GATE_THRESHOLD no numérico — fail-closed"; exit 1 ;;
    *) emit_result "G3" "BLOCK" "risk_score no numérico o ilegible — fail-closed"; exit 1 ;;
  esac
fi

# ── G4: Branch Safety Gate ───────────────────────────────────────────────────
if [[ "$DECISION" == "merge" ]]; then
  source_branch=$(json_field "$CONTEXT_JSON" "source_branch")
  target_branch=$(json_field "$CONTEXT_JSON" "target_branch")
  if [[ -n "$target_branch" && -n "$source_branch" ]]; then
    case "$target_branch" in
      main|develop|master)
        if ! echo "$source_branch" | grep -qE "^(agent/|nido/|hotfix/)"; then
          emit_result "G4" "BLOCK" "source_branch=$source_branch not in (agent/|nido/|hotfix/) — unsafe merge to $target_branch"
          exit 1
        fi
        ;;
    esac
  fi
fi

# ── ALL PASS ─────────────────────────────────────────────────────────────────
emit_result "ALL" "PASS" "all gates passed"
exit 0
