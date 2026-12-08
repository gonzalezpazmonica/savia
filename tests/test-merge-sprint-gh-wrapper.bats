#!/usr/bin/env bats
# Ref: SE-362 / SE-488 · revisión r6 de la PR #1787, P1-1.
# MERGE_SPRINT_TEST_MODE=2 acepta GH por entorno y solo exige que viva bajo TMPDIR. Un envoltorio bajo TMPDIR que
# reenvía al gh real (que vive fuera de TMPDIR) convertía el modo de prueba en una vía de fusión real.
# El «gh real» aquí es un segundo gh falso FUERA de TMPDIR que deja marca si alguien lo invoca; ninguna prueba toca GitHub.

setup() {
  T="$BATS_TEST_TMPDIR/wrapper"
  mkdir -p "$T/repo/scripts" "$T/repo/config" "$T/fakebin" "$T/w" "$T/home"
  REAL="$(mktemp -d /var/tmp/ms-real-gh.XXXXXX)"
  export T REAL TMPDIR="$BATS_TEST_TMPDIR"
  export HOME="$T/home"
  export MERGE_SPRINT_TEST_MODE=2 MERGE_SPRINT_HOME="$T/state" MERGE_SPRINT_RESYNC=0
  unset MERGE_SPRINT_EXTERNAL_BIN MERGE_SPRINT_QUEUE GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GH_CONFIG_DIR XDG_CONFIG_HOME
  SCRIPT="$T/repo/scripts/merge-sprint.sh"
  cp scripts/merge-sprint.sh scripts/merge-sprint-policy.py scripts/derived.sh scripts/derived-paths.txt \
    scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$T/repo/scripts/"
  mkdir -p "$T/repo/scripts/lib"; cp scripts/lib/path-contain.sh scripts/lib/safe_rmtree.py "$T/repo/scripts/lib/"
  cp config/merge-sprint-policy.conf "$T/repo/config/merge-sprint-policy.conf"
  export MERGE_SPRINT_POLICY="$T/repo/config/merge-sprint-policy.conf"
  export MERGE_SPRINT_APPROVAL_POLICY="$T/none.json"

  # gh falso legítimo (bajo TMPDIR): lo que usan las pruebas
  cat > "$T/fakebin/gh" <<'FAKE'
#!/usr/bin/env bash
{ echo "HOME=$HOME"; echo "PATH=$PATH"; echo "GH_TOKEN=${GH_TOKEN-}"; echo "GITHUB_TOKEN=${GITHUB_TOKEN-}"
  echo "GH_ENTERPRISE_TOKEN=${GH_ENTERPRISE_TOKEN-}"; echo "GH_CONFIG_DIR=${GH_CONFIG_DIR-}"; echo "ARGS=$*"; } >> "${FAKE_ENV_LOG:-/dev/null}"
case "$*" in
  "pr list "*) exit 0 ;;
  *protection/required_status_checks*) printf 'contexts\tCI\n' ;;
  "label create "*|"label list "*) exit 0 ;;
  "api user"*) echo executor ;;
  *) exit 1 ;;
esac
FAKE
  chmod +x "$T/fakebin/gh"

  # «gh real» simulado FUERA de TMPDIR: marca si lo invocan y marca distinta si lo invocan con credenciales
  cat > "$REAL/gh" <<'REALGH'
#!/usr/bin/env bash
D="$(dirname "${BASH_SOURCE[0]}")"
echo "$*" >> "$D/invoked"
[[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}${GH_ENTERPRISE_TOKEN:-}" ]] || echo "$*" >> "$D/with-token"
[[ ! -f "${GH_CONFIG_DIR:-/nonexistent}/hosts.yml" ]] || echo "$*" >> "$D/with-config"
[[ "${HOME:-}" != "$REAL_HOME" ]] || echo "$*" >> "$D/with-home"
case "$*" in
  "pr list "*) exit 0 ;;
  *protection/required_status_checks*) printf 'contexts\tCI\n' ;;
  "label create "*|"label list "*) exit 0 ;;
  "api user"*) echo realuser ;;
  *) exit 1 ;;
esac
REALGH
  chmod +x "$REAL/gh"
  mkdir -p "$REAL/cfg"; echo "github.com: {oauth_token: x}" > "$REAL/cfg/hosts.yml"
  export REAL_HOME="$REAL/home"

  git init -q --bare "$T/origin.git"
  git -C "$T/repo" init -q -b main
  git -C "$T/repo" add -A
  git -C "$T/repo" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m fixture
  git -C "$T/repo" remote add origin "$T/origin.git"
  git -C "$T/repo" push -q origin main
  git -C "$T/repo" fetch -q origin
  export MERGE_SPRINT_GIT_ROOT="$T/repo"
}

teardown() { [[ -z "${REAL:-}" ]] || find "$REAL" -mindepth 0 -delete 2>/dev/null || true; }

# plan y grant con el gh falso legítimo; el run se lanza luego con el GH bajo prueba
plan_grant_with_fake() {
  export GH="$T/fakebin/gh"
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ] || { echo "plan: $output"; return 1; }
  run bash "$SCRIPT" grant "$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)"
  [ "$status" -eq 0 ] || { echo "grant: $output"; return 1; }
}

@test "precondición: plan llama a GH (la prueba de reenvío no es vacía)" {
  plan_grant_with_fake
  export GH="$T/fakebin/gh" FAKE_ENV_LOG="$T/env.log"
  : > "$FAKE_ENV_LOG"
  run bash "$SCRIPT" plan
  [ -s "$FAKE_ENV_LOG" ] || { echo "plan no llamó a GH: $output"; return 1; }
}

@test "run en modo de prueba se niega sin llamar a GH (sustituye a «run llama a GH», prohibido por diseño)" {
  plan_grant_with_fake
  export GH="$T/fakebin/gh" FAKE_ENV_LOG="$T/env.log"
  : > "$FAKE_ENV_LOG"
  run bash "$SCRIPT" run
  [ "$status" -eq 3 ]
  [[ "$output" == *"modo de prueba no puede fusionar"* ]]
  [ ! -s "$FAKE_ENV_LOG" ] || { echo "run llamó a GH: $(cat "$FAKE_ENV_LOG")"; return 1; }
}

@test "P1 r6: envoltorio TMPDIR con exec gh no llega al gh real en modo 2" {
  printf '#!/usr/bin/env bash\nexec gh "$@"\n' > "$T/w/gh"; chmod +x "$T/w/gh"
  plan_grant_with_fake
  export GH="$T/w/gh" PATH="$REAL:$PATH"
  run bash "$SCRIPT" plan
  [ ! -e "$REAL/invoked" ] || { echo "llegó al gh real: $(cat "$REAL/invoked")"; return 1; }
}

@test "P1 r6: envoltorio que fija HOME, GH_CONFIG_DIR y token no llega al gh real en modo 2" {
  printf '#!/usr/bin/env bash\nexec env HOME="%s" GH_CONFIG_DIR="%s" GH_TOKEN=tok GITHUB_TOKEN=tok gh "$@"\n' "$REAL/home" "$REAL/cfg" > "$T/w/gh"
  chmod +x "$T/w/gh"
  plan_grant_with_fake
  export GH="$T/w/gh" PATH="$REAL:$PATH"
  run bash "$SCRIPT" plan
  [ ! -e "$REAL/invoked" ] || { echo "llegó al gh real: $(cat "$REAL/invoked")"; return 1; }
  [ ! -e "$REAL/with-token" ] && [ ! -e "$REAL/with-config" ] && [ ! -e "$REAL/with-home" ]
}

@test "P1 r6: el gh de prueba no hereda tokens, GH_CONFIG_DIR ni el HOME del llamante" {
  plan_grant_with_fake
  export GH="$T/fakebin/gh" FAKE_ENV_LOG="$T/env.log"
  : > "$FAKE_ENV_LOG"
  run env GH_TOKEN=t1 GITHUB_TOKEN=t2 GH_ENTERPRISE_TOKEN=t3 GH_CONFIG_DIR="$REAL/cfg" bash "$SCRIPT" plan
  [ -s "$FAKE_ENV_LOG" ]
  if grep -E '^(GH_TOKEN|GITHUB_TOKEN|GH_ENTERPRISE_TOKEN|GH_CONFIG_DIR)=.+' "$FAKE_ENV_LOG"; then return 1; fi
  if grep -qx "HOME=$HOME" "$FAKE_ENV_LOG"; then return 1; fi
  grep -q "^HOME=$MERGE_SPRINT_HOME" "$FAKE_ENV_LOG"
}

@test "P1 r6: el PATH del gh de prueba no contiene el directorio del gh real" {
  plan_grant_with_fake
  export GH="$T/fakebin/gh" FAKE_ENV_LOG="$T/env.log" PATH="$REAL:$PATH"
  : > "$FAKE_ENV_LOG"
  run bash "$SCRIPT" plan
  [ -s "$FAKE_ENV_LOG" ]
  if grep '^PATH=' "$FAKE_ENV_LOG" | sed 's/^PATH=//' | tr ':' '\n' | grep -qx "$REAL"; then return 1; fi
  ! grep '^PATH=' "$FAKE_ENV_LOG" | sed 's/^PATH=//' | tr ':' '\n' | grep -qx "$(dirname "$(command -v gh)")"
}

@test "P1 r6: GH como enlace simbólico se rechaza en modo 2" {
  ln -s "$T/fakebin/gh" "$T/w/gh-link"
  export GH="$T/w/gh-link"
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
  [[ "$output" == *"GH"* ]]
}

@test "P1 r6: GH que resuelve al binario gh real se rechaza en modo 2" {
  ln -s "$REAL/gh" "$T/w/gh-real-link"
  export GH="$T/w/gh-real-link"
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
  [ ! -e "$REAL/invoked" ]
}

@test "P1 r6 (P2-1): GH bajo TMPDIR cuyo contenido es el del gh del PATH se rechaza en modo 2" {
  # el gh del PATH (fuera de TMPDIR, como el real) es un script de texto, no un ELF: solo la comparación de contenido puede rechazar la copia
  export PATH="$REAL:$PATH"
  cp "$(command -v gh)" "$T/w/gh-same"; chmod +x "$T/w/gh-same"
  export GH="$T/w/gh-same"
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
  [[ "$output" == *"GH"* ]]
}

@test "P1 r6 (P2-2): dentro del envoltorio no hay ningún gh en el PATH, aunque el real viva en /usr/bin" {
  printf '#!/usr/bin/env bash\n{ command -v gh || echo NOGH; } > "%s"\nexec "%s" "$@"\n' "$T/w/which.log" "$T/fakebin/gh" > "$T/w/gh"
  chmod +x "$T/w/gh"
  plan_grant_with_fake
  export GH="$T/w/gh"
  run bash "$SCRIPT" plan
  [ -s "$T/w/which.log" ]
  [ "$(cat "$T/w/which.log")" = NOGH ]
}

@test "P1 r6 (P2-2): límite documentado: un envoltorio con la ruta absoluta del gh real solo recibe el entorno saneado" {
  printf '#!/usr/bin/env bash\nenv > "%s"\nexec "%s" "$@"\n' "$T/w/env.log" "$T/fakebin/gh" > "$T/w/gh"
  chmod +x "$T/w/gh"
  plan_grant_with_fake
  export GH="$T/w/gh"
  run env GH_TOKEN=t1 GITHUB_TOKEN=t2 GH_ENTERPRISE_TOKEN=t3 GH_CONFIG_DIR="$REAL/cfg" XDG_CONFIG_HOME="$REAL/cfg" bash "$SCRIPT" plan
  [ -s "$T/w/env.log" ]
  if grep -E '^(GH_TOKEN|GITHUB_TOKEN|GH_ENTERPRISE_TOKEN|GH_CONFIG_DIR|XDG_CONFIG_HOME)=' "$T/w/env.log"; then return 1; fi
  grep -q "^HOME=$MERGE_SPRINT_HOME/" "$T/w/env.log"
}

@test "P1 r6: GH que es un binario ELF se rechaza en modo 2" {
  cp "$(command -v ls)" "$T/w/gh-elf"; chmod +x "$T/w/gh-elf"
  export GH="$T/w/gh-elf"
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
}
