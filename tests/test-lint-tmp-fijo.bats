#!/usr/bin/env bats
# nightly: serial (recorre el repo real; otra suite que crea o borra ficheros a la vez lo da por ilegible y sale 2)
# Ref: barrido de seguridad de rutas, punto 4 (carrera de CHANGELOG sobre /tmp/_cl_*,
# arreglada en #1704) y «Pendiente»: ~120 rutas fijas en /tmp dentro de scripts/.
# Contrato de scripts/lint-tmp-fijo.sh: un positivo por forma de escritura, negativos
# con mktemp, $(mktemp -d)/x, comentarios y mensajes; el repo real contra la lista
# base da 0, el conteo de ficheros analizados es > 0 y un fichero ilegible da 2.
# LINT se puede sobrescribir para demostrar que los tests fallan sin el lint.

LINT="${LINT:-scripts/lint-tmp-fijo.sh}"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d)"
  mkdir -p "$R/scripts" "$R/.claude/hooks" "$R/projects/demo/scripts"
  # un fichero limpio para que el fixture nunca tenga 0 ficheros
  printf '#!/usr/bin/env bash\necho hola\n' > "$R/scripts/limpio.sh"
}
teardown() { chmod -R u+rwx "$R" 2>/dev/null || true; rm -rf "$R"; }

mk() { mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" > "$R/$1"; }
lint() { run bash "$REPO/$LINT" --root "$R" --no-baseline "$@"; }

# ------------------------------------------------------------ positivos por forma
@test "redireccion > a /tmp fijo sale 1 con fichero:linea:texto" {
  mk scripts/a.sh $'#!/usr/bin/env bash\necho x > /tmp/savia-fijo.log'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:echo x > /tmp/savia-fijo.log"* ]]
}
@test "redireccion >> y 2> pegadas al literal salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ngit rebase main >>/tmp/out.log\ncmd 2>/tmp/err.log'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"scripts/a.sh:3:"* ]]
}
@test "con \$\$ (predecible) tambien sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\necho "$rc" > /tmp/poc-rc.$$'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
}
@test "tee y tee -a a /tmp fijo salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nfoo | tee /tmp/t1.txt\nfoo | tee -a "/tmp/t2.txt" >/dev/null'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"scripts/a.sh:3:"* ]]
}
@test "mkdir -p de /tmp fijo sale 1" {
  mk .claude/hooks/h.sh $'#!/usr/bin/env bash\nmkdir -p /tmp/savia-estado'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/h.sh:2:mkdir -p /tmp/savia-estado"* ]]
}
@test "cp y mv con destino /tmp fijo salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncp CHANGELOG.md /tmp/_cl_base.md\nmv nuevo "/tmp/_cl_new.md"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"scripts/a.sh:3:"* ]]
}
@test "orden ejecutada entre comillas (run \"... >/tmp/x\") sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nrun "nohup ollama serve >/tmp/ollama.log 2>&1 &"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
}
@test "open(..., 'w') en python incrustado sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 - <<\'PY\'\nwith open("/tmp/salida.json", "w") as f:\n    f.write("x")\nPY'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:"* ]]
}
@test "fichero .py con open('/tmp/x', 'a') sale 1; con 'r' no" {
  mk scripts/t.py $'#!/usr/bin/env python3\nopen(\'/tmp/lee.txt\').read()\nopen(\'/tmp/escribe.txt\', \'a\').write("x")'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/t.py:3:"* ]]
  [[ "$output" != *"scripts/t.py:2:"* ]]
}
@test "variable asignada a /tmp fijo y luego escrita marca la asignacion" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nSTATE="/tmp/savia-watchdog"\nmkdir -p "$STATE"\necho ok >> "$STATE/w.log"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:STATE=\"/tmp/savia-watchdog\""* ]]
}
@test "variable derivada (LOG=\$DIR/x) y local con valor por defecto se siguen" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nf() {\n  local dir="${X_DIR:-/tmp/savia-cache}"\n  local log="$dir/a.log"\n  date > "$log"\n}'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:"* ]]
}
@test "\${TMPDIR:-/tmp}/nombre fijo escrito sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nC="${TMPDIR:-/tmp}/ado-cache-${USER}"\nmkdir -p "$C"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
}
@test "dd of=, sort -o, destino de rsync y git worktree add a /tmp fijo salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ndd if=a of=/tmp/dd.bin bs=1M\nsort -o /tmp/sorted.txt in\nsort --output=/tmp/s2.txt in\nrsync -a src/ /tmp/rs/\ngit worktree add /tmp/wt main\ngit worktree add -b x /tmp/wt2'
  lint
  [ "$status" -eq 1 ]
  for n in 2 3 4 5 6 7; do [[ "$output" == *"scripts/a.sh:$n:"* ]]; done
}
@test "dd if=, rsync con origen en /tmp y git worktree remove no salen" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ndd if=/tmp/entrada.bin of=salida.bin\nrsync -a /tmp/origen/ destino/\ngit worktree remove /tmp/wt\nsort /tmp/lee.txt'
  lint
  [ "$status" -eq 0 ]
}
@test "variable python a /tmp fijo con .mkdir sale 1" {
  mk scripts/t.py $'from pathlib import Path\nD = Path(os.environ.get("X", "/tmp/savia-spec-cache"))\nD.mkdir(parents=True)'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/t.py:2:"* ]]
}

# ------------------------------------------------------------ negativos
@test "mktemp, mktemp -d y plantillas XXXXXX no salen" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nT=$(mktemp)\nD=$(mktemp -d)\nP=$(mktemp /tmp/digest-XXXXXX.md)\nQ="$(mktemp -d "${TMPDIR:-/tmp}/g13.XXXXXX")"\necho x > "$T"\nmkdir -p "$D/sub"\necho y > "$P"\necho z > "$Q/f"'
  lint
  [ "$status" -eq 0 ]
}
@test "\$(mktemp -d)/x como destino no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nOUT="$(mktemp -d)/x"\necho x > "$OUT"\necho y > "$(mktemp -d)/y"'
  lint
  [ "$status" -eq 0 ]
}
@test "/tmp en comentarios y en mensajes no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\n# Uso: foo.sh > /tmp/blocklist.txt\necho "  Logs: cat /tmp/w.log > /tmp/copia.log"\nprintf \'ver > /tmp/x.log\\n\'\nfoo # luego > /tmp/y.log'
  lint
  [ "$status" -eq 0 ]
}
@test "lectura de /tmp fijo y cp con origen en /tmp no salen" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncat /tmp/entrada.json\ngrep x /tmp/a.md | head -1\ncp /tmp/origen.md CHANGELOG.md'
  lint
  [ "$status" -eq 0 ]
}
@test "variable a /tmp fijo que nunca se escribe no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nIN="/tmp/sprint-items.json"\ncat "$IN"'
  lint
  [ "$status" -eq 0 ]
}
@test "texto de ayuda dentro de cat <<EOF no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncat <<EOF\nUso: foo --log x > /tmp/salida.log\nEOF'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ alcance
@test "solo scripts/, .claude/hooks/ y projects/*/scripts; ANALIZADOS al final" {
  mk projects/demo/scripts/vaults $'#!/usr/bin/env bash\necho x > /tmp/v.log'
  mk docs/ejemplo.sh $'#!/usr/bin/env bash\necho x > /tmp/d.log'
  mk tests/t.sh $'#!/usr/bin/env bash\necho x > /tmp/t.log'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/vaults:2:"* ]]
  [[ "$output" != *"docs/ejemplo.sh"* ]]
  [[ "$output" != *"tests/t.sh"* ]]
  [[ "$(printf '%s\n' "$output" | tail -1)" == "ANALIZADOS: 2 ficheros" ]]
}

# ------------------------------------------------------------ lista base
@test "lista base: conocido no falla, nuevo si; entrada obsoleta tambien falla" {
  mk scripts/a.sh $'#!/usr/bin/env bash\necho a > /tmp/conocido.log\necho b > /tmp/nuevo.log'
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\nscripts/borrado.sh\techo c > /tmp/viejo.log\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:echo b > /tmp/nuevo.log"* ]]
  [[ "$output" != *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"OBSOLETA"*"scripts/borrado.sh"* ]]
}
@test "lista base: casa por texto normalizado aunque cambien linea y espacios" {
  mk scripts/a.sh $'#!/usr/bin/env bash\n\n\n   echo   a >   /tmp/conocido.log'
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
}
@test "lista base real contra repo vacio: todas obsoletas, sale 1, una por entrada" {
  # Genérico: no depende de qué entradas haya.
  run bash "$REPO/$LINT" --root "$R" --baseline "$REPO/scripts/lint-tmp-fijo.baseline"
  [ "$status" -eq 1 ]
  entries="$(grep -vc -e '^#' -e '^$' "$REPO/scripts/lint-tmp-fijo.baseline")"
  [ "$entries" -gt 0 ]
  [ "$(grep -c '^OBSOLETA: ' <<<"$output")" -eq "$entries" ]
  while IFS=$'\t' read -r f _; do
    [[ "$output" == *"OBSOLETA"*"$f"* ]]
  done < <(grep -v -e '^#' -e '^$' "$REPO/scripts/lint-tmp-fijo.baseline")
}
@test "entrada obsoleta: falla con la entrada, el motivo y la regla de solo recortar" {
  mk scripts/a.sh $'#!/usr/bin/env bash\necho a > /tmp/conocido.log'
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\nscripts/a.sh\techo z > /tmp/muerta.log\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *"OBSOLETA: scripts/a.sh echo z > /tmp/muerta.log"* ]]
  [[ "$output" == *"borra"* && "$output" == *"solo se recorta"* ]]
  [[ "$output" == *"NUEVOS: 0"* ]]
}
@test "entrada obsoleta hace fallar la fila de validate-ci-local --fresh-only --quick" {
  mkdir -p "$R/scripts"
  cp "$REPO/scripts/lint-tmp-fijo.sh" "$R/scripts/"
  mk scripts/a.sh $'#!/usr/bin/env bash\necho a > /tmp/conocido.log'
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\nscripts/a.sh\techo z > /tmp/muerta.log\n' > "$R/scripts/lint-tmp-fijo.baseline"
  table="$(awk "/^FRESH_CHECKS_DEFAULT='/{f=1;sub(/^FRESH_CHECKS_DEFAULT='/,\"\")} f{print} f&&/'\$/{exit}" "$REPO/scripts/validate-ci-local.sh")"
  check="$(grep -F 'lint-tmp-fijo.sh' <<<"$table" | cut -d'|' -f2)"
  [ -n "$check" ]
  run bash -c "cd '$R' && $check"
  [ "$status" -eq 1 ]
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\n' > "$R/scripts/lint-tmp-fijo.baseline"
  run bash -c "cd '$R' && $check"
  [ "$status" -eq 0 ]
}
@test "lista base real: sin entradas obsoletas (cada una casa con un hallazgo actual)" {
  # Una entrada que ya no casa deja volver sin aviso la línea que arregló un PR.
  run bash "$REPO/$LINT" --root "$REPO" --baseline "$REPO/scripts/lint-tmp-fijo.baseline"
  [ "$status" -eq 0 ]
  [[ "$output" != *"OBSOLETA"* ]]
}
@test "lista base sin muertas: ninguna entrada obsoleta, sin OBSOLETA" {
  mk scripts/a.sh $'#!/usr/bin/env bash\necho a > /tmp/conocido.log'
  printf 'scripts/a.sh\techo a > /tmp/conocido.log\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
  [[ "$output" != *"OBSOLETA"* ]]
}
@test "fuera de git los hallazgos salen ordenados por fichero" {
  # orden de creación a, z, m: tmpfs lista al revés (m, z, a) y ext4 por hash
  mk scripts/a.sh $'#!/usr/bin/env bash\necho x > /tmp/a.log'
  mk scripts/z.sh $'#!/usr/bin/env bash\necho x > /tmp/z.log'
  mk scripts/m.sh $'#!/usr/bin/env bash\necho x > /tmp/m.log'
  lint
  [ "$status" -eq 1 ]
  got="$(grep -o '^scripts/[a-z]\.sh' <<<"$output" | tr '\n' ' ')"
  [ "$got" = "scripts/a.sh scripts/m.sh scripts/z.sh " ]
}
@test "un modulo plantado en el directorio actual no se importa (python3 -I)" {
  mkdir "$R/cwd"
  printf 'import sys\nsys.exit(97)\n' > "$R/cwd/subprocess.py"
  printf 'import sys\nsys.exit(97)\n' > "$R/cwd/re.py"
  mk scripts/a.sh $'#!/usr/bin/env bash\necho x > /tmp/a.log'
  cd "$R/cwd"
  run bash "$REPO/$LINT" --root "$R" --no-baseline
  cd "$REPO"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:"* ]]
}
@test "AC: copia de un script real con echo x > /tmp/savia-fijo.log sale 1" {
  mkdir -p "$R/scripts"
  cp "$REPO/scripts/pr-rebase.sh" "$R/scripts/pr-rebase.sh"
  echo 'echo x > /tmp/savia-fijo.log' >> "$R/scripts/pr-rebase.sh"
  run bash "$REPO/$LINT" --root "$R" --baseline "$REPO/scripts/lint-tmp-fijo.baseline"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/pr-rebase.sh:"*":echo x > /tmp/savia-fijo.log"* ]]
}

# ------------------------------------------------------------ falla cerrado
@test "fichero ilegible da 2" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  mk scripts/x.sh $'#!/usr/bin/env bash\necho x'
  chmod 000 "$R/scripts/x.sh"
  lint
  [ "$status" -eq 2 ]
}
@test "lista base ilegible o mal formada da 2" {
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/no-existe"
  [ "$status" -eq 2 ]
  printf 'solo-un-campo\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 2 ]
}
@test "sin ficheros que analizar da 2" {
  E="$(mktemp -d)"
  run bash "$REPO/$LINT" --root "$E" --no-baseline
  rmdir "$E"
  [ "$status" -eq 2 ]
}

# ------------------------------------------------------------ repo real
@test "repo real contra la lista base da 0 y analiza > 0 ficheros" {
  run bash "$REPO/$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
  n="$(printf '%s\n' "$output" | sed -n 's/^ANALIZADOS: \([0-9][0-9]*\) ficheros$/\1/p')"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
}
@test "repo real sin lista base encuentra > 0 rutas fijas (la lista base no esta vacia)" {
  run bash "$REPO/$LINT" --root "$REPO" --no-baseline
  [ "$status" -eq 1 ]
  hits="$(printf '%s\n' "$output" | grep -c '^[^ ]*:[0-9][0-9]*:')"
  [ "$hits" -gt 0 ]
  entries="$(grep -vc -e '^#' -e '^$' "$REPO/scripts/lint-tmp-fijo.baseline")"
  # cada hallazgo actual está congelado; al arreglar alguno (#1704) la lista solo puede sobrar
  [ "$entries" -ge "$hits" ]
}

# ------------------------------------------------------------ enlaces simbólicos (auditoría Codex 2026-12-11)
# El destino vive en $R/ext (fuera del alcance del lint); el teardown lo borra.
mkext() {
  mkdir -p "$R/ext"
  printf '#!/usr/bin/env bash\necho x > /tmp/unsafe-fixed-path\n' > "$R/ext/hidden.sh"
}
@test "enlace a directorio externo en scripts/ sale 2 (fail-closed, no se omite)" {
  mkext
  ln -s "$R/ext" "$R/scripts/linked"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "enlace a fichero en scripts/ sale 2" {
  mkext
  ln -s "$R/ext/hidden.sh" "$R/scripts/hidden.sh"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "enlace a directorio en .claude/hooks sale 2 sin git" {
  mkext
  ln -s "$R/ext" "$R/.claude/hooks/linked"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "enlace a directorio en scripts/ sale 2 dentro de un repo git" {
  mkext
  ln -s "$R/ext" "$R/scripts/linked"
  (cd "$R" && git init -q)
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}

# ------------------------------------------------------------ enlaces en ancestros del alcance (revisión r1)
# Un enlace cuya ruta es prefijo de una ruta del alcance (projects/<p>/scripts,
# projects/<p>, scripts, .claude, projects) debe salir 2 en modo git y sin git.
gitlint() { (cd "$R" && git init -q); lint; }
@test "git: enlace projects/<p>/scripts a directorio externo sale 2" {
  mkext
  rm -rf "$R/projects/demo/scripts"
  ln -s "$R/ext" "$R/projects/demo/scripts"
  gitlint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "git: enlace projects/<p> a directorio externo sale 2" {
  mkext
  rm -rf "$R/projects/demo"
  ln -s "$R/ext" "$R/projects/demo"
  gitlint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "git: enlace scripts entero a directorio externo sale 2" {
  mkext
  rm -rf "$R/scripts"
  ln -s "$R/ext" "$R/scripts"
  mk projects/demo/scripts/otro.sh $'#!/usr/bin/env bash\necho ok'
  gitlint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "git: enlace .claude a directorio con hooks/ sale 2" {
  mkext
  mkdir -p "$R/ext2/hooks"
  cp "$R/ext/hidden.sh" "$R/ext2/hooks/hidden.sh"
  rm -rf "$R/.claude"
  ln -s "$R/ext2" "$R/.claude"
  gitlint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "sin git: enlace projects (raiz) a directorio externo sale 2" {
  mkext
  rm -rf "$R/projects"
  ln -s "$R/ext" "$R/projects"
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "git: enlace projects (raiz) a directorio externo sale 2" {
  mkext
  rm -rf "$R/projects"
  ln -s "$R/ext" "$R/projects"
  gitlint
  [ "$status" -eq 2 ]
  [[ "$output" == *"enlace"* ]]
}
@test "git: enlace fuera del alcance (projects/<p>/docs) no rompe" {
  mkext
  ln -s "$R/ext" "$R/projects/demo/docs"
  gitlint
  [ "$status" -eq 0 ]
}
