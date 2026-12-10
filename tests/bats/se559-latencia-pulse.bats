#!/usr/bin/env bats
# SE-559 S0 P1 — latencia de detección de Pulse: fin de trabajo -> primer aviso de respaldo (solo lectura).
# Ref: AC-1, AC-2, AC-5, AC-9, AC-10. Presupuesto de SE-559: 3 tests nuevos en total; son estos.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
LAT="$REPO_ROOT/scripts/pulse-latencia.py"

# ev TIPO ID AT [CLASE] -> una línea del ledger (formato real de Pulse)
ev() { printf '{"tipo":"%s","at":"%s","clase":"%s","peticion_id":"%s","ref":"%s","job_id":"j-%s"}\n' "$1" "$3" "${4:-ninguna}" "$2" "$2" "$2"; }

setup() {
  D="$BATS_TEST_TMPDIR/pulse"; mkdir -p "$D"
}

teardown() { chmod -R u+rwX "$D" 2>/dev/null || true; }

@test "sin registros o con pocos casos: sin datos o inconcluyente, nunca cero" {
  run python3 -I "$LAT" --data-dir "$D"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sin datos"* ]]
  [[ "$output" != *"p50: 0"* ]]
  : > "$D/eventos.jsonl"
  run python3 -I "$LAT" --data-dir "$D"
  [[ "$output" == *"sin datos"* ]]
  { ev job_finished a1 2026-12-01T10:00:00Z; ev aviso_respaldo a1 2026-12-01T10:05:00Z; } > "$D/eventos.jsonl"
  run python3 -I "$LAT" --data-dir "$D"
  [[ "$output" == *"inconcluyente"* && "$output" == *"n=1"* ]]
}

@test "percentiles con n visible, cuota excluida y solo agregados" {
  : > "$D/eventos.jsonl"
  for i in $(seq 1 100); do
    s=$(printf '%02d' $(( (i - 1) % 60 )))
    m=$(( (i - 1) / 60 ))
    # el aviso llega i segundos después del fin
    ev job_finished "k$i" "2026-12-01T10:0$m:${s}Z" >> "$D/eventos.jsonl"
    t=$(date -u -d "2026-12-01T10:0$m:${s}Z + $i seconds" +%Y-%m-%dT%H:%M:%SZ)
    ev aviso_respaldo "k$i" "$t" >> "$D/eventos.jsonl"
  done
  ev job_finished q1 2026-12-01T11:00:00Z cuota >> "$D/eventos.jsonl"
  ev aviso_respaldo q1 2026-12-01T19:00:00Z >> "$D/eventos.jsonl"
  run python3 -I "$LAT" --data-dir "$D"
  [ "$status" -eq 0 ]
  [[ "$output" == *"n=100"* ]]
  [[ "$output" == *"p50: 50"* && "$output" == *"p95: 95"* && "$output" == *"p99: 99"* ]]
  [[ "$output" == *"excluidos por cuota: 1"* ]]
  [[ "$output" != *"k1"* && "$output" != *"$D"* && "$output" != *"j-"* ]]
}

@test "la medición no modifica el ledger" {
  { ev job_finished a1 2026-12-01T10:00:00Z; ev aviso_respaldo a1 2026-12-01T10:05:00Z; } > "$D/eventos.jsonl"
  chmod 444 "$D/eventos.jsonl"; chmod 555 "$D"
  antes="$(sha256sum "$D/eventos.jsonl")"; lista="$(ls -la "$D" | sed 1d)"
  run python3 -I "$LAT" --data-dir "$D"
  [ "$status" -eq 0 ]
  [ "$antes" = "$(sha256sum "$D/eventos.jsonl")" ]
  [ "$lista" = "$(ls -la "$D" | sed 1d)" ]
  chmod 755 "$D"
}
