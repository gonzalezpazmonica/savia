#!/usr/bin/env bash
# Valida el índice contra el registro de rutas sensibles, fallando cerrado.
set -uo pipefail
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 1
CONFIG="$ROOT/config/sensitive-paths.yaml"
if [[ ! -e "$CONFIG" ]]; then
  echo "RUTAS SENSIBLES: falta $CONFIG; commit bloqueado." >&2
  exit 1
fi
if [[ ! -r "$CONFIG" ]]; then
  echo "RUTAS SENSIBLES: no se puede leer $CONFIG; commit bloqueado." >&2
  exit 1
fi
tmp=$(mktemp -d) || exit 1
trap 'rm -f "$tmp/patterns" "$tmp/staged"; rmdir "$tmp"' EXIT
# Sin PyYAML, con claves duplicadas o con esquema inválido se bloquea.
if ! python3 - "$CONFIG" > "$tmp/patterns" <<'PY'
import sys
try:
    import yaml
    class UniqueLoader(yaml.SafeLoader):
        pass
    def mapping(loader, node, deep=False):
        result = {}
        for key_node, value_node in node.value:
            key = loader.construct_object(key_node, deep=deep)
            if key in result:
                raise ValueError("clave duplicada")
            result[key] = loader.construct_object(value_node, deep=deep)
        return result
    UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)
    with open(sys.argv[1], encoding="utf-8") as source:
        config = yaml.load(source, Loader=UniqueLoader)
    records = []
    for level in ("N4", "N3", "N2"):
        paths = config["levels"][level]["paths"]
        if not isinstance(paths, list) or (level != "N2" and not paths):
            raise ValueError("lista de rutas inválida: " + level)
        records.extend((level, path) for path in paths)
    allow = config["allowlist"]["paths"]
    if not isinstance(allow, list):
        raise ValueError("allowlist inválida")
    records.extend(("ALLOW", path) for path in allow)
    for level, path in records:
        if not isinstance(path, str) or not path.strip() or "\0" in path or "\n" in path:
            raise ValueError("patrón inválido")
        sys.stdout.buffer.write((level + "\t" + path + "\0").encode())
except Exception as exc:
    print("RUTAS SENSIBLES: registro inválido o ilegible: " + str(exc), file=sys.stderr)
    sys.exit(1)
PY
then
  echo "RUTAS SENSIBLES: commit bloqueado (fail-closed)." >&2
  exit 1
fi
ALLOW=()
PATTERNS=()
while IFS= read -r -d '' entry; do
  level=${entry%%$'\t'*}; pat=${entry#*$'\t'}
  if [[ "$level" == ALLOW ]]; then ALLOW+=("$pat"); else PATTERNS+=("$entry"); fi
done < "$tmp/patterns"
if ! git -C "$ROOT" diff --cached --name-only --diff-filter=ACMRT -z > "$tmp/staged"; then
  echo "RUTAS SENSIBLES: no se pudo leer el índice; commit bloqueado." >&2
  exit 1
fi
bad=0
while IFS= read -r -d '' f; do
  allowed=0
  for a in "${ALLOW[@]}"; do
    [[ "$f" == $a ]] && { allowed=1; break; }
  done
  ((allowed)) && continue
  for entry in "${PATTERNS[@]}"; do
    level=${entry%%$'\t'*}; pat=${entry#*$'\t'}
    if [[ "$f" == $pat ]]; then
      echo "RUTAS SENSIBLES: '$f' está en el índice y coincide con $level ($pat)." >&2
      bad=1
      break
    fi
  done
done < "$tmp/staged"
if ((bad)); then
  echo "Quita la ruta del índice: git rm --cached <ruta>." >&2
  exit 1
fi
exit 0
