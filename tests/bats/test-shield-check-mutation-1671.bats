#!/usr/bin/env bats
# Auditoría de mutación del escudo sobre main (2026-11-29): un caso por superviviente
# no equivalente y dentro del contrato de scripts/savia-shield-check.sh (errores
# accidentales + fallo cerrado ante lo ambiguo; no es defensa adversaria).
# Informe: docs/evidence/mutacion/20261129-pr1671-escudo.md (ids E* y N*).
# Ejecutar: bats tests/bats/test-shield-check-mutation-1671.bats
set -uo pipefail

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT="$ROOT/scripts/savia-shield-check.sh"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/docs/rules/domain" "$WS/.opencode/hooks"
  cp -RL "$ROOT/.opencode/plugins" "$WS/.opencode/plugins"
  cp "$ROOT/.opencode/hooks/context-sanitize-input.sh" "$WS/.opencode/hooks/"
  cp "$ROOT/docs/rules/domain/savia-shield-opencode.md" "$WS/docs/rules/domain/"
  FOUNDATION="$WS/.opencode/plugins/savia-foundation.ts"
  GUARDS="$WS/.opencode/plugins/lib/before-guards.ts"
}

shield() { run env SAVIA_WORKSPACE_DIR="$WS" bash "$SCRIPT" --json; }

# $1 fichero, $2 texto exacto a sustituir (una vez), $3 reemplazo
sub() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
assert s.count(sys.argv[2]) == 1, ("fixture inesperado", sys.argv[2])
p.write_text(s.replace(sys.argv[2], sys.argv[3]))
PY
}

active() {
  [ "$status" -eq 0 ] && [[ "$output" == *'"shield_status":"active"'* ]] \
    && [[ "$output" == *'"missing":[]'* ]]
}

wired_missing() {
  [ "$status" -eq 2 ] \
    && [[ "$output" == *'"shield_status":"inactive"'* ]] \
    && [[ "$output" == *'savia-foundation-wired'* ]] \
    && [[ "$output" == *'block-credential-leak-wired'* ]]
}

# Rellena $1 con un comentario final hasta medir exactamente $2 bytes.
pad_to() {
  python3 - "$1" "$2" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1]); raw = p.read_bytes(); target = int(sys.argv[2])
if not raw.endswith(b"\n"):
    raw += b"\n"
fill = target - len(raw) - 3  # "//" + relleno + "\n"
assert fill >= 0, "fixture más grande que el objetivo"
p.write_bytes(raw + b"//" + b"x" * fill + b"\n")
assert len(p.read_bytes()) == target
PY
}

@test "control: el arbol copiado esta activo" {
  shield
  active
}

# ── E3 / E4: comentario o cadena sin cierre = ambiguo ────────────────────────

@test "E3: comentario de bloque sin cierre al final de la fundacion" {
  printf '\n/* comentario que nadie cerro\n' >> "$FOUNDATION"
  shield
  wired_missing
}

@test "E3: comentario de bloque sin cierre al final de before-guards.ts" {
  printf '\n/* comentario que nadie cerro\n' >> "$GUARDS"
  shield
  wired_missing
}

@test "E4: template sin cierre al final de la fundacion" {
  printf '\nconst nota = `sin cierre\nsegunda linea\n' >> "$FOUNDATION"
  shield
  wired_missing
}

@test "E4: cadena con comillas sin cierre al final del fichero, sin salto final" {
  printf '\nconst nota = "sin cierre' >> "$FOUNDATION"
  shield
  wired_missing
}

# ── E9 / E10: imports duplicados (bun los rechaza: el plugin no carga) ───────

@test "E9: import canonico del guard duplicado en before-guards.ts" {
  sub "$GUARDS" 'import { blockCredentialLeak } from "../guards/block-credential-leak.ts";' \
    $'import { blockCredentialLeak } from "../guards/block-credential-leak.ts";\nimport { blockCredentialLeak } from "../guards/block-credential-leak.ts";'
  shield
  [ "$status" -eq 2 ]
  [[ "$output" == *'"missing":["block-credential-leak-wired"]'* ]]
}

@test "E10: import canonico de BEFORE_GUARDS duplicado en la fundacion" {
  sub "$FOUNDATION" 'import { BEFORE_GUARDS } from "./lib/before-guards.ts";' \
    $'import { BEFORE_GUARDS } from "./lib/before-guards.ts";\nimport { BEFORE_GUARDS } from "./lib/before-guards.ts";'
  shield
  wired_missing
}

# ── E11: redeclaracion local con anotacion de tipo ───────────────────────────
# Con anotación `: T` no la ve la regla de reasignación (`BEFORE_GUARDS =`) ni cuenta
# como uso (`BEFORE_GUARDS:` se excluye): solo la regla de redeclaración la detecta.

@test "E11: const BEFORE_GUARDS con tipo dentro del runner sombrea el import" {
  sub "$FOUNDATION" '    await runGuardsOnVariants(BEFORE_GUARDS, input, output);' \
    $'    const BEFORE_GUARDS: any[] = [];\n    await runGuardsOnVariants(BEFORE_GUARDS, input, output);'
  shield
  wired_missing
}

@test "E11: let BEFORE_GUARDS con tipo dentro del runner sombrea el import" {
  sub "$FOUNDATION" '    await runGuardsOnVariants(BEFORE_GUARDS, input, output);' \
    $'    let BEFORE_GUARDS: any[] = [];\n    await runGuardsOnVariants(BEFORE_GUARDS, input, output);'
  shield
  wired_missing
}

# ── E12 / E13: lo que la cabecera excluye de «uso» no debe dar inactivo ──────

@test "E12: typeof BEFORE_GUARDS junto al uso canonico sigue activo" {
  sub "$FOUNDATION" 'const AFTER_GUARDS = [' $'type BeforeList = typeof BEFORE_GUARDS;\nconst AFTER_GUARDS = ['
  shield
  active
}

@test "E13: clave de objeto BEFORE_GUARDS: junto al uso canonico sigue activo" {
  sub "$FOUNDATION" 'const AFTER_GUARDS = [' $'const META = { BEFORE_GUARDS: 1 };\nconst AFTER_GUARDS = ['
  shield
  active
}

# ── N1 / N2: tope de 200 kB, falla cerrado ───────────────────────────────────

@test "N1/N2: fundacion de 200000 bytes exactos sigue activa" {
  pad_to "$FOUNDATION" 200000
  shield
  active
}

@test "N1: fundacion de 200001 bytes da inactivo" {
  pad_to "$FOUNDATION" 200001
  shield
  wired_missing
}

@test "N1: before-guards.ts de 200001 bytes da inactivo" {
  pad_to "$GUARDS" 200001
  shield
  wired_missing
}

# ── N3: UTF-8 invalido = ambiguo ─────────────────────────────────────────────

@test "N3: byte no UTF-8 dentro de un id de la lista da inactivo" {
  python3 - "$GUARDS" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1]); raw = p.read_bytes()
old = b"  blockCredentialLeak,\n"
assert raw.count(old) == 1
p.write_bytes(raw.replace(old, b"  blockCredential\xffLeak,\n"))
PY
  shield
  wired_missing
}

@test "N3: byte no UTF-8 en la linea del import de la fundacion da inactivo" {
  python3 - "$FOUNDATION" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1]); raw = p.read_bytes()
old = b'import { BEFORE_GUARDS } from "./lib/before-guards.ts";'
assert raw.count(old) == 1
p.write_bytes(raw.replace(old, b'import { BEFORE_\xfeGUARDS } from "./lib/before-guards.ts";'))
PY
  shield
  wired_missing
}

# ── E17: regex literal tras `if (...)` ───────────────────────────────────────
# Una `/` tras el `)` de un `if` abre una regex en JS. El contrato pide fallo cerrado
# ante esa ambigüedad. El caso existente (`if (1) /'/...` con señuelo) no distingue el
# mutante porque el señuelo cae en otra regla; este no tiene señuelo.
@test "E17: regex literal tras if (...) en la fundacion da inactivo" {
  printf '%s\n' 'if (1) /x/.test("");' >> "$FOUNDATION"
  shield
  wired_missing
}

# ── N6: mutación de BEFORE_GUARDS escondida tras typeof ──────────────────────
# La regla de mutación (`BEFORE_GUARDS.` / `[` / `=`) corre antes de neutralizar
# `typeof BEFORE_GUARDS`. Sin ella, `typeof BEFORE_GUARDS.splice(0)` pierde el nombre al
# neutralizar y no cuenta como uso: el plugin vacía la lista y el escudo diría «active».
@test "N6: typeof BEFORE_GUARDS.splice(0) en la fundacion da inactivo" {
  printf '\n%s\n' 'void typeof BEFORE_GUARDS.splice(0);' >> "$FOUNDATION"
  shield
  wired_missing
}

@test "N6: lectura typeof BEFORE_GUARDS.length en la fundacion da inactivo" {
  printf '\n%s\n' 'const n = typeof BEFORE_GUARDS.length;' >> "$FOUNDATION"
  shield
  wired_missing
}
