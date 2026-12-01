#!/usr/bin/env bash
# SPEC-146, enmienda 2026-12-01 — señales de manifiesto de plugins.
# Compara dos JSON (marketplace.json, plugin.json o la instantánea que arma
# ecosystem-marketplace-watch.sh) y emite una línea por cada cambio en claves de:
#   licencia   — license, LICENSE*
#   telemetría — telemetry, analytics, tracking, metrics
#   permisos   — hooks, permissions, allowed-tools, mcpServers, .mcp.json, settings.json
# El resto (descripción, versión...) no es señal. Fichero anterior ausente o
# vacío = {}. JSON ilegible = salida 2. Sin dependencias nuevas: bash + jq.
set -uo pipefail

if [[ $# -ne 2 ]]; then
  echo "Uso: ecosystem-manifest-signals.sh <manifiesto-anterior.json> <manifiesto-nuevo.json>" >&2
  exit 64
fi

load() {
  if [[ -s "$1" ]]; then
    jq -c '.' "$1" 2>/dev/null || { echo "manifest-signals: JSON ilegible: $1" >&2; return 2; }
  else
    echo '{}'
  fi
}

old="$(load "$1")" || exit 2
new="$(load "$2")" || exit 2

jq -rn --argjson o "$old" --argjson n "$new" '
  # Listas de objetos con "name" se indexan por nombre: reordenar no es señal.
  def norm: walk(if type == "array" and length > 0
                    and all(.[]; type == "object" and has("name"))
                 then map({key: (.name | tostring), value: .}) | from_entries
                 else . end);
  def cat: (tostring | ascii_downcase) as $s
    | if ($s | test("licen[cs]e")) then "licencia"
      elif ($s | test("telemetr|analytics|tracking|metrics")) then "telemetría"
      elif ($s | test("hook|permission|allowed.?tools|mcpservers|\\.mcp\\.json|settings\\.json")) then "permisos"
      else null end;
  def leaves: [paths(if type == "object" or type == "array" then length == 0 else true end)];
  def at($p): try getpath($p) catch null;

  ($o | norm) as $o | ($n | norm) as $n
  | [ (($o | leaves) + ($n | leaves)) | unique[] as $p
      | select(($o | at($p)) != ($n | at($p)))
      | first(range(0; $p | length) as $i
              | ($p[$i] | cat) as $c | select($c != null) | {i: $i, c: $c})
      | . as $m | $p[0:$m.i + 1] as $pre
      | { c: $m.c, pre: $pre,
          t: (if ($o | at($pre)) == null then "añadido"
              elif ($n | at($pre)) == null then "eliminado"
              else "cambiado" end) } ]
  | unique_by([.c, .pre]) | .[]
  | "- **\(.c)**: \(.t) `\(.pre | map(tostring) | join(" › "))`"
'
