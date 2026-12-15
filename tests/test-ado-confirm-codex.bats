#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TEST_TMP="$BATS_TEST_TMPDIR"
  BIN="$TEST_TMP/bin"
  mkdir -p "$BIN" "$TEST_TMP/home" "$TEST_TMP/approvals" "$TEST_TMP/cache"
  CURL_LOG="$TEST_TMP/curl.log"
  AZ_LOG="$TEST_TMP/az.log"
  export CURL_LOG AZ_LOG

  cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_LOG"
printf '%s\n' '{"count":0,"value":[],"workItems":[]}'
SH
  cat > "$BIN/az" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$AZ_LOG"
printf '%s\n' '{"id":123,"fields":{}}'
SH
  cat > "$BIN/jq" <<'SH'
#!/usr/bin/env bash
cat
SH
  chmod +x "$BIN/curl" "$BIN/az" "$BIN/jq"
}

count_calls() {
  local file="$1"
  if [[ -f "$file" ]]; then
    wc -l < "$file" | tr -d ' '
  else
    printf '0'
  fi
}

@test "bridge bloquea una escritura sin aprobación y no llama a curl" {
  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
    bash "$ROOT/scripts/ado-bridge.sh" post 'Project/_apis/wit/workitems/Task' '{"fields":{"System.Title":"uno"}}'

  [ "$status" -eq 3 ]
  [ "$(count_calls "$CURL_LOG")" -eq 0 ]
  [[ "$output" == *"CONFIRMACIÓN REQUERIDA"* ]]
}

@test "variables de entorno que pretenden saltar la confirmación no habilitan escrituras" {
  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
    AZDEVOPS_SKIP_CONFIRM=1 ADO_CONFIRM=0 SKIP_ADO_CONFIRMATION=true \
    bash "$ROOT/scripts/ado-bridge.sh" patch 'Project/_apis/wit/workitems/42' '[{"op":"replace","path":"/fields/System.State","value":"Done"}]'

  [ "$status" -eq 3 ]
  [ "$(count_calls "$CURL_LOG")" -eq 0 ]
}

@test "WIQL de solo consulta llega a la red sin aprobación" {
  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
    bash "$ROOT/scripts/ado-bridge.sh" wiql Project 'SELECT [System.Id] FROM WorkItems'

  [ "$status" -eq 0 ]
  [ "$(count_calls "$CURL_LOG")" -eq 1 ]
  [[ "$(cat "$CURL_LOG")" == *"Project/_apis/wit/wiql"* ]]
}

@test "la identidad pendiente cambia al variar organización, proyecto, operación o cuerpo" {
  local ids=() output id
  local -a requests=(
    "https://dev.azure.com/org-a|post|Project/_apis/wit/workitems/Task|{\"fields\":{\"System.Title\":\"uno\"}}"
    "https://dev.azure.com/org-b|post|Project/_apis/wit/workitems/Task|{\"fields\":{\"System.Title\":\"uno\"}}"
    "https://dev.azure.com/org-a|post|Other/_apis/wit/workitems/Task|{\"fields\":{\"System.Title\":\"uno\"}}"
    "https://dev.azure.com/org-a|patch|Project/_apis/wit/workitems/Task|{\"fields\":{\"System.Title\":\"uno\"}}"
    "https://dev.azure.com/org-a|post|Project/_apis/wit/workitems/Task|{\"fields\":{\"System.Title\":\"dos\"}}"
  )

  for request in "${requests[@]}"; do
    IFS='|' read -r org verb path body <<< "$request"
    run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
      "AZURE_DEVOPS_ORG_URL=$org" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
      "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
      bash "$ROOT/scripts/ado-bridge.sh" "$verb" "$path" "$body"
    [ "$status" -eq 3 ]
    id="${output##*ado-approve.sh }"
    id="${id%% *}"
    [[ "$id" =~ ^[0-9a-f]{16}$ ]]
    ids+=("$id")
  done

  [ "${#ids[@]}" -eq 5 ]
  local i j
  for ((i=0; i<${#ids[@]}; i++)); do
    for ((j=i+1; j<${#ids[@]}; j++)); do
      [ "${ids[$i]}" != "${ids[$j]}" ]
    done
  done
  [ "$(count_calls "$CURL_LOG")" -eq 0 ]
}

@test "firma ilegible o manipulada falla cerrada sin llamada de red" {
  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
    bash "$ROOT/scripts/ado-bridge.sh" post 'Project/_apis/wit/workitems/Task' '{"fields":{"System.Title":"uno"}}'
  [ "$status" -eq 3 ]

  local id
  id="${output##*ado-approve.sh }"
  id="${id%% *}"
  printf '%s\n' 'firma-manipulada' > "$TEST_TMP/approvals/ok-$id.sig"

  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" "TMPDIR=$TEST_TMP/cache" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_EXT_PAT=fake-pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "CURL_LOG=$CURL_LOG" \
    bash "$ROOT/scripts/ado-bridge.sh" post 'Project/_apis/wit/workitems/Task' '{"fields":{"System.Title":"uno"}}'

  [ "$status" -eq 3 ]
  [ "$(count_calls "$CURL_LOG")" -eq 0 ]
}

@test "update de azdevops-queries bloquea antes de ejecutar az" {
  printf '%s\n' 'fake-pat' > "$TEST_TMP/pat"
  run env "PATH=$BIN:$PATH" "HOME=$TEST_TMP/home" \
    "AZURE_DEVOPS_ORG_URL=https://dev.azure.com/org-a" "AZURE_DEVOPS_PAT_FILE=$TEST_TMP/pat" \
    "AZDEVOPS_APPROVAL_DIR=$TEST_TMP/approvals" "AZ_LOG=$AZ_LOG" \
    bash "$ROOT/scripts/azdevops-queries.sh" update Project 42 System.State Done

  [ "$status" -eq 3 ]
  [ "$(count_calls "$AZ_LOG")" -eq 0 ]
  [ "$(count_calls "$CURL_LOG")" -eq 0 ]
}

@test "consumo concurrente de una misma firma: solo un consumidor la usa (un solo uso)" {
  source "$BATS_TEST_DIRNAME/helpers/ado-patched-scripts.bash"
  local S="$TEST_TMP/patched" appr="$TEST_TMP/approver" dir="$TEST_TMP/conc" op="POST Project/x {}" id=0123456789abcdef
  ado_patched_copy "$ROOT" "$S" "$appr"
  mkdir -p "$appr" "$dir"
  openssl genpkey -algorithm ed25519 -out "$appr/key.pem" 2>/dev/null
  openssl pkey -in "$appr/key.pem" -pubout -out "$appr/pub.pem" 2>/dev/null
  local n=12 i fails=0 wins round real
  # openssl lento solo para el verify: ensancha la ventana verificar→borrar y hace la carrera determinista
  real="$(command -v openssl)"; mkdir -p "$TEST_TMP/slow"
  printf '#!/usr/bin/env bash\n[[ "$1" == pkeyutl && "$*" == *-verify* ]] && sleep 0.6\nexec %s "$@"\n' "$real" > "$TEST_TMP/slow/openssl"
  chmod +x "$TEST_TMP/slow/openssl"
  for round in 1 2 3; do
    printf '%s\n%s' "$op" "nonce$round" > "$dir/pending-$id"
    printf '%s\n%s' "$op" "nonce$round" > "$TEST_TMP/msg"
    openssl pkeyutl -sign -inkey "$appr/key.pem" -rawin -in "$TEST_TMP/msg" -out "$dir/ok-$id.sig"
    for ((i=0; i<n; i++)); do
      ( PATH="$TEST_TMP/slow:$PATH" bash -c 'source "$1/lib/ado-confirm.sh"; ado_approval_consume "$2" "$3" "$4"; echo $? > "$5"' _ "$S" "$dir" "$id" "$op" "$TEST_TMP/res-$round-$i" ) &
    done
    wait
    wins=0
    for ((i=0; i<n; i++)); do [ "$(cat "$TEST_TMP/res-$round-$i")" = 0 ] && wins=$((wins+1)); done
    [ "$wins" -eq 1 ] || fails=$((fails+1))
    [ ! -e "$dir/ok-$id.sig" ] && [ ! -e "$dir/pending-$id" ]
  done
  [ "$fails" -eq 0 ]
}
