#!/usr/bin/env bats
# test-se-101-output-cleanup.bats — SE-101: Output dir retention policy
# Verifies output-cleanup.sh behavior: exists, dry-run safety, telemetry protection.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/output-cleanup.sh"

# output/ no está versionada: en un checkout limpio no existe. Todos los casos usan mk_tree (árbol temporal),
# nunca el output/ real, que solo existe si otra suite lo creó antes.

@test "SE-101: output-cleanup.sh script exists and is executable" {
  [ -f "$SCRIPT" ] || { echo "Script missing: $SCRIPT" >&2; false; }
  [ -x "$SCRIPT" ] || { echo "Script not executable: $SCRIPT" >&2; false; }
  mk_tree
  # Verify it accepts --dry-run without error
  run bash "$CLEAN" --dry-run
  # Exit 0 means clean run (even if 0 stale files)
  [ "$status" -eq 0 ] || { echo "--dry-run failed with status $status: $output" >&2; false; }
}

@test "SE-101: --dry-run mode does not delete any files" {
  mk_tree
  # Count files before dry-run
  before=$(find "$T/output" -maxdepth 3 -type f | wc -l)
  [ "$before" -gt 0 ]
  run bash "$CLEAN" --dry-run
  [ "$status" -eq 0 ] || { echo "--dry-run exited $status" >&2; false; }
  after=$(find "$T/output" -maxdepth 3 -type f | wc -l)
  # File count must not decrease (cleanup-log may be created, so after >= before-1 is ok,
  # but we allow +1 for the log file itself being created)
  [ "$after" -ge "$before" ] || { echo "Files deleted during dry-run! before=$before after=$after" >&2; false; }
  # Output must mention dry-run
  echo "$output" | grep -qi "dry-run" || { echo "Expected 'dry-run' in output: $output" >&2; false; }
}

@test "SE-101: protected telemetry files are excluded from dry-run candidate list" {
  mk_tree
  run bash "$CLEAN" --dry-run
  [ "$status" -eq 0 ] || { echo "--dry-run exited $status" >&2; false; }
  # These two files must never appear in the stale list
  [[ "$output" != *"anti-adulation-telemetry.jsonl"* ]]
  [[ "$output" != *"quality-gate-history.jsonl"* ]]
}

# --- Comportamiento aislado: el script se copia a un arbol temporal ---

mk_tree() {
  T="$BATS_TEST_TMPDIR/tree"
  mkdir -p "$T/scripts" "$T/output/pentesting" "$T/output/baselines" "$T/output/sub"
  cp "$SCRIPT" "$T/scripts/output-cleanup.sh"
  touch -d '200 days ago' "$T/output/old.md" "$T/output/sub/old2.md" \
    "$T/output/anti-adulation-telemetry.jsonl" "$T/output/quality-gate-history.jsonl" \
    "$T/output/pentesting/old-scan.md" "$T/output/baselines/b.json" \
    "$T/output/cleanup-log-19990101.txt"
  touch -d '10 days ago' "$T/output/recent.md"
  CLEAN="$T/scripts/output-cleanup.sh"
}

@test "SE-101 aislado: dry-run lista solo antiguos no protegidos y no borra nada" {
  mk_tree
  run bash "$CLEAN" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"(2 found)"* ]]
  [[ "$output" == *"output/old.md"* ]]
  [[ "$output" == *"output/sub/old2.md"* ]]
  [[ "$output" != *"recent.md"* ]]
  [[ "$output" != *"old-scan.md"* ]]
  [[ "$output" != *"b.json"* ]]
  [[ "$output" != *"anti-adulation"* ]]
  [[ "$output" != *"quality-gate-history"* ]]
  [[ "$output" == *"Dry-run complete. 2 file(s) would be deleted."* ]]
  [ -f "$T/output/old.md" ]
  [ -f "$T/output/sub/old2.md" ]
}

@test "SE-101 aislado: sin argumentos el modo por defecto es dry-run" {
  mk_tree
  run bash "$CLEAN"
  [ "$status" -eq 0 ]
  [ -f "$T/output/old.md" ]
}

@test "SE-101 aislado: la edad en dias se informa y SAVIA_OUTPUT_RETENTION_DAYS mueve la frontera" {
  mk_tree
  run env SAVIA_OUTPUT_RETENTION_DAYS=5 bash "$CLEAN" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"(3 found)"* ]]
  [[ "$output" == *"recent.md"* ]]
  [[ "$output" == *"[200d]"* ]]
  run env SAVIA_OUTPUT_RETENTION_DAYS=300 bash "$CLEAN" --dry-run
  [[ "$output" == *"No files older than 300 days"* ]]
}

@test "SE-101 aislado: --execute con 'y' borra los antiguos y respeta protegidos y recientes" {
  mk_tree
  run bash -c "echo y | bash '$CLEAN' --execute"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Deleted 2 file(s). 0 failed."* ]]
  [ ! -e "$T/output/old.md" ]
  [ ! -e "$T/output/sub/old2.md" ]
  [ -f "$T/output/recent.md" ]
  [ -f "$T/output/pentesting/old-scan.md" ]
  [ -f "$T/output/baselines/b.json" ]
  [ -f "$T/output/anti-adulation-telemetry.jsonl" ]
  [ -f "$T/output/quality-gate-history.jsonl" ]
  [ -f "$T/output/cleanup-log-19990101.txt" ]
}

@test "SE-101 aislado: --execute con 'n' aborta con 1 y no borra" {
  mk_tree
  run bash -c "echo n | bash '$CLEAN' --execute"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Aborted"* ]]
  [ -f "$T/output/old.md" ]
}

@test "SE-101 aislado: el log registra modo, candidatos y resultado" {
  mk_tree
  bash "$CLEAN" --dry-run >/dev/null
  log=$(ls "$T"/output/cleanup-log-2*.txt)
  grep -q "Mode: dry-run | Retention: 90d | Stale: 2" "$log"
  grep -q "stale: output/old.md" "$log"
  grep -q "Result: dry-run, no files deleted" "$log"
}

@test "SE-101 aislado: retencion invalida o argumento desconocido salen con 2" {
  mk_tree
  for v in 0 abc -3 1.5; do
    run env SAVIA_OUTPUT_RETENTION_DAYS="$v" bash "$CLEAN" --dry-run
    [ "$status" -eq 2 ]
    [[ "$output" == *"must be a positive integer"* ]]
  done
  run bash "$CLEAN" --nuke
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown argument"* ]]
}

@test "SE-101 aislado: sin directorio output sale con 2 y --help con 0" {
  mk_tree
  mv "$T/output" "$T/moved"
  run bash "$CLEAN" --dry-run
  [ "$status" -eq 2 ]
  [[ "$output" == *"output dir not found"* ]]
  run bash "$CLEAN" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--execute"* ]]
}

@test "SE-101 aislado: ficheros mas hondos de 3 niveles no se consideran" {
  mk_tree
  mkdir -p "$T/output/a/b/c"
  touch -d '200 days ago' "$T/output/a/b/c/deep.md" "$T/output/a/b/ok.md"
  run bash "$CLEAN" --dry-run
  [[ "$output" == *"a/b/ok.md"* ]]
  [[ "$output" != *"deep.md"* ]]
}

@test "SE-101 aislado: retencion de 1 dia es valida y marca antiguo lo de hace 2 dias" {
  mk_tree
  touch -d '2 days ago' "$T/output/dos-dias.md"
  run env SAVIA_OUTPUT_RETENTION_DAYS=1 bash "$CLEAN" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"dos-dias.md"* ]]
  [[ "$output" == *"recent.md"* ]]
}

# --- Auditoria salidas/recorte: enlaces simbolicos (P1/P2) ---

@test "SE-101 TOCTOU: output/sub cambiado a symlink tras listar no borra fuera de output/" {
  mk_tree
  OUT_EXT="$BATS_TEST_TMPDIR/outside"
  mkdir -p "$OUT_EXT"
  touch -d '200 days ago' "$OUT_EXT/old2.md"
  # Tras el swap, output/sub/old2.md resolveria a outside/old2.md
  ( sleep 1; mv "$T/output/sub" "$T/output/sub.orig"; ln -s "$OUT_EXT" "$T/output/sub"; echo y ) \
    | bash "$CLEAN" --execute >/dev/null 2>&1 || true
  [ -f "$OUT_EXT/old2.md" ]
}

@test "SE-101: log del dia que es symlink no escribe en el destino externo" {
  mk_tree
  EXT="$BATS_TEST_TMPDIR/ext-log.txt"
  : > "$EXT"
  ln -s "$EXT" "$T/output/cleanup-log-$(date +%Y%m%d).txt"
  run bash "$CLEAN" --dry-run
  [ "$status" -ne 0 ]
  [ ! -s "$EXT" ]
}

@test "SE-101: output/ que es symlink se rechaza" {
  mk_tree
  EXT="$BATS_TEST_TMPDIR/ext-out"
  mkdir -p "$EXT"; touch -d '200 days ago' "$EXT/old.md"
  mv "$T/output" "$T/output.orig"; ln -s "$EXT" "$T/output"
  run bash "$CLEAN" --execute <<< "y"
  [ "$status" -ne 0 ]
  [ -f "$EXT/old.md" ]
}
