#!/usr/bin/env bats
# Las variables GIT_* heredadas no cambian lo que un guion con autoridad lee de git.
# Cada caso: repositorio temporal propio («real») y uno ajeno («otro»).
# Ref: SE-343, SE-362, SE-501, autonomous-safety.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  REAL="$T/real"; OTHER="$T/otro"
  # El runner puede traer GIT_* propias: los repos del test no deben verlas.
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  export HOME="$T/home" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mkdir -p "$HOME"
}

teardown() { rm -rf "$T"; }

# new_repo <dir> <origen> — commitea lo que haya en <dir> y lo publica como origin/main.
new_repo() {
  git -C "$1" init -q -b main
  git -C "$1" remote add origin "$2"
  publish "$1"
}
publish() {
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m x
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}

# ── operator-grant.sh: raíz de confianza e identidad del repositorio ──
grant_setup() {
  mkdir -p "$REAL/scripts" "$REAL/config" "$OTHER/config" "$T/grants"
  cp "$ROOT/scripts/operator-grant.sh" "$REAL/scripts/"
  ssh-keygen -q -t ed25519 -N "" -f "$T/legit"
  ssh-keygen -q -t ed25519 -N "" -f "$T/foreign"
  signer() { printf 'op namespaces="savia-operator-grant" %s\n' "$(cut -d' ' -f1-2 "$1.pub")"; }
  signer "$T/legit" > "$REAL/config/operator-grant-signers"
  signer "$T/foreign" > "$OTHER/config/operator-grant-signers"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  new_repo "$OTHER" https://github.com/test-org/repo-a.git
  printf '#!/bin/bash\nprintf %%s aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$T/gh"; chmod +x "$T/gh"
  printf 'active_slug: "op"\n' > "$T/user.md"
  export SAVIA_GRANTS_DIR="$T/grants" SAVIA_ACTIVE_USER_FILE="$T/user.md" SAVIA_GRANT_TEST_MODE=1 SAVIA_GH_BIN="$T/gh"
  GRANT="$REAL/scripts/operator-grant.sh"
}
# request_and_sign <clave> — petición de merge de pr:1 firmada con <clave> en $T/req.sig.
request_and_sign() {
  bash "$GRANT" grant --scope merge --resource pr:1 --context t --ttl-hours 1 >/dev/null || [ $? -eq 4 ]
  cp "$T/grants/merge.request" "$T/req"
  rm -f "$T/req.sig"
  ssh-keygen -q -Y sign -f "$1" -n savia-operator-grant "$T/req"
}

@test "operator-grant: GIT_DIR heredado no cambia los firmantes al incorporar la firma" {
  grant_setup
  request_and_sign "$T/foreign"
  run env GIT_DIR="$OTHER/.git" bash "$GRANT" grant --scope merge --signature "$T/req.sig"
  [ "$status" -ne 0 ]
  [ ! -e "$T/grants/merge.json" ]
}

@test "operator-grant: la configuración heredada no cambia la identidad del repositorio firmada" {
  grant_setup
  run env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://github.com/otro-org/.insteadOf \
    GIT_CONFIG_VALUE_0=https://github.com/test-org/ \
    bash "$GRANT" grant --scope merge --resource pr:1 --context t --ttl-hours 1
  [ "$status" -eq 4 ]
  grep -q '"repo":"github.com/test-org/repo-a"' "$T/grants/merge.request"
}

@test "operator-grant: la firma legítima sigue valiendo con GIT_DIR ajeno" {
  grant_setup
  request_and_sign "$T/legit"
  run env GIT_DIR="$OTHER/.git" bash "$GRANT" grant --scope merge --signature "$T/req.sig"
  [ "$status" -eq 0 ]
  run env GIT_DIR="$OTHER/.git" bash "$GRANT" check --scope merge --resource pr:1
  [ "$status" -eq 0 ]
}

# ── risk-tier.py: lista de derivados leída de la base ──
tier_of() { python3 "$REAL/scripts/risk-tier.py" --diff ".scm/x/auth.py" --json | python3 -c 'import json,sys;print(json.load(sys.stdin)["tier"])'; }

@test "risk-tier: GIT_DIR heredado no rebaja el tier" {
  mkdir -p "$REAL/scripts" "$OTHER/scripts"
  cp "$ROOT/scripts/risk-tier.py" "$REAL/scripts/"
  : > "$REAL/scripts/derived-paths.txt"
  printf '.scm/x/\n' > "$OTHER/scripts/derived-paths.txt"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  new_repo "$OTHER" https://github.com/test-org/repo-a.git
  [ "$(tier_of)" = 3 ]
  [ "$(GIT_DIR="$OTHER/.git" tier_of)" = 3 ]
}

# ── confidentiality-scan.sh: qué diff se escanea ──
scan_setup() {
  mkdir -p "$REAL/scripts" "$REAL/.claude/hooks/lib" "$OTHER"
  cp "$ROOT/scripts/confidentiality-scan.sh" "$ROOT/scripts/generate-blocklist.sh" \
    "$ROOT/scripts/confidentiality-blocklist.txt" "$REAL/scripts/"
  cp "$ROOT/.claude/hooks/lib/gate-result.sh" "$REAL/.claude/hooks/lib/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  : > "$OTHER/f"; new_repo "$OTHER" https://github.com/test-org/repo-a.git
  printf 'PALABRA-VETADA\n' > "$T/bl"
  echo "dato PALABRA-VETADA" > "$REAL/nuevo.txt"
  SCAN="$REAL/scripts/confidentiality-scan.sh"
}

@test "confidentiality-scan --pr: GIT_DIR heredado no cambia el diff escaneado" {
  scan_setup
  git -C "$REAL" add nuevo.txt; git -C "$REAL" commit -qm pr
  run env GIT_DIR="$OTHER/.git" bash "$SCAN" --pr --blocklist "$T/bl"
  [ "$status" -eq 1 ]
}

@test "confidentiality-scan --pr-base: GIT_DIR heredado no cambia el diff escaneado" {
  scan_setup
  git -C "$REAL" add nuevo.txt; git -C "$REAL" commit -qm pr
  base="$(git -C "$REAL" rev-parse origin/main)"
  git -C "$OTHER" fetch -q "$REAL" "$base"
  run env GIT_DIR="$OTHER/.git" bash "$SCAN" --pr-base "$base" --blocklist "$T/bl"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PALABRA"* || "$output" == *"resultado: findings"* ]]
}

@test "confidentiality-scan --staged: GIT_INDEX_FILE ajeno no vacía el índice escaneado" {
  scan_setup
  git -C "$REAL" add nuevo.txt
  GIT_INDEX_FILE="$T/indice-ajeno" git -C "$REAL" read-tree HEAD
  run env GIT_INDEX_FILE="$T/indice-ajeno" bash "$SCAN" --staged --blocklist "$T/bl"
  [ "$status" -eq 1 ]
}

@test "confidentiality-scan --staged: respeta el índice temporal propio (git commit <ruta>)" {
  scan_setup
  cp "$REAL/.git/index" "$REAL/.git/next-index.lock"
  GIT_INDEX_FILE="$REAL/.git/next-index.lock" git -C "$REAL" add nuevo.txt
  run env GIT_INDEX_FILE="$REAL/.git/next-index.lock" bash "$SCAN" --staged --blocklist "$T/bl"
  [ "$status" -eq 1 ]
}

# ── merge-sprint-policy.py: identidad del remoto ──
@test "merge-sprint-policy: GIT_DIR heredado no cambia el repositorio de origin" {
  mkdir -p "$REAL" "$OTHER"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  new_repo "$OTHER" https://github.com/otro-org/repo-b.git
  run env GIT_DIR="$OTHER/.git" python3 -c '
import importlib.util, sys
s = importlib.util.spec_from_file_location("msp", sys.argv[1])
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.repo_de_origin(sys.argv[2]))' "$ROOT/scripts/merge-sprint-policy.py" "$REAL"
  [ "$status" -eq 0 ]
  [ "$output" = "test-org/repo-a" ]
}

# ── merge-sprint.sh: política leída de origin/main ──
@test "merge-sprint: GIT_DIR heredado no cambia la política de origin/main" {
  mkdir -p "$REAL/config" "$OTHER/config"
  echo "delegation_policy_sha256=real" > "$REAL/config/merge-sprint-policy.conf"
  echo "delegation_policy_sha256=otro" > "$OTHER/config/merge-sprint-policy.conf"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  new_repo "$OTHER" https://github.com/test-org/repo-a.git
  # El guion no es importable: se ejecutan su cabecera (saneado) y la función real.
  { sed -n '/^set -uo pipefail$/,/^ROOT=/p' "$ROOT/scripts/merge-sprint.sh" | sed '/^ROOT=/d'
    sed -n '/^main_policy_digest() {/,/^}/p' "$ROOT/scripts/merge-sprint.sh"
    echo 'GITROOT="$1"; main_policy_digest'; } > "$T/fn.sh"
  run env GIT_DIR="$OTHER/.git" bash "$T/fn.sh" "$REAL"
  [ "$status" -eq 0 ]
  [ "$output" = real ]
}

# ── push-pr.sh: rama sobre la que actúa ──
@test "push-pr: GIT_DIR heredado no cambia la rama evaluada" {
  mkdir -p "$REAL/scripts" "$OTHER"
  cp "$ROOT/scripts/push-pr.sh" "$REAL/scripts/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  new_repo "$OTHER" https://github.com/test-org/repo-a.git
  git -C "$OTHER" switch -q -c agent/otra
  # En main real debe negarse (exit 1, «On main»), diga lo que diga el repo ajeno.
  run env GIT_DIR="$OTHER/.git" bash "$REAL/scripts/push-pr.sh" --merge
  [ "$status" -eq 1 ]
  [[ "$output" == *"On main"* ]]
}

# ── operator-grant.sh: entorno exportado que no debe romper el guion ──
@test "operator-grant: GIT_BIN exportada no deja sin git al guion (identidad del remoto)" {
  grant_setup
  run env GIT_BIN=/usr/bin/git bash "$GRANT" grant --scope merge --resource pr:1 --context t --ttl-hours 1
  [ "$status" -eq 4 ]
  grep -q '"repo":"github.com/test-org/repo-a"' "$T/grants/merge.request"
}

@test "operator-grant: CDPATH heredado no cambia la raíz al invocarlo por ruta relativa" {
  grant_setup
  ln -s "$REAL" "$T/r"
  mkdir -p "$T/trampa/r/scripts"
  cd "$T"
  run env CDPATH="$T/trampa" bash r/scripts/operator-grant.sh grant --scope merge --resource pr:1 --context t --ttl-hours 1
  cd "$ROOT"
  [ "$status" -eq 4 ]
  grep -q '"repo":"github.com/test-org/repo-a"' "$T/grants/merge.request"
}

# ── Casos límite: GIT_DIR vacío o inexistente no deja a ningún guion sin leer su repo ──
@test "operator-grant: firma inválida (invalid) de clave ajena se rechaza con GIT_DIR vacío y no emite grant" {
  grant_setup
  request_and_sign "$T/foreign"
  run env GIT_DIR= bash "$GRANT" grant --scope merge --signature "$T/req.sig"
  [ "$status" -ne 0 ]
  [ ! -e "$T/grants/merge.json" ]
  # El rechazo es por la firma, no porque el guion se quede sin repositorio.
  run env GIT_DIR= bash "$GRANT" grant --scope merge --resource pr:1 --context t --ttl-hours 1
  [ "$status" -eq 4 ]
}

@test "operator-grant: GIT_DIR inexistente (nonexistent) no deja la petición sin identidad" {
  grant_setup
  run env GIT_DIR="$T/no-existe" bash "$GRANT" grant --scope merge --resource pr:1 --context t --ttl-hours 1
  [ "$status" -eq 4 ]
  grep -q '"repo":"github.com/test-org/repo-a"' "$T/grants/merge.request"
}

@test "confidentiality-scan --pr: GIT_DIR vacío (empty) da error por el hallazgo, no por falta de repo" {
  scan_setup
  git -C "$REAL" add nuevo.txt; git -C "$REAL" commit -qm pr
  run env GIT_DIR= bash "$SCAN" --pr --blocklist "$T/bl"
  [ "$status" -eq 1 ]
  [[ "$output" == *'"result":"findings"'* || "$output" == *"resultado: findings"* ]]
}

@test "push-pr: GIT_DIR inexistente (nonexistent) sigue bloqueando el merge desde main" {
  mkdir -p "$REAL/scripts"
  cp "$ROOT/scripts/push-pr.sh" "$REAL/scripts/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  run env GIT_DIR="$T/no-existe" bash "$REAL/scripts/push-pr.sh" --merge
  [ "$status" -eq 1 ]
  [[ "$output" == *"On main"* ]]
}
