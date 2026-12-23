#!/usr/bin/env bats
# SE-443 S2 — `/mcp-recommend` invoca `mcp-security-audit.sh --osv` antes de habilitar un MCP.
# Se prueban la orden tal y como la escribe el comando y los paquetes de su catálogo contra el
# script real. Sin red: un `curl` falso responde según FAKE_OSV.
# Ref: docs/specs/SE-443-mcp-connector-governance.spec.md (S2).

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  CMD="$ROOT/.claude/commands/mcp-recommend.md"
  TEMPLATE="$ROOT/.opencode/mcp-templates/context7.jsonc.example"
  export SAVIA_OSV_RECEIPT_FILE="$BATS_TEST_TMPDIR/osv.jsonl"
  export FAKE_CALLS="$BATS_TEST_TMPDIR/curl-calls"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
cat > /dev/null
echo call >> "$FAKE_CALLS"
case "${FAKE_OSV:-clean}" in
  mal)  printf '{"vulns":[{"id":"MAL-2026-0001"}]}\n200' ;;
  down) exit 7 ;;
  *)    printf '{}\n200' ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

frontmatter() { awk '/^---$/{n++; next} n==1' "$CMD"; }

# La orden que el comando manda ejecutar (la única línea que empieza así).
documented_call() { grep -E '^bash scripts/mcp-security-audit\.sh --osv ' "$CMD"; }

# Órdenes de instalación npx/uvx del catálogo (celdas entre comillas invertidas de las tablas).
catalog_installs() { grep -E '^\|' "$CMD" | grep -oE '`(npx|uvx) [^`]+`' | tr -d '`'; }

# Ejecuta el chequeo como lo haría el comando: ejecutor + argumentos de la instalación.
check() { local -a w; read -r -a w <<< "$1"; run bash "$ROOT/scripts/mcp-security-audit.sh" --osv "${w[@]}"; }

@test "el comando documenta una sola orden de chequeo, ejecutable desde la raíz" {
  [ "$(documented_call | wc -l)" -eq 1 ]
  [[ "$(documented_call)" == *"<npx|uvx> <paquete@versión>"* ]]
}

@test "puede ejecutar el chequeo, y Bash queda limitado a esa orden" {
  frontmatter | grep -qF 'Bash(bash scripts/mcp-security-audit.sh --osv:*)'
  # Negativo: un Bash sin acotar dejaría cualquier orden preaprobada.
  run bash -c 'grep -E "^allowed-tools:" "$1" | grep -E "Bash(\]|,|[[:space:]]*$)"' _ "$CMD"
  [ "$status" -ne 0 ]
}

@test "dice qué hacer con cada salida: 1 no habilita, 2 pide confirmación" {
  grep -qE '^\| 0 \|.*[Cc]ontinuar' "$CMD"
  grep -qE '^\| 1 \|.*NO habilitar' "$CMD"
  grep -qE '^\| 2 \|.*confirmación' "$CMD"
}

@test "ninguna instalación del catálogo queda sin versión" {
  [ "$(catalog_installs | wc -l)" -ge 2 ]
  run bash -c 'grep -vE "@([0-9]+\.[0-9]+\.[0-9]+|<versión>)$"' <<< "$(catalog_installs)"
  [ "$output" = "" ]
}

@test "Context7 usa el mismo paquete y versión que la plantilla del repo" {
  local pinned
  pinned="$(grep -oE '@upstash/context7-mcp@[0-9.]+' "$TEMPLATE")"
  [ -n "$pinned" ]
  catalog_installs | grep -qxF "npx -y $pinned"
}

@test "instalación fijada del catálogo: limpia 0, con aviso MAL 1, sin red 2" {
  local line
  line="$(catalog_installs | grep -E '@[0-9]' | head -n1)"
  check "$line";               [ "$status" -eq 0 ]
  FAKE_OSV=mal check "$line";  [ "$status" -eq 1 ]; [[ "$output" == *MAL-2026-0001* ]]
  FAKE_OSV=down check "$line"; [ "$status" -eq 2 ]
}

@test "instalación sin versión elegida: 2 y no se consulta nada" {
  local line
  line="$(catalog_installs | grep -F '<versión>' | head -n1)"
  [ -n "$line" ]
  check "$line"
  [ "$status" -eq 2 ]
  [ ! -e "$FAKE_CALLS" ]
}
