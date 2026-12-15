#!/usr/bin/env bats
# Auditoría Codex «setup-drivers» (aud6): 5 hallazgos, cada uno con su reproducción.
# H1 setup-memory modos privados · H2 permisos sin intérpretes genéricos ·
# H3 backup verificado · H4 merge-drivers falla si git config falla ·
# H5 setup-savia-remote con modos explícitos.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  T="$BATS_TEST_TMPDIR"
}
teardown() { cd /; }

mode() { stat -c %a "$1"; }

# ── H1 ──────────────────────────────────────────────────────────────────────
@test "H1 setup-memory: directorios 0700 y ficheros 0600 aunque la umask sea 022" {
  umask 022
  SAVIA_MEMORY_DIR="$T/a/b/memory" run bash scripts/setup-memory.sh proj
  [ "$status" -eq 0 ]
  [ "$(mode "$T/a/b/memory")" = 700 ]
  [ "$(mode "$T/a/b/memory/devops-notes.md")" = 600 ]
  [ "$(mode "$T/a/b/memory/MEMORY.md")" = 600 ]
}

@test "H1 setup-memory: reutilizar un directorio existente 0755 lo deja en 0700" {
  umask 022
  mkdir -m 755 "$T/mem"
  SAVIA_MEMORY_DIR="$T/mem" run bash scripts/setup-memory.sh proj
  [ "$status" -eq 0 ]
  [ "$(mode "$T/mem")" = 700 ]
  [ "$(mode "$T/mem/debugging.md")" = 600 ]
}

# ── H2 ──────────────────────────────────────────────────────────────────────
@test "H2 permisos: sin Bash(bash *), Bash(sh *) ni Bash(./scripts/*)" {
  mkdir -p "$T/scripts"
  sed -e "s#^ROOT=.*#ROOT=\"$T\"#" scripts/setup-opencode-permissions.sh > "$T/scripts/s.sh"
  run bash "$T/scripts/s.sh"
  [ "$status" -eq 0 ]
  f="$T/.claude/settings.local.json"
  [ -f "$f" ]
  run python3 -c 'import json,sys
a=json.load(open(sys.argv[1]))["permissions"]["allow"]
bad=[p for p in a if p in ("Bash(bash *)","Bash(sh *)","Bash(./scripts/*)")]
sys.exit(1 if bad else 0)' "$f"
  [ "$status" -eq 0 ]
}

@test "H2 permisos (r1): ningún lanzador genérico ni comodín tras && / || en la lista allow" {
  mkdir -p "$T/scripts"
  sed -e "s#^ROOT=.*#ROOT=\"$T\"#" scripts/setup-opencode-permissions.sh > "$T/scripts/s.sh"
  run bash "$T/scripts/s.sh"
  [ "$status" -eq 0 ]
  run python3 -c 'import json,re,sys
a=json.load(open(sys.argv[1]))["permissions"]["allow"]
L={"env","xargs","timeout","python","python3","node","npx","find","awk","sed","source",".","eval","exec"}
bad=[]
for p in a:
    m=re.match(r"Bash\((.*)\)$",p)
    if not m: continue
    c=m.group(1)
    if c.split(" ")[0] in L or re.search(r"(&&|\|\|) \*$",c): bad.append(p)
print(bad)
sys.exit(1 if bad else 0)' "$T/.claude/settings.local.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

# ── H3 ──────────────────────────────────────────────────────────────────────
@test "H3 permisos --force: si cp falla aborta y no sobrescribe la configuración" {
  mkdir -p "$T/scripts" "$T/.claude" "$T/bin"
  sed -e "s#^ROOT=.*#ROOT=\"$T\"#" scripts/setup-opencode-permissions.sh > "$T/scripts/s.sh"
  printf '{"custom":true}\n' > "$T/.claude/settings.local.json"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/cp"; chmod +x "$T/bin/cp"
  PATH="$T/bin:$PATH" run bash "$T/scripts/s.sh" --force
  [ "$status" -ne 0 ]
  grep -q '"custom":true' "$T/.claude/settings.local.json"
}

# ── H4 ──────────────────────────────────────────────────────────────────────
@test "H4 merge-drivers: .git/config inválido => código distinto de 0 y sin mensaje de éxito" {
  git init -q "$T/r"
  cp .gitattributes "$T/r/.gitattributes"
  printf '[broken\n' > "$T/r/.git/config"
  cd "$T/r"
  run bash "$REPO/scripts/setup-merge-drivers.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"drivers configured"* ]]
}

@test "H4 merge-drivers: repo sano sigue configurando merge.ours.driver=true" {
  git init -q "$T/r"
  cp .gitattributes "$T/r/.gitattributes"
  cd "$T/r"
  run bash "$REPO/scripts/setup-merge-drivers.sh"
  [ "$status" -eq 0 ]
  [ "$(git config merge.ours.driver)" = true ]
}

# ── H5 ──────────────────────────────────────────────────────────────────────
@test "H5 setup-savia-remote: con umask 000 el sshd conf queda 0644 y el wrapper 0700" {
  mkdir -p "$T/bin" "$T/etc" "$T/home/savia"
  for c in useradd chown systemctl; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; chmod +x "$T/bin/$c"; done
  printf '#!/bin/sh\nif [ "$1" = "-u" ]; then echo 0; else exit 0; fi\n' > "$T/bin/id"; chmod +x "$T/bin/id"
  sed -e "s#/etc/ssh/sshd_config.d/99-savia.conf#$T/etc/99-savia.conf#" \
      -e "s#^SAVIA_HOME=.*#SAVIA_HOME=\"$T/home/savia\"#" scripts/setup-savia-remote.sh > "$T/s.sh"
  umask 000
  PATH="$T/bin:$PATH" run bash "$T/s.sh"
  [ "$status" -eq 0 ]
  [ "$(mode "$T/etc/99-savia.conf")" = 644 ]
  [ "$(mode "$T/home/savia/.savia/allowed-cmds.sh")" = 700 ]
  [ "$(mode "$T/home/savia/.savia")" = 700 ]
}
