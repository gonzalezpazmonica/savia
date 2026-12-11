#!/usr/bin/env bats
# Auditoría externa de instaladores (Codex, main bc04e00), hallazgos P2:
#  1. scripts/savia-install.sh descargaba Node a /tmp/savia-node.tar.xz (nombre fijo:
#     curl -o sigue un symlink plantado por otro usuario).
#  2. scripts/install-prepush-hook.sh insertaba la ruta del gate sin escapar en el
#     wrapper: $() o backticks en la ruta se ejecutaban en cada push.
#
# Nada corre contra el sistema real: HOME y PROJECT_ROOT en un directorio temporal,
# PATH reducido a stubs y enlaces a utilidades base (sin node).

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
  W="$(mktemp -d)"
  cd "$W"
}

teardown() {
  cd /
  [[ -n "${W:-}" && -d "$W" ]] && chmod -R u+w "$W" 2>/dev/null
  [[ -n "${W:-}" && -d "$W" ]] && find "$W" -mindepth 0 -delete 2>/dev/null || true
}

# PATH aislado sin node: solo utilidades base enlazadas + stubs.
aislar_path() {
  mkdir -p "$W/bin"
  local t p
  for t in python3 bash env dirname basename mkdir tar xz mktemp rm cat date sed grep tr head tail \
           ls chmod cp mv ln touch find sleep uname id readlink stat git cut sort awk wc; do
    p="$(command -v "$t" 2>/dev/null)" || continue
    ln -sf "$p" "$W/bin/$t"
  done
  printf '#!/usr/bin/env bash\n[[ "${1:-}" == -l ]] && exit 1\ncat >/dev/null; exit 0\n' > "$W/bin/crontab"
  # curl falso: anota el destino de -o y el modo de su directorio; escribe basura.
  cat > "$W/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do
  [[ "$1" == "-o" ]] && { out="$2"; shift; }
  shift
done
{ printf 'OUT=%s\n' "$out"; printf 'MODE=%s\n' "$(stat -c %a "$(dirname "$out")")"; } > "$W_LOG/curl.log"
printf 'no-es-un-tarball' > "$out"
exit 0
EOF
  chmod +x "$W/bin/crontab" "$W/bin/curl"
}

correr_install() {
  local root="$W/proyecto"
  mkdir -p "$root/scripts" "$W/home" "$W/tmp"
  cp "$REPO/scripts/savia-install.sh" "$root/scripts/"
  cp -r "$REPO/scripts/lib" "$root/scripts/"
  aislar_path
  (cd "$W" && HOME="$W/home" TMPDIR="$W/tmp" PATH="$W/bin" W_LOG="$W" PROJECT_ROOT="$root" \
    bash "$root/scripts/savia-install.sh" --quiet) </dev/null >/dev/null 2>&1 || true
}

@test "node: la descarga no usa el nombre fijo /tmp/savia-node.tar.xz" {
  correr_install
  [[ -f "$W/curl.log" ]]
  local out
  out="$(sed -n 's/^OUT=//p' "$W/curl.log")"
  [[ -n "$out" ]]
  [[ "$out" != "/tmp/savia-node.tar.xz" ]]
}

@test "node: la descarga va a un directorio propio 0700 bajo TMPDIR" {
  correr_install
  [[ -f "$W/curl.log" ]]
  local out mode
  out="$(sed -n 's/^OUT=//p' "$W/curl.log")"
  mode="$(sed -n 's/^MODE=//p' "$W/curl.log")"
  [[ "$out" == "$W/tmp/"*/* ]]
  [[ "$mode" == "700" ]]
}

@test "node: el directorio temporal se borra al terminar" {
  correr_install
  [[ -f "$W/curl.log" ]]
  [[ "$(sed -n 's/^OUT=//p' "$W/curl.log")" == "$W/tmp/"* ]]
  [[ -z "$(find "$W/tmp" -mindepth 1 -print -quit)" ]]
}

# ── install-prepush-hook.sh ─────────────────────────────────────────────────

# Copia los scripts a un directorio con metacaracteres en la ruta, instala en un
# repo temporal y ejecuta el hook resultante.
instalar_hook_en() {
  local nombre="$1" d repo
  d="$W/$nombre"
  repo="$W/repo"
  mkdir -p "$d/scripts" "$repo"
  cp "$REPO/scripts/install-prepush-hook.sh" "$d/scripts/"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$d/scripts/pre-push-security-gate.sh"
  git -C "$repo" init -q
  bash "$d/scripts/install-prepush-hook.sh" --repo "$repo" >/dev/null 2>&1
  HOOK="$repo/.git/hooks/pre-push"
}

@test "hook: ruta del gate con \$() no se ejecuta al lanzar el hook" {
  instalar_hook_en 'a$(touch centinela)b'
  [[ -f "$HOOK" ]]
  (cd "$W" && bash "$HOOK" origin url </dev/null) >/dev/null 2>&1 || true
  [[ -z "$(find "$W" -name centinela -print -quit)" ]]
}

@test "hook: ruta del gate con backticks no se ejecuta al lanzar el hook" {
  instalar_hook_en 'a`touch centinela`b'
  [[ -f "$HOOK" ]]
  (cd "$W" && bash "$HOOK" origin url </dev/null) >/dev/null 2>&1 || true
  [[ -z "$(find "$W" -name centinela -print -quit)" ]]
}

@test "hook: con ruta hostil sigue invocando al gate de esa ruta" {
  instalar_hook_en 'a$(touch centinela)b'
  [[ -f "$HOOK" ]]
  printf '#!/usr/bin/env bash\ntouch "%s/gate-corrio"\nexit 0\n' "$W" \
    > "$W"'/a$(touch centinela)b/scripts/pre-push-security-gate.sh'
  (cd "$W" && bash "$HOOK" origin url </dev/null) >/dev/null 2>&1 || true
  [[ -f "$W/gate-corrio" ]]
}

@test "hook: ruta normal sigue funcionando" {
  instalar_hook_en 'normal'
  printf '#!/usr/bin/env bash\ntouch "%s/gate-corrio"\nexit 0\n' "$W" \
    > "$W/normal/scripts/pre-push-security-gate.sh"
  (cd "$W" && bash "$HOOK" origin url </dev/null) >/dev/null 2>&1
  [[ -f "$W/gate-corrio" ]]
}
