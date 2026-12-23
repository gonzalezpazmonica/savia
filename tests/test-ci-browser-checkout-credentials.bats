#!/usr/bin/env bats
# El job browser-chromium ejecuta código de la PR: ningún checkout suyo deja el token en .git/config.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
}

@test "browser-chromium: todos los checkout llevan persist-credentials false" {
  run python3 - "$ROOT/.github/workflows/ci.yml" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["browser-chromium"]["steps"]
co = [s for s in steps if str(s.get("uses", "")).startswith("actions/checkout@")]
assert co, "sin checkout"
malos = [s for s in co if (s.get("with") or {}).get("persist-credentials") is not False]
sys.exit(f"{len(malos)} de {len(co)} checkout persisten el token" if malos else 0)
PY
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}
