#!/usr/bin/env bats
# SE-548 (PROPOSED): contrato de la spec tras la revisión r1 (HOLD). La spec es el
# contrato de S1-S5; si pierde una de estas decisiones, la implementación no tiene
# contra qué medirse. Cada comprobación se puede romper con SPEC=<copia mutada>
# (SE-456: un test que no puede fallar no vale).

setup() {
  REPO_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SPEC="${SPEC:-$REPO_DIR/docs/specs/SE-548-aprobar-contratos-de-yema-por-pr.spec.md}"
  [ -f "$SPEC" ]
}

# Línea o bloque que empieza por un prefijo literal.
linea() { grep -F -- "$1" "$SPEC" | head -1; }

@test "P1-1: D1 decide cómo viajan las rutas y S4, AC-8 y AC-10 dependen de OQ-3" {
  sed -n '/^### D1/,/^### D2/p' "$SPEC" | grep -q 'marcadores'
  linea '- **OQ-3' | grep -q 'bloqueante'
  linea '| S4 |' | grep -q 'OQ-3'
  linea '- **AC-8.' | grep -q 'OQ-3'
  linea '- **AC-10.' | grep -q 'OQ-3'
}

@test "P1-2: D3.5 exige cuenta_agentes distinta, autor = cuenta_agentes, fallo cerrado" {
  sed -n '/^### D2/,/^### D3/p' "$SPEC" | grep -q '"cuenta_agentes"'
  l=$(grep -E '^5\. \*\*' "$SPEC")
  grep -q 'cuenta_agentes' <<<"$l"
  grep -q 'falta o coincide' <<<"$l"
}

@test "P1-2: AC de habilitación (credencial inaccesible, ruleset) y N2 cubre credencial compartida" {
  linea '- **AC-11.' | grep -q 'no es accesible'
  linea '- **AC-11.' | grep -q 'ruleset'
  linea '| N2 |' | grep -q 'credencial compartida'
}

@test "P2-1: sin ruta personal ni detalle operativo de tokens en la spec pública" {
  run grep -nE '/home/|tokens de `gh` de los agentes' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "P2-2: D4 define materialización y no promete revivir un revocado; D6 no reactiva desde suspendido sin decirlo" {
  grep -q 'Materialización' "$SPEC"
  run grep -F 'revivir un contrato revocado exige' "$SPEC"
  [ "$status" -ne 0 ]
  linea '| Enmendar C-0010 con C-0009 activo |' | grep -q 'contrato nuevo'
}

@test "P2-3: aprobar-pr recibe --huella y N3 la usa" {
  linea '### D3' | grep -q 'aprobar-pr'
  grep -q -- '--huella' <(sed -n '/^### D3/,/^### D4/p' "$SPEC")
  linea '| N3 |' | grep -q -- '--huella'
}

@test "P2-4: errores() es el paso 0 de D3 y AC-1 cuenta once" {
  sed -n '/^### D3/,/^### D4/p' "$SPEC" | grep -qE '^0\. \*\*.*errores\(\)'
  linea '- **AC-1.' | grep -q 'once'
}

@test "P2-5: AC-8 no promete independencia de orden y hay caso N18 de desorden" {
  run bash -c "grep -F -- '- **AC-8.' '$SPEC' | grep -q 'en cualquier orden de fusión'"
  [ "$status" -ne 0 ]
  linea '| N18 |' | grep -q 'orden'
}

@test "P2-6: una PR, un contrato (D3.6)" {
  grep -E '^6\. \*\*' "$SPEC" | grep -q 'un solo contrato'
}

@test "nit: la cabeza de Yema se cita como verificada, no con fecha de commit falsa" {
  run grep -F 'main 0ab314c, 2026-12-02' "$SPEC"
  [ "$status" -ne 0 ]
}
