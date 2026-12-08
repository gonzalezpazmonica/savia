# fake-gh.bash — `gh` falso para los tests de G2 (pre-tribunal-gates.sh). Sin red.
#
# Uso: load "fixtures/fake-gh"  (desde un .bats en tests/)  y luego:
#   fake_gh_install                      # crea el gh falso en $FAKE_GH_BIN (g2_make_gate lo cablea en la copia de la puerta)
#   fake_gh_perm HANDLE PERMISO [TIPO]   # respuesta de .../collaborators/HANDLE/permission (TIPO: User|Bot)
#   fake_gh_collab LOGIN [TIPO] [PERMISO]# añade a la lista de colaboradores (PERMISO: admin|write|read)
#   fake_gh_whoami LOGIN [TIPO]          # la cuenta con la que `gh` está autenticado (la que empuja el agente)
#   fake_gh_fail                         # todo `gh api` falla (sin red)
#   fake_gh_unauth                       # solo `gh api user` falla (sin sesión)
# Cada invocación queda en $FAKE_GH_LOG (una línea por llamada, los argumentos tal cual).
# Ninguna respuesta sale de la red: son ficheros en $FAKE_GH_DIR.

fake_gh_install() {
  # Directorio de trabajo del falso (sin relación con la puerta: G2 no tiene modo de prueba).
  # G2 bloquea si el llamante fija estas variables: los tests parten de un entorno sin ellas (CI las trae).
  unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST GH_REPO GH_CONFIG_DIR \
    GIT_DIR GIT_WORK_TREE GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
  FAKE_GH_ROOT="$BATS_TEST_TMPDIR/g2t"; mkdir -p "$FAKE_GH_ROOT"; chmod 700 "$FAKE_GH_ROOT"; export FAKE_GH_ROOT
  FAKE_GH_DIR="$FAKE_GH_ROOT/fake-gh"; FAKE_GH_BIN="$FAKE_GH_DIR/bin"; FAKE_GH_LOG="$FAKE_GH_DIR/log"
  rm -rf "$FAKE_GH_DIR"; mkdir -p "$FAKE_GH_BIN" "$FAKE_GH_DIR/perm"; : > "$FAKE_GH_LOG"
  export FAKE_GH_DIR FAKE_GH_BIN FAKE_GH_LOG
  # Rutas cocidas en el script: G2 lanza gh con un entorno construido, sin FAKE_GH_*.
  cat > "$FAKE_GH_BIN/gh" <<GH
#!/usr/bin/env bash
FAKE_GH_LOG="$FAKE_GH_LOG"; FAKE_GH_DIR="$FAKE_GH_DIR"
GH
  cat >> "$FAKE_GH_BIN/gh" <<'GH'
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
[[ -e "$FAKE_GH_DIR/fail" ]] && { echo "gh: dial tcp: lookup api.github.com: no such host" >&2; exit 4; }
[[ "${1:-}" == api ]] || { echo "gh falso: solo api" >&2; exit 1; }
p="${2:-}"
case "$p" in
  user)
    [[ -e "$FAKE_GH_DIR/unauth" ]] && { echo "gh: To get started with GitHub CLI, please run: gh auth login" >&2; exit 4; }
    cat "$FAKE_GH_DIR/user.json" ;;
  repos/*/*/collaborators\?*)
    cat "$FAKE_GH_DIR/collaborators.json" ;;
  repos/*/*/collaborators/*/permission)
    h="${p#repos/*/*/collaborators/}"; h="${h%/permission}"
    if [[ -f "$FAKE_GH_DIR/perm/$h.json" ]]; then cat "$FAKE_GH_DIR/perm/$h.json"
    else echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
  *) echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
  chmod +x "$FAKE_GH_BIN/gh"
  export PATH="$FAKE_GH_BIN:$PATH"
  # G2 no resuelve gh por PATH ni por variables: g2_make_gate reescribe la ruta fija en la copia de la puerta.
  # Por defecto: el agente empuja con una cuenta humana aparte (agente-cuenta) con write; hay otra persona con admin.
  fake_gh_whoami agente-cuenta User
  printf '[]' > "$FAKE_GH_DIR/collaborators.json"
  fake_gh_collab agente-cuenta User write
  fake_gh_collab otra-persona User admin
}

# g2_make_gate DIR [PYBIN] — copia de la puerta real en DIR/scripts, con sus rutas fijas reescritas.
# La puerta de producción no lee ninguna variable que cambie qué se ejecuta (HOLD #1796 r3 P1):
# los tests no se lo piden; reescriben en SU copia los directorios de ayudantes.
#   - validador: TOOL_DIRS pasa a (gh falso, /usr/bin, /usr/local/bin); git sigue siendo el real.
#   - con PYBIN: la puerta busca python3 solo en PYBIN (para sustituir al validador por un falso).
# Deja GATE_COPIA (ruta de la copia). Requiere fake_gh_install antes.
g2_make_gate() {
  local d="$1" pybin="${2:-}" repo
  repo="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  mkdir -p "$d/scripts/lib"
  cp "$repo/scripts/pre-tribunal-gates.sh" "$repo/scripts/savia-env.sh" "$d/scripts/"
  cp -r "$repo/scripts/lib/." "$d/scripts/lib/"
  sed -i "s|^ANCHOR_REPOS = .*|ANCHOR_REPOS = (\"org-test/repo-test\",)|" "$d/scripts/lib/g2_github_reviewer.py"
  sed -i "s|^TOOL_DIRS = .*|TOOL_DIRS = (\"$FAKE_GH_BIN\", \"/usr/bin\", \"/usr/local/bin\")|" "$d/scripts/lib/g2_github_reviewer.py"
  grep -q "^TOOL_DIRS = (\"$FAKE_GH_BIN\"" "$d/scripts/lib/g2_github_reviewer.py" || return 1
  grep -q '^ANCHOR_REPOS = ("org-test/repo-test",)' "$d/scripts/lib/g2_github_reviewer.py" || return 1
  if [[ -n "$pybin" ]]; then
    sed -i "s|for c in /usr/bin/python3 /usr/local/bin/python3; do|for c in $pybin/python3; do|" "$d/scripts/pre-tribunal-gates.sh"
    grep -q "for c in $pybin/python3; do" "$d/scripts/pre-tribunal-gates.sh" || return 1
  fi
  git -C "$d" init -q
  git -C "$d" remote get-url origin >/dev/null 2>&1 || \
    git -C "$d" remote add origin "$(printf 'https://%s/%s/%s.git' github.com org-test repo-test)"
  GATE_COPIA="$d/scripts/pre-tribunal-gates.sh"; export GATE_COPIA
}

fake_gh_perm() {  # handle permiso [tipo]
  local h="$1" perm="$2" type="${3:-User}"
  jq -cn --arg h "$h" --arg p "$perm" --arg t "$type" \
    '{permission:$p, role_name:$p, user:{login:$h, type:$t}}' > "$FAKE_GH_DIR/perm/$h.json"
}

fake_gh_collab() {  # login [tipo] [permiso]
  local l="$1" type="${2:-User}" perm="${3:-write}"
  jq -c --arg l "$l" --arg t "$type" --arg p "$perm" \
    '. + [{login:$l, type:$t, permissions:{admin:($p=="admin"), maintain:($p=="admin"), push:($p=="admin" or $p=="write"), triage:true, pull:true}}]' \
    "$FAKE_GH_DIR/collaborators.json" > "$FAKE_GH_DIR/c.tmp" && mv "$FAKE_GH_DIR/c.tmp" "$FAKE_GH_DIR/collaborators.json"
}

fake_gh_whoami() {  # login [tipo]
  jq -cn --arg l "$1" --arg t "${2:-User}" '{login:$l, type:$t}' > "$FAKE_GH_DIR/user.json"
}

fake_gh_fail()   { : > "$FAKE_GH_DIR/fail"; }
fake_gh_unauth() { : > "$FAKE_GH_DIR/unauth"; }
