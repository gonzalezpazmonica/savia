#!/usr/bin/env bash
# roadmap.sh — SE-378: CLI del planning state machine.
# Uso: roadmap.sh current | next | history <ID> | validate [--diff REF] | render
#      roadmap.sh register SE-NNN --status S [--priority P --phase F --title T --note N --evidence E --approval A]
#      roadmap.sh consolidate
# Fuente de estado (SE-500 S1): la VISTA = base consolidada (docs/propuestas/planning-state.json
# y LOG.md) + fragmentos (docs/propuestas/planning.d/SE-NNN.json y LOG.d/SE-NNN-ESTADO.md),
# calculada por scripts/planning-view.py. Las specs se registran con `register`, nunca editando la base.
set -uo pipefail
ROOT="${REPO_ROOT:-$(cd "$(dirname "$(dirname "${BASH_SOURCE[0]}")")" && pwd)}"
BASE_STATE="$ROOT/docs/propuestas/planning-state.json"
MAIN_REF="${PLANNING_MAIN_REF:-origin/main}"
[[ -f "$BASE_STATE" ]] || { echo "ERROR: falta $BASE_STATE" >&2; exit 1; }
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPTS_DIR/lib/planning-completion.sh"
VIEW_PY="$SCRIPTS_DIR/planning-view.py"
CMD="${1:-current}"

case "$CMD" in
  register) shift; exec python3 "$VIEW_PY" --root "$ROOT" register "$@" ;;
  consolidate) exec python3 "$VIEW_PY" --root "$ROOT" consolidate ;;
esac

# La vista se materializa en un directorio temporal; los lectores usan $STATE y $LOG.
VIEW_DIR=$(mktemp -d) || { echo "ERROR: mktemp" >&2; exit 1; }
trap 'rm -rf "$VIEW_DIR"' EXIT
STATE="$VIEW_DIR/planning-state.json"
LOG="$VIEW_DIR/LOG.md"
build_view() { # [--lenient]
  python3 "$VIEW_PY" --root "$ROOT" state "$@" > "$STATE" \
    && python3 "$VIEW_PY" --root "$ROOT" log "$@" > "$LOG"
}
if [[ "$CMD" != "validate" ]]; then
  build_view || { echo "ERROR: vista de planificación no construible (bash scripts/roadmap.sh validate)" >&2; exit 1; }
fi

render_sessions() {
  jq -e '.route.session_plan | type == "array" and length > 0' "$STATE" >/dev/null 2>&1 || return 0
  echo "## Cola de sesiones (orden por gates, sin fechas)"
  echo
  jq -r '.route.session_plan[] |
    "- **\(.id) · \(.priority) · fase \(.phase)** — \(.title)\n  Acción: \(.action)\n  Entrada: \(.prerequisites)\n\((.parked // []) | map("  Aparcado: \(.slices) — bloqueada por spec retirada (\(.blocked_by)); \(.reason)\n") | join(""))  Salida: \(.done)\n  Necesidad: \(.necessity); urgencia: \(.urgency); valor: \(.value); desbloqueo: \(.dependency_value); esfuerzo: \(.effort).\n"' "$STATE"
}

case "$CMD" in
  current)
    echo "# Roadmap Current (GENERATED — no editar; fuente: planning-state.json)"
    echo
    if jq -e '.route' "$STATE" >/dev/null 2>&1; then
      jq -r '"Fase \(.route.current_phase) · WIP \([.initiatives[] | select(.status=="IMPLEMENTING")] | length)/\(.route.wip_limit.savia_implementing). Estado y cola canónicos; ADR-002.\n"' "$STATE"
    fi
    render_sessions
    echo "## Iniciativas aprobadas o en curso"
    echo
    echo "Integrada en main no significa graduada; delivery no sustituye completion y revisión humana."
    echo
    jq -r '.initiatives[] | select(.status=="APPROVED" or .status=="IMPLEMENTING") | "- \(.id) [\(.status)] \(.title // "") — evidencia: \(.evidence // "n/a")\(if .delivery then " · integrada #\(.delivery.merge_pr); revisar evidencia/graduación" else "" end)"' "$STATE"
    ;;
  next)
    echo "# Siguiente (GENERATED)"
    echo
    PHASE=$(jq -r '.route.current_phase // empty' "$STATE")
    if [[ -n "$PHASE" ]]; then
      WIP=$(jq -r '.route.wip_limit.savia_implementing // empty' "$STATE")
      if ! [[ "$WIP" =~ ^[0-9]+$ ]]; then
        echo "ERROR: route.wip_limit.savia_implementing inválido" >&2
        exit 1
      fi
      NIMP=$(jq '[.initiatives[] | select(.status=="IMPLEMENTING")] | length' "$STATE")
      echo "Fase $PHASE · WIP $NIMP/$WIP"
      echo
      if (( NIMP >= WIP )); then
        echo "WIP completo ($NIMP/$WIP): continuar las iniciativas en curso antes de iniciar otra."
        jq -r '[.initiatives[] | select(.status=="IMPLEMENTING")] | sort_by(.session_order // 999, .id) | .[] | "- \(.id) [IMPLEMENTING] fase=\(.phase // "n/a") — \(.title // "")"' "$STATE"
        echo
        echo "Revisiones y diseño acotado: consultar la cola de sesiones en roadmap.sh current; ninguna entrada inicia una cuarta iniciativa."
        exit 0
      fi
    fi
    CANDIDATES=$(jq -r --arg phase "$PHASE" '
      [.initiatives[]
        | select(.status=="PROPOSED" or .status=="APPROVED")
        | select($phase=="" or .phase==$phase)]
      | sort_by((.priority // "P999" | ltrimstr("P") | tonumber? // 999), .id)
      | .[]
      | "- \(.id) [\(.status)] prioridad=\(.priority // "n/a") — \(.title // "")\(if .delivery then " (integrada; revisar evidencia/graduación)" elif .status=="PROPOSED" then " (requiere aprobación)" else "" end)"' "$STATE")
    if [[ -n "$CANDIDATES" ]]; then
      echo "$CANDIDATES"
    else
      echo "Sin candidatas en la fase activa."
    fi
    ;;
  history)
    ID="${2:-}"
    [[ -z "$ID" ]] && { echo "uso: roadmap.sh history SE-XXX" >&2; exit 1; }
    jq -r --arg id "$ID" '.initiatives[] | select(.id==$id) | "id: \(.id)\nestado: \(.status)\nevidencia: \(.evidence // "n/a")\naprobación: \(.approval // "n/a")\ntítulo: \(.title // "")"' "$STATE"
    grep -hF -- "$ID" "$LOG" 2>/dev/null | tail -5 || true
    ;;
  validate)
    ERR=0
    DIFF_REF=""
    if [[ "${2:-}" == "--diff" ]]; then
      DIFF_REF="${3:-}"
      [[ -z "$DIFF_REF" ]] && { echo "uso: roadmap.sh validate --diff REF" >&2; exit 2; }
    elif [[ -n "${2:-}" ]]; then
      echo "uso: roadmap.sh validate [--diff REF]" >&2; exit 2
    fi
    # 0. Fragmentos (SE-500 S1): nombres, JSON, campos, duplicados y cabeceras de LOG.d.
    python3 "$VIEW_PY" --root "$ROOT" check || ERR=1
    # 0b. En una PR, la base solo cambia por consolidación pura (SE-500 S1).
    if [[ -n "$DIFF_REF" ]]; then
      python3 "$VIEW_PY" --root "$ROOT" diff "$DIFF_REF" || ERR=1
    fi
    # Las 10 comprobaciones se evalúan sobre la vista; los fragmentos ilegibles ya fallaron en 0.
    if ! build_view --lenient; then
      echo "FAIL: vista de planificación no construible"
      exit 1
    fi
    # 1. IDs únicos (SE-NNN normalizado: SE-0375 y SE-375 son la misma iniciativa)
    DUP=$(jq -r '.initiatives[].id | if test("^SE-[0-9]+$") then "SE-" + (ltrimstr("SE-") | tonumber | tostring) else . end' "$STATE" | sort | uniq -d)
    [[ -n "$DUP" ]] && { echo "FAIL: IDs duplicados: $DUP"; ERR=1; }
    # 2. Estados válidos
    BAD=$(jq -r '.initiatives[].status' "$STATE" | grep -vE '^(IDEA|PROPOSED|APPROVED|IMPLEMENTING|IMPLEMENTED|REJECTED|SUPERSEDED|DEFERRED|RETIRED)$' | sort -u)
    [[ -n "$BAD" ]] && { echo "FAIL: estados inválidos: $BAD"; ERR=1; }
    # 3. IMPLEMENTED requiere evidencia
    NOEV=$(jq -r '.initiatives[] | select(.status=="IMPLEMENTED") | select((.evidence // "") == "") | .id' "$STATE")
    [[ -n "$NOEV" ]] && { echo "FAIL: IMPLEMENTED sin evidencia: $NOEV"; ERR=1; }
    # 4. APPROVED requiere aprobación
    NOAP=$(jq -r '.initiatives[] | select(.status=="APPROVED") | select((.approval // "") == "") | .id' "$STATE")
    [[ -n "$NOAP" ]] && { echo "FAIL: APPROVED sin aprobación registrada: $NOAP"; ERR=1; }
    # 4b. Nuevos cierres requieren PR estructurado, evidencia AC y revisión humana.
    COMPLETION_FLOOR=$(jq -r '.completion_contract_floor // empty' "$STATE")
    if ! [[ "$COMPLETION_FLOOR" =~ ^[0-9]+$ ]]; then
      echo "FAIL: completion_contract_floor ausente o inválido"
      ERR=1
    else
      while IFS= read -r ID; do
        NUM=${ID#SE-}
        (( 10#$NUM < COMPLETION_FLOOR )) && continue
        COMPLETION=$(jq -c --arg id "$ID" '.initiatives[] | select(.id==$id) | .completion // null' "$STATE")
        if ! planning_acceptance_evidence_valid "$ROOT" "$COMPLETION"; then
          echo "FAIL: evidencia AC inválida para $ID"
          ERR=1
        fi
        PR=$(jq -r '.merge_pr // empty' <<<"$COMPLETION")
        if [[ -z "$PR" ]] || ! planning_pr_merged "$ROOT" "$MAIN_REF" "$PR"; then
          echo "FAIL: IMPLEMENTED sin PR mergeado verificable: $ID"
          ERR=1
        fi
        if ! planning_human_review_approved "$COMPLETION"; then
          echo "FAIL: IMPLEMENTED sin revisión humana aprobada: $ID"
          ERR=1
        fi
      done < <(jq -r '.initiatives[] | select(.status=="IMPLEMENTED") | .id | select(test("^SE-[0-9]+$"))' "$STATE")
    fi
    # 5. Cobertura explícita del registro para la era canónica.
    FLOOR=$(jq -r '.tracked_spec_floor // empty' "$STATE")
    if ! [[ "$FLOOR" =~ ^[0-9]+$ ]]; then
      echo "FAIL: tracked_spec_floor ausente o inválido"
      ERR=1
    else
      OMITTED=""
      while IFS= read -r spec; do
        ID=$(basename "$spec" | grep -oP '^SE-\d+(?=-)' || true)
        [[ -z "$ID" ]] && continue   # IDs no numéricos (p.ej. SE-GRC-001) fuera del floor numérico
        NUM=${ID#SE-}
        (( 10#$NUM < FLOOR )) && continue
        if ! jq -e --arg id "$ID" '.initiatives[] | select(.id==$id)' "$STATE" >/dev/null; then
          OMITTED="${OMITTED}${OMITTED:+ }$ID"
        fi
      done < <(find "$ROOT/docs/specs" -name 'SE-*.spec.md' | sort -V)
      [[ -n "$OMITTED" ]] && { echo "FAIL: specs omitidas de planning-state: $OMITTED"; ERR=1; }
    fi
    # 6. Estado del spec en docs/specs vs vista: igualdad estricta. La deriva heredada
    #    (spec APPROVED con estado posterior) vive en status-drift-baseline.txt: solo puede
    #    menguar. Una deriva nueva o una línea de la baseline ya corregida fallan.
    DRIFT_BASE="$ROOT/docs/propuestas/status-drift-baseline.txt"
    DRIFT_SEEN=""
    while IFS= read -r spec; do
      ID=$(basename "$spec" | grep -oP '^SE-\d+')
      [[ -z "$ID" ]] && continue
      SPEC_STATUS=$(grep -m1 -oP '^(?:status:\s*|\*\*Estado:\*\*\s*)\K[A-Z_]+' "$spec" 2>/dev/null || echo "")
      STATE_STATUS=$(jq -r --arg id "$ID" '.initiatives[] | select(.id==$id) | .status' "$STATE" 2>/dev/null | head -1)
      if [[ -n "$STATE_STATUS" && -n "$SPEC_STATUS" && "$SPEC_STATUS" != "$STATE_STATUS" ]]; then
        DRIFT_SEEN="${DRIFT_SEEN}${ID} ${SPEC_STATUS} ${STATE_STATUS}"$'\n'
        if ! grep -qxF "$ID $SPEC_STATUS $STATE_STATUS" "$DRIFT_BASE" 2>/dev/null; then
          echo "FAIL: $ID spec=$SPEC_STATUS vs state=$STATE_STATUS"
          ERR=1
        fi
      fi
    done < <(find "$ROOT/docs/specs" -name 'SE-*.spec.md' | sort)
    if [[ -f "$DRIFT_BASE" ]]; then
      while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        if ! grep -qxF "$line" <<<"$DRIFT_SEEN"; then
          echo "FAIL: baseline de deriva obsoleta (ya no discrepa; quita la línea): $line"
          ERR=1
        fi
      done < "$DRIFT_BASE"
    fi
    # 7. Estado vigente de cada iniciativa trazada registrado en LOG.md (SE-378, append-only; vista SE-500).
    if [[ "$FLOOR" =~ ^[0-9]+$ ]]; then
      NOLOG=""
      while IFS=$'\t' read -r ID ST; do
        NUM=${ID#SE-}
        (( 10#$NUM < FLOOR )) && continue
        grep -qE "^## [0-9]{4}-[0-9]{2}-[0-9]{2} ${ID}( [^ ]+)* ${ST}$" "$LOG" 2>/dev/null \
          || NOLOG="${NOLOG}${NOLOG:+ }$ID"
      done < <(jq -r '.initiatives[] | select(.id | test("^SE-[0-9]+$")) | [.id, .status] | @tsv' "$STATE")
      [[ -n "$NOLOG" ]] && { echo "FAIL: estado vigente sin registro en LOG.md: $NOLOG"; ERR=1; }
    fi
    # 7b. No volver atrás desde IMPLEMENTED (SE-378 §3): ninguna entrada de LOG.md con fecha
    #     estrictamente posterior a la primera IMPLEMENTED puede dejar la iniciativa en un estado
    #     previo. Salidas legítimas: SUPERSEDED, RETIRED, REJECTED, DEFERRED. El orden dentro de un
    #     mismo día no es fiable en la vista; solo se comparan fechas distintas. Cualquier otro
    #     estado (también los no canónicos, p. ej. APPROVED_WITH_CONCERNS) cuenta como vuelta atrás.
    REGRESS=$(awk '/^## [0-9]{4}-[0-9]{2}-[0-9]{2} SE-[0-9]+( |$)/ {
        # estado destino normalizado: «APPROVED→IMPLEMENTED» y «(IMPLEMENTED)» cuentan como IMPLEMENTED
        d=$2; id=$3; st=$NF; sub(/.*→/,"",st); gsub(/[^A-Z_]/,"",st); n++; D[n]=d; I[n]=id; S[n]=st
        if (st=="IMPLEMENTED" && (!(id in imp) || d<imp[id])) imp[id]=d
      } END {
        for (i=1;i<=n;i++) if ((I[i] in imp) && D[i]>imp[I[i]] && S[i] !~ /^(IMPLEMENTED|SUPERSEDED|RETIRED|REJECTED|DEFERRED)$/) seen[I[i]]=1
        for (k in seen) print k
      }' "$LOG" 2>/dev/null | sort -V | tr '\n' ' ')
    [[ -n "${REGRESS// /}" ]] && { echo "FAIL: vuelta atrás desde IMPLEMENTED en LOG.md: ${REGRESS% }"; ERR=1; }
    # 8. Ruta declarada (ADR-002): límite WIP y fase válida en iniciativas no terminales.
    if jq -e '.route' "$STATE" >/dev/null 2>&1; then
      WIP=$(jq -r '.route.wip_limit.savia_implementing // empty' "$STATE")
      NIMP=$(jq '[.initiatives[] | select(.status=="IMPLEMENTING")] | length' "$STATE")
      if ! [[ "$WIP" =~ ^[0-9]+$ ]]; then
        echo "FAIL: route.wip_limit.savia_implementing ausente o inválido"; ERR=1
      elif (( NIMP > WIP )); then
        echo "FAIL: WIP excedido: $NIMP IMPLEMENTING > límite $WIP"; ERR=1
      fi
      BADPH=$(jq -r '(.route.phases + ["aparcado"]) as $p | .tracked_spec_floor as $f
        | .initiatives[]
        | select(.id | test("^SE-[0-9]+$")) | select((.id | ltrimstr("SE-") | tonumber) >= $f)
        | select(.status | IN("PROPOSED","APPROVED","IMPLEMENTING","DEFERRED"))
        | select((.phase // "") as $x | $p | index($x) | not) | .id' "$STATE")
      [[ -n "$BADPH" ]] && { echo "FAIL: iniciativas sin fase válida de la ruta: $(echo $BADPH)"; ERR=1; }
      # 9. La cola editorial no puede apuntar a estados o fases inexistentes.
      if jq -e '.route | has("session_plan")' "$STATE" >/dev/null 2>&1; then
        if ! jq -e '
          [.initiatives[].id] as $ids | .route.phases as $phases |
          .route.session_plan |
          type == "array" and length > 0 and
          ((map(.id) | length) == (map(.id) | unique | length)) and
          all(.[];
            (.id | type == "string" and length > 0) and
            (.phase as $p | $phases | index($p) != null) and
            (.priority | test("^P[0-3]$")) and
            (.initiatives | type == "array" and all(.[]; . as $id | $ids | index($id) != null)) and
            all(.title, .action, .prerequisites, .done, .necessity, .urgency, .value, .dependency_value, .effort;
              type == "string" and length > 0))
        ' "$STATE" >/dev/null 2>&1; then
          echo "FAIL: cola de sesiones inválida (IDs, fases, referencias o criterios)"; ERR=1
        fi
        # 10. Una entrada no puede seguir pidiendo la aprobación de una spec ya aprobada.
        # Formas con ID (sin distinguir mayúsculas ni tilde): «Aprobación [de] SE-N»,
        # «aprobar SE-N», «approval of SE-N», con enumeraciones por «,», «/», «y», «e», «and».
        # Formas genéricas («Aprobación de cada spec», «aprobar las specs») se resuelven
        # contra las iniciativas de la sesión: falla si todas están ya resueltas.
        # Cobertura léxica limitada: otras redacciones («visto bueno a SE-N») no se detectan.
        # DEFERRED no cuenta como resuelta: pedir su reactivación es legítimo.
        # Si jq falla, el check falla cerrado.
        if STALE=$(jq -r '(.initiatives | map({(.id): .status}) | add) as $st
          | .route.session_plan[]? | .id as $s | (.initiatives // []) as $ini
          | (.prerequisites // "") as $p
          | ( ($p
               | [scan("(?:aprobaci[oó]n|aprobar|approval)(?:\\s+(?:de|of))?\\s+SE-[0-9]+(?:\\s*(?:,|/|\\by\\b|\\be\\b|\\band\\b)\\s*SE-[0-9]+)*"; "i")]
               | map(scan("SE-[0-9]+"; "i") | ascii_upcase) | .[]
               | select($st[.] != null and ($st[.] | IN("IDEA","PROPOSED","DEFERRED") | not))
               | "\($s):\(.)=\($st[.])"),
              (if ($p | test("(?:aprobaci[oó]n\\s+de|aprobar|approval\\s+of)\\s+(?:cada|las|la|todas\\s+las|each|the|all)\\s+(?:specs?|iniciativas?)"; "i"))
                  and ($ini | length) > 0
                  and all($ini[]; $st[.] != null and ($st[.] | IN("IDEA","PROPOSED","DEFERRED") | not))
               then "\($s):cada-spec=\($ini | join(","))" else empty end) )' "$STATE" 2>/dev/null); then
          [[ -n "$STALE" ]] && { echo "FAIL: entrada de sesión pide aprobar una spec ya resuelta: ${STALE//$'\n'/ }"; ERR=1; }
        else
          echo "FAIL: check de aprobaciones obsoletas no evaluable (jq falló sobre $STATE)"; ERR=1
        fi
        # 12. Una entrada de la cola no puede depender de una spec RETIRED: ni en su lista de
        # iniciativas ni citada en sus requisitos de entrada. Una spec retirada no se construye.
        # Si jq falla, el check falla cerrado.
        if RETD=$(jq -r '(.initiatives | map({(.id): .status}) | add) as $st
          | .route.session_plan[]? | .id as $s
          | ((.parked // []) | map(.blocked_by)) as $pk
          | ( ((.initiatives // [])[] | select($st[.] == "RETIRED")),
              ((.prerequisites // "") | scan("SE-[0-9]+") | select($st[.] == "RETIRED")) )
          | select(. as $r | $pk | index($r) | not)
          | "\($s):\(.)"' "$STATE" 2>/dev/null); then
          [[ -n "$RETD" ]] && { echo "FAIL: la cola depende de una spec RETIRED: $(echo "$RETD" | sort -u | paste -sd, -)"; ERR=1; }
        else
          echo "FAIL: check de specs retiradas no evaluable (jq falló sobre $STATE)"; ERR=1
        fi
        # 12b. Una fase aparcada necesita motivo, el bloqueo debe ser una spec RETIRED y la
        # operadora debe constar: un aparcado huérfano (spec ya no retirada) o sin motivo falla.
        if PKB=$(jq -r '(.initiatives | map({(.id): .status}) | add) as $st
          | .route.session_plan[]? | .id as $s | (.parked // [])[]
          | select((.slices // "" | length) == 0 or (.reason // "" | length) == 0
                   or ($st[.blocked_by // ""] != "RETIRED"))
          | "\($s):\(.blocked_by // "?")"' "$STATE" 2>/dev/null); then
          [[ -n "$PKB" ]] && { echo "FAIL: fase aparcada inválida (sin motivo o bloqueo no RETIRED): $(echo "$PKB" | sort -u | paste -sd, -)"; ERR=1; }
        else
          echo "FAIL: check de fases aparcadas no evaluable (jq falló sobre $STATE)"; ERR=1
        fi
      fi
    fi
    # 11. Puerta de comprensión (SE-505): superficie humana aprobada exige escenas confirmadas
    # y prototipo S0 confirmado antes de S1. Fail-closed: cualquier error del validador cuenta.
    python3 "$SCRIPTS_DIR/comprehension-gate.py" --root "$ROOT" --state "$STATE" --quiet || ERR=1
    [[ $ERR -eq 0 ]] && echo "PASS: planning state consistente"
    exit $ERR
    ;;
  render)
    bash "$0" current > "$ROOT/docs/propuestas/ROADMAP-CURRENT.md"
    echo "rendered: docs/propuestas/ROADMAP-CURRENT.md"
    ;;
  *)
    echo "uso: roadmap.sh current | next | history <ID> | validate [--diff REF] | render | register SE-NNN --status S ... | consolidate" >&2
    exit 1
    ;;
esac
