#!/usr/bin/env bash
# SPEC-146, enmienda 2026-12-01 — vigilancia de un catálogo de plugins
# (anthropics/claude-plugins-official) para el informe mensual del ecosystem-watcher.
#
# Uso: ecosystem-marketplace-watch.sh <owner/repo> <since-ISO8601>
# Salida: líneas markdown para la sección del repo en el informe:
#   - lista de commits de la ventana (máx. 30)
#   - señales de manifiesto (licencia, permisos, telemetría) entre el último
#     commit anterior a <since> y el más reciente, vía ecosystem-manifest-signals.sh
# Solo lectura por `gh api`: no clona, no instala plugins, no escribe en el repo.
# Fail-safe: cualquier fallo de red se anota en la salida y termina con 0.
set -uo pipefail

if [[ $# -ne 2 ]]; then
  echo "Uso: ecosystem-marketplace-watch.sh <owner/repo> <since-ISO8601>" >&2
  exit 64
fi
REPO="$1"
SINCE="$2"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SIGNALS="$HERE/ecosystem-manifest-signals.sh"
MAX_COMMITS=30
MAX_MANIFESTS=30
# Ficheros cuya aparición o cambio es señal por sí misma (se comparan por blob).
# Hooks: cualquier fichero bajo un directorio hooks* (hooks/scripts/a.py,
# hooks-handlers/a.sh), salvo que ese directorio sea el propio plugin
# (plugins/hooks-helper/…): un nombre de plugin no es señal.
RELEVANT_RE='(^|/)((?<!^plugins/)(?<!^external_plugins/)hooks[^/]*/.+|\.mcp\.json|settings\.json|LICEN[CS]E[^/]*)$'
PLUGIN_RE='(^|/)\.claude-plugin/plugin\.json$'

unavailable() {
  echo "- _señales de manifiesto no disponibles: $1_"
  exit 0
}

# shellcheck source=lib/uint.sh
source "$HERE/lib/uint.sh" || unavailable "sin lib/uint.sh"
# shellcheck source=lib/path-contain.sh
source "$HERE/lib/path-contain.sh" || { echo "- _señales de manifiesto no disponibles: sin lib/path-contain.sh_"; exit 0; }
tmproot="$(mktemp -d)" || unavailable "sin directorio temporal"
tmp="$tmproot/w"
mkdir "$tmp" || { rmdir "$tmproot"; unavailable "sin directorio temporal"; }
trap 'safe_rm_rf "$tmproot" "$tmp"; rmdir "$tmproot" 2>/dev/null' EXIT

gh api "repos/$REPO/commits?since=$SINCE&per_page=100" > "$tmp/commits.json" 2>/dev/null \
  || unavailable "gh api commits falló"
n=$(jq 'length' "$tmp/commits.json" 2>/dev/null) || unavailable "respuesta de commits ilegible"
(require_uint commits "$n") || unavailable "respuesta de commits ilegible"

if [[ "$n" -eq 0 ]]; then
  echo "- señales de manifiesto: sin commits en la ventana"
  exit 0
fi

echo "- commits de la ventana (máx. $MAX_COMMITS):"
jq -r --argjson max "$MAX_COMMITS" \
  '.[:$max][] | "  - `\(.sha[0:7])` \(.commit.message | split("\n")[0])"' "$tmp/commits.json"
# Solo se pide una página: si viene llena puede haber más commits que no se cuentan.
plus=""; [[ "$n" -ge 100 ]] && plus="+"
[[ "$n" -gt "$MAX_COMMITS" ]] && echo "  - _… y $((n - MAX_COMMITS))$plus más_"

new_sha=$(jq -r '.[0].sha' "$tmp/commits.json")
# Un fallo de gh no es lo mismo que un repo sin historia previa (respuesta []):
# tomarlo por árbol vacío daría todo como «añadido».
gh api "repos/$REPO/commits?until=$SINCE&per_page=1" > "$tmp/until.json" 2>/dev/null \
  || unavailable "gh api commit anterior falló"
old_sha=$(jq -r 'if type == "array" then (.[0].sha // "") else error end' "$tmp/until.json" 2>/dev/null) \
  || unavailable "respuesta del commit anterior ilegible"

fetch_tree() { # sha out
  gh api "repos/$REPO/git/trees/$1?recursive=1" > "$2" 2>/dev/null && jq -e '.tree' "$2" >/dev/null 2>&1
}
fetch_raw() { # path sha out tree — vacío solo si la ruta no está en el árbol de ese lado
  # Un fallo de gh (red, límite, 5xx) no es un fichero ausente: tomarlo por vacío
  # daría «eliminado»/«añadido» falsos y taparía señales reales.
  if ! jq -e --arg p "$1" 'any(.tree[]; .type == "blob" and .path == $p)' "$4" >/dev/null 2>&1; then
    : > "$3"
    return 0
  fi
  gh api -H "Accept: application/vnd.github.raw" "repos/$REPO/contents/$1?ref=$2" > "$3" 2>/dev/null \
    || unavailable "gh api $1 falló"
  jq -e '.' "$3" >/dev/null 2>&1 || unavailable "$1 ilegible"
}

fetch_tree "$new_sha" "$tmp/tree-new.json" || unavailable "gh api árbol falló"
if [[ -n "$old_sha" ]]; then
  fetch_tree "$old_sha" "$tmp/tree-old.json" || unavailable "gh api árbol anterior falló"
else
  echo '{"tree":[]}' > "$tmp/tree-old.json"
fi
# Con un árbol truncado faltan ficheros: compararlo daría «eliminado»/«añadido»
# falsos. -s junta los dos árboles; sin él, jq -e solo mira el último fichero.
if jq -se 'any(.[]; .truncated == true)' "$tmp/tree-new.json" "$tmp/tree-old.json" >/dev/null 2>&1; then
  unavailable "árbol truncado por la API"
fi

# plugin.json que cambian entre los dos árboles (nuevos, borrados o con otro blob).
changed=$(jq -rn --slurpfile o "$tmp/tree-old.json" --slurpfile n "$tmp/tree-new.json" --arg re "$PLUGIN_RE" '
  def blobs($t): [$t[0].tree[] | select(.type == "blob" and (.path | test($re))) | {(.path): .sha}] | add // {};
  blobs($o) as $a | blobs($n) as $b
  | ([$a, $b] | map(keys) | add | unique)[] | select($a[.] != $b[.])')
count=0
mkdir -p "$tmp/old" "$tmp/new"
while IFS= read -r path; do
  [[ -z "$path" ]] && continue
  count=$((count + 1))
  [[ "$count" -gt "$MAX_MANIFESTS" ]] && continue
  key="$(printf '%s' "$path" | tr '/' '_')"
  if [[ -n "$old_sha" ]]; then fetch_raw "$path" "$old_sha" "$tmp/old/$key" "$tmp/tree-old.json"; else : > "$tmp/old/$key"; fi
  fetch_raw "$path" "$new_sha" "$tmp/new/$key" "$tmp/tree-new.json"
  printf '%s\t%s\n' "$path" "$key" >> "$tmp/manifests.tsv"
done <<< "$changed"
[[ "$count" -gt "$MAX_MANIFESTS" ]] && echo "- _$count plugin.json cambiados; solo se comparan $MAX_MANIFESTS_"

snapshot() { # side(old|new) sha tree out
  local side="$1" sha="$2" tree="$3" out="$4"
  local mkt="$tmp/$side-marketplace.json"
  if [[ -n "$sha" ]]; then fetch_raw ".claude-plugin/marketplace.json" "$sha" "$mkt" "$tree"; else : > "$mkt"; fi
  local manifests='{}'
  if [[ -f "$tmp/manifests.tsv" ]]; then
    while IFS=$'\t' read -r path key; do
      [[ -s "$tmp/$side/$key" ]] || continue
      manifests=$(jq -c --arg p "$path" --slurpfile m "$tmp/$side/$key" '. + {($p): $m[0]}' <<< "$manifests")
    done < "$tmp/manifests.tsv"
  fi
  jq -n --slurpfile t "$tree" --arg re "$RELEVANT_RE" --argjson pj "$manifests" \
        --rawfile mk "$mkt" '{
    "marketplace.json": (if ($mk | length) > 0 then ($mk | fromjson) else {} end),
    "plugin.json": $pj,
    "files": ([$t[0].tree[] | select(.type == "blob" and (.path | test($re))) | {(.path): .sha}] | add // {})
  }' > "$out"
}

snapshot old "$old_sha" "$tmp/tree-old.json" "$tmp/snap-old.json" || unavailable "instantánea anterior ilegible"
snapshot new "$new_sha" "$tmp/tree-new.json" "$tmp/snap-new.json" || unavailable "instantánea nueva ilegible"

signals=$(bash "$SIGNALS" "$tmp/snap-old.json" "$tmp/snap-new.json") || unavailable "comparación de manifiestos falló"
echo "- **Señales de manifiesto** (licencia, permisos, telemetría; ${old_sha:0:7}…${new_sha:0:7}):"
if [[ -z "$signals" ]]; then
  echo "  - sin cambios de licencia, permisos ni telemetría"
else
  sed 's/^/  /' <<< "$signals"
fi
