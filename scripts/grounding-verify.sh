#!/usr/bin/env bash
# SE-387 C/F2 — Grounding fail-closed (SE-383 lección).
# Un veredicto que declara grounding DEBE referenciar eventos reales del trace.
# Uso: grounding-verify.sh <trace.jsonl> <veredicto.json>
# fail-closed: trace ausente/vacío/inconsistente => REJECT_UNGROUNDED (exit 2).
set -uo pipefail
TRACE="${1:-}"; VERD="${2:-}"
[[ -f "$VERD" ]] || { echo "REJECT_UNGROUNDED: sin veredicto"; exit 2; }
if ! grep -q '"grounded": *true' "$VERD"; then echo "PASS: veredicto sin grounding (no exige trace)"; exit 0; fi
[[ -f "$TRACE" ]] || { echo "REJECT_UNGROUNDED: veredicto grounded sin trace"; exit 2; }
[[ -s "$TRACE" ]] || { echo "REJECT_UNGROUNDED: trace vacío"; exit 2; }
# el trace debe ser JSONL válido de objetos; los IDs se comparan completos contra el campo .id
# (nunca grep/regex ni troceado por líneas: la comparación entera se hace dentro de jq)
command -v jq >/dev/null 2>&1 || { echo "REJECT_UNGROUNDED: jq no disponible"; exit 2; }
BAD=$(jq -R -r 'select(length>0) | (try (fromjson|type) catch "bad") | select(. != "object")' "$TRACE" 2>/dev/null | head -1)
if [[ -n "$BAD" ]]; then echo "REJECT_UNGROUNDED: trace con línea no JSON o no objeto"; exit 2; fi
# cada grounding (campo simple o array) debe existir en el trace
MISSING=$(jq -n -r --slurpfile t "$TRACE" --slurpfile v "$VERD" '
  ([$t[] | .id? | strings]) as $ids
  | $v[0] as $vd
  | (($vd | has("groundings")) and (($vd.groundings | type) != "array")
     or ([$vd.groundings? // empty | arrays | .[] | select((type != "object") or ((.id | type) != "string") or (.id == ""))] | length > 0)) as $badrefs
  | if $badrefs then "BADREFS" else
    [$vd | ((.grounded_on // empty), (.groundings[]?.id // empty))] | unique
  | if length == 0 then "NOREFS" else (map(select(. as $r | $ids | index($r) | not)) | .[0] // empty | "MISSING:" + tojson) end end' 2>/dev/null) \
  || { echo "REJECT_UNGROUNDED: veredicto o trace ilegible"; exit 2; }
if [[ "$MISSING" == "NOREFS" ]]; then echo "REJECT_UNGROUNDED: veredicto grounded sin referencias a eventos"; exit 2; fi
if [[ "$MISSING" == "BADREFS" ]]; then echo "REJECT_UNGROUNDED: groundings con referencias sin id válido"; exit 2; fi
if [[ -n "$MISSING" ]]; then echo "REJECT_UNGROUNDED: ${MISSING#MISSING:} no existe en trace"; exit 2; fi
echo "PASS: grounding verificado contra trace real"
exit 0
