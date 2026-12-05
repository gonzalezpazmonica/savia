#!/usr/bin/env bats
# Paso PQC de tls-security-check.sh: grupo de intercambio de claves TLS 1.3
# negociado (híbrido postcuántico / clásico / no determinado).
# Servidores openssl s_server efímeros solo en 127.0.0.1; sin hosts reales.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TLS_SCRIPT="$REPO_ROOT/scripts/tls-security-check.sh"
  T="$(mktemp -d)"
  mkdir -p "$T/scripts" "$T/bin"
  cp "$TLS_SCRIPT" "$T/scripts/"
  OUT="$T/output/security"
  for b in bash python3 date mkdir cat grep sed head tr echo dirname env rm timeout awk sleep cut mktemp find; do
    p="$(command -v $b)" && ln -sf "$p" "$T/bin/$b"
  done
  SRV=""
}

teardown() {
  [[ -n "$SRV" ]] && kill "$SRV" 2>/dev/null
  [[ -n "${T:-}" ]] && find "$T" -delete
  true
}

need_mlkem() {
  command -v openssl >/dev/null || skip "openssl no instalado"
  openssl list -tls-groups 2>/dev/null | grep -qi mlkem || skip "openssl local sin ML-KEM"
  ln -sf "$(command -v openssl)" "$T/bin/openssl"
}

# start_server <grupos del servidor>: s_server TLS 1.3 efímero en 127.0.0.1
start_server() {
  local groups="$1"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -keyout "$T/k.pem" -out "$T/c.pem" -days 1 -subj "/CN=localhost" 2>/dev/null
  PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
  openssl s_server -accept "127.0.0.1:$PORT" -cert "$T/c.pem" -key "$T/k.pem" \
    -tls1_3 -groups "$groups" -quiet >"$T/srv.log" 2>&1 </dev/null &
  SRV=$!
  for _ in $(seq 1 50); do
    (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null && break
    sleep 0.1
  done
}

run_tls() { run env PATH="$T/bin" bash "$T/scripts/tls-security-check.sh" "$@"; }
jget() { python3 -c "import sys,json; d=json.load(open(sys.argv[1])); print($2)" "$1"; }
report() { ls "$OUT"/tls-check-127.0.0.1-*.json | head -1; }

@test "PQC20: sin la herramienta timeout, un servidor mudo no cuelga el comprobador" {
  find "$T/bin" -name timeout -delete
  printf '#!/usr/bin/env bash\ncase "$1" in list) echo X25519MLKEM768 ;; s_client) sleep 30 ;; esac\n' > "$T/bin/openssl"
  chmod +x "$T/bin/openssl"
  start=$SECONDS
  run env PATH="$T/bin" PQC_TIMEOUT=2 bash "$T/scripts/tls-security-check.sh" --host 127.0.0.1 --port 9 --pqc-only
  [ $((SECONDS - start)) -lt 15 ]
  [[ "$output" == *"PQC_KEX: no_determinado"* ]]
}

@test "PQC01: servidor híbrido X25519MLKEM768 se clasifica como híbrido" {
  need_mlkem
  start_server X25519MLKEM768:X25519
  run_tls --host 127.0.0.1 --port "$PORT"
  [[ "$output" == *"PQC_KEX: hibrido X25519MLKEM768"* ]]
  [ "$(jget "$(report)" "(d['pqc_kex']['class'], d['pqc_kex']['group'])")" = "('hibrido', 'X25519MLKEM768')" ]
}

@test "PQC02: servidor solo clásico X25519 se clasifica como clásico" {
  need_mlkem
  start_server X25519
  run_tls --host 127.0.0.1 --port "$PORT"
  [[ "$output" == *"PQC_KEX: clasico X25519"* ]]
  [ "$(jget "$(report)" "(d['pqc_kex']['class'], d['pqc_kex']['group'])")" = "('clasico', 'X25519')" ]
}

@test "PQC03: openssl local sin ML-KEM es no determinado con motivo, nunca clásico" {
  mkdir -p "$T/shim"
  cat > "$T/bin/openssl" <<'EOS'
#!/usr/bin/env bash
# shim: openssl sin ML-KEM; un s_client real aquí daría un grupo clásico
case "$1" in
  list) printf 'X25519\nsecp256r1\n' ;;
  s_client) echo "Negotiated TLS1.3 group: X25519"; exit 0 ;;
esac
exit 0
EOS
  chmod +x "$T/bin/openssl"
  run_tls --host 127.0.0.1 --port 9
  [[ "$output" == *"PQC_KEX: no_determinado"* ]]
  [[ "$output" != *"PQC_KEX: clasico"* ]]
  f="$(report)"
  [ "$(jget "$f" "d['pqc_kex']['class']")" = "no_determinado" ]
  [[ "$(jget "$f" "d['pqc_kex']['reason']")" == *"ML-KEM"* ]]
}

@test "PQC04: sin openssl en el PATH es no determinado con motivo" {
  run_tls --host 127.0.0.1 --port 9
  f="$(report)"
  [ "$(jget "$f" "d['pqc_kex']['class']")" = "no_determinado" ]
  [[ "$(jget "$f" "d['pqc_kex']['reason']")" == *"openssl"* ]]
}

@test "PQC05: sin servidor escuchando es no determinado, no clásico" {
  need_mlkem
  run_tls --host 127.0.0.1 --port 9
  [ "$(jget "$(report)" "d['pqc_kex']['class']")" = "no_determinado" ]
}

@test "PQC06: --pqc-only solo informa del grupo, sin informe ni testssl" {
  need_mlkem
  start_server X25519MLKEM768:X25519
  run_tls --host 127.0.0.1 --port "$PORT" --pqc-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"PQC_KEX: hibrido X25519MLKEM768"* ]]
  [ ! -d "$OUT" ]
}

@test "PQC07: --pqc-only sale con 2 si no se puede determinar" {
  run_tls --host 127.0.0.1 --port 9 --pqc-only
  [ "$status" -eq 2 ]
  [[ "$output" == *"PQC_KEX: no_determinado"* ]]
}

@test "PQC08: el campo pqc_kex no cambia la nota ni el exit del modo Docker" {
  run_tls --host 127.0.0.1 --port 9
  [ "$status" -eq 2 ]
  [[ "$output" == *"GRADE: UNKNOWN"* ]]
}
