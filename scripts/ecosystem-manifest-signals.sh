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
  # La clave lleva la marca \u001f: un nombre (hookify, metrics-dashboard) no
  # es clave sensible y no se clasifica; al imprimir se quita la marca.
  def norm: walk(if type == "array" and length > 0
                    and all(.[]; type == "object" and has("name"))
                 then map({key: ("\u001f" + (.name | tostring)), value: .}) | from_entries
                 else . end);
  # Rutas de fichero (claves con "/"): solo cuenta el fichero, o desde el
  # directorio hooks* (hooks/scripts/a.py, hooks-handlers/a.sh); el directorio
  # del plugin (plugins/hooks-helper) es un nombre, no señal.
  def fname: split("/") as $s
    | [range(0; ($s | length) - 1) as $i
       | select(($s[$i] | startswith("hooks"))
                and ($i != 1 or (($s[0] | IN("plugins", "external_plugins")) | not)))
       | $i] as $h
    | if ($h | length) > 0 then $s[$h[0]:] else $s[-1:] end | join("/");
  def cat: (tostring | ascii_downcase) as $s0
    | if ($s0 | startswith("\u001f")) then null else
      ($s0 | if contains("/") then fname else . end) as $s
    | if ($s | test("licen[cs]e")) then "licencia"
      elif ($s | test("telemetr|analytics|tracking|metrics")) then "telemetría"
      elif ($s | test("hook|permission|allowed.?tools|mcpservers|\\.mcp\\.json|settings\\.json")) then "permisos"
      else null end end;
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
  | "- **\(.c)**: \(.t) `\(.pre | map(tostring | ltrimstr("\u001f")) | join(" › "))`"
'
