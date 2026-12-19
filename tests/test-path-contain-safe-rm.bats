#!/usr/bin/env bats
# tests/test-path-contain-safe-rm.bats — rediseño del lint de contención (PR 1795).
# 1) safe_rm_rf ROOT RUTA (scripts/lib/path-contain.sh): comprueba la contención al
#    ejecutarse y solo borra si RUTA queda estrictamente dentro de ROOT. En todo caso
#    negativo no borra nada y devuelve rc != 0.
# 2) scripts/path-contain-lint.sh: regla sintáctica única — un borrado recursivo cuyo
#    argumento lleva una expansión ($x, ${x}, $(…), comillas inversas) fuera de safe_rm_rf
#    es hallazgo; los literales fijos y safe_rm_rf no.

REPO="${BATS_TEST_DIRNAME}/.."
LIB="${REPO}/scripts/lib/path-contain.sh"
LINT="${REPO}/scripts/path-contain-lint.sh"

setup() {
  W="$(mktemp -d)"
  ROOT="${W}/r/ws"
  mkdir -p "$ROOT" "${W}/r/ws-evil" "${W}/fuera"
  : > "${W}/fuera/dato"
  : > "${W}/r/ws-evil/dato"
  : > "${ROOT}/centinela"
  # shellcheck source=/dev/null
  source "$LIB"
}

teardown() {
  [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"
}

# Nada fuera de lo contenido ha cambiado.
_intacto() {
  [[ -e "${W}/fuera/dato" && -e "${W}/r/ws-evil/dato" && -e "${ROOT}/centinela" && -d "$ROOT" ]]
}

# ── safe_rm_rf: positivos ────────────────────────────────────────────────────

@test "safe_rm_rf borra una ruta contenida y deja ROOT" {
  mkdir -p "${ROOT}/a/b"
  : > "${ROOT}/a/b/f"
  run safe_rm_rf "$ROOT" "${ROOT}/a"
  [[ "$status" -eq 0 ]]
  [[ ! -e "${ROOT}/a" ]]
  _intacto
}

@test "safe_rm_rf: una ruta contenida que no existe es un no-op con rc 0" {
  run safe_rm_rf "$ROOT" "${ROOT}/no/existe"
  [[ "$status" -eq 0 ]]
  _intacto
}

@test "safe_rm_rf acepta una ruta relativa que resuelve dentro de ROOT" {
  mkdir -p "${ROOT}/rel"
  cd "$ROOT"
  run safe_rm_rf "$ROOT" "rel"
  [[ "$status" -eq 0 ]]
  [[ ! -e "${ROOT}/rel" ]]
  _intacto
}

@test "safe_rm_rf rechaza un enlace simbólico intermedio aunque quede dentro de ROOT" {
  mkdir -p "${ROOT}/real/x"
  ln -s "${ROOT}/real" "${ROOT}/alias"
  run safe_rm_rf "$ROOT" "${ROOT}/alias/x"
  [[ "$status" -ne 0 ]]
  [[ -d "${ROOT}/real/x" && -L "${ROOT}/alias" ]]
  _intacto
}

@test "safe_rm_rf rechaza un enlace como último componente (no lo sigue ni lo borra)" {
  mkdir -p "${ROOT}/real"
  ln -s "${ROOT}/real" "${ROOT}/alias"
  ln -s "${W}/fuera" "${ROOT}/escape"
  run safe_rm_rf "$ROOT" "${ROOT}/alias"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${ROOT}/escape"
  [[ "$status" -ne 0 ]]
  [[ -L "${ROOT}/alias" && -L "${ROOT}/escape" && -d "${ROOT}/real" ]]
  _intacto
}

@test "safe_rm_rf no expande comodines ni toma guiones iniciales por opciones" {
  mkdir -p "${ROOT}/*" "${ROOT}/keep"
  run safe_rm_rf "$ROOT" "${ROOT}/*"
  [[ "$status" -eq 0 ]]
  [[ ! -e "${ROOT}/*" && -d "${ROOT}/keep" ]]
  mkdir -p "${ROOT}/-rf"
  run safe_rm_rf "$ROOT" "${ROOT}/-rf"
  [[ "$status" -eq 0 ]]
  [[ ! -e "${ROOT}/-rf" && -d "${ROOT}/keep" ]]
}

# ── safe_rm_rf: negativos (nada se borra, rc != 0) ───────────────────────────

@test "safe_rm_rf rechaza una ruta fuera de ROOT" {
  run safe_rm_rf "$ROOT" "${W}/fuera"
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf rechaza un prefijo engañoso (ws frente a ws-evil)" {
  run safe_rm_rf "$ROOT" "${W}/r/ws-evil"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${W}/r/ws-evil/dato"
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf rechaza .. aunque el resultado quede dentro de ROOT" {
  mkdir -p "${ROOT}/a" "${ROOT}/b"
  run safe_rm_rf "$ROOT" "${ROOT}/a/../../fuera"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${ROOT}/a/../b"
  [[ "$status" -ne 0 ]]
  [[ -d "${ROOT}/b" ]]
  run safe_rm_rf "$ROOT" "${ROOT}/.."
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "${ROOT}/a/.." "${ROOT}/b"
  [[ "$status" -ne 0 ]]
  [[ -d "${ROOT}/b" ]]
  _intacto
}

@test "safe_rm_rf no sigue un enlace que sale de ROOT: lo de detrás no se toca" {
  ln -s "${W}/fuera" "${ROOT}/escape"
  run safe_rm_rf "$ROOT" "${ROOT}/escape/dato"
  [[ "$status" -ne 0 ]]
  [[ -L "${ROOT}/escape" ]]
  _intacto
}

@test "safe_rm_rf rechaza ruta vacía, raíz vacía y número de argumentos distinto de 2" {
  run safe_rm_rf "$ROOT" ""
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "" "${ROOT}/centinela"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${ROOT}/centinela" "${W}/fuera"
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf rechaza la propia raíz, con barra final o con punto" {
  run safe_rm_rf "$ROOT" "$ROOT"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${ROOT}/"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "$ROOT" "${ROOT}/."
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf rechaza una raíz inexistente o que no es un directorio" {
  run safe_rm_rf "${W}/no-existe" "${W}/no-existe/x"
  [[ "$status" -ne 0 ]]
  run safe_rm_rf "${ROOT}/centinela" "${ROOT}/centinela/x"
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf rechaza la raíz / como contención" {
  run safe_rm_rf "/" "${W}/fuera/dato"
  [[ "$status" -ne 0 ]]
  _intacto
}

@test "safe_rm_rf falla cerrado si python3 no está disponible" {
  mkdir -p "${W}/bin" "${ROOT}/a"
  run env PATH="${W}/bin" /bin/bash -c 'source "$1"; safe_rm_rf "$2" "$2/a"' _ "$LIB" "$ROOT"
  [[ "$status" -ne 0 ]]
  [[ -d "${ROOT}/a" ]]
}

@test "safe_rm_rf falla cerrado si python3 falla" {
  mkdir -p "${W}/bin" "${ROOT}/a"
  printf '#!/bin/sh\nexit 3\n' > "${W}/bin/python3"
  chmod +x "${W}/bin/python3"
  run env PATH="${W}/bin:/usr/bin:/bin" bash -c 'source "$1"; safe_rm_rf "$2" "$2/a"' _ "$LIB" "$ROOT"
  [[ "$status" -ne 0 ]]
  [[ -d "${ROOT}/a" ]]
}

# ── TOCTOU: el diseño por descriptores ───────────────────────────────────────

# Carga safe_rmtree.py como módulo y ejecuta CUERPO con `m` (módulo) y argumentos ROOT, FUERA.
_py() {
  python3 -I -c '
import importlib.util, os, sys
sp = importlib.util.spec_from_file_location("m", sys.argv[1]); m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
root, fuera = sys.argv[2], sys.argv[3]
'"$1" "${REPO}/scripts/lib/safe_rmtree.py" "$ROOT" "${W}/fuera"
}

@test "TOCTOU: un antecesor sustituido por un enlace justo antes de abrirlo no saca el borrado" {
  mkdir -p "${ROOT}/a/b" "${W}/fuera/b"
  : > "${W}/fuera/b/dato"
  run _py '
def hook(i, name):
    if name == "b":
        os.rename(root + "/a", root + "/a.old")
        os.symlink(fuera, root + "/a")
try:
    m.safe_remove(root, root + "/a/b/c", _before_open=hook)
except m.Rejected:
    pass
'
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ -e "${W}/fuera/b/dato" ]]
  _intacto
}

@test "TOCTOU: el último componente cambiado por un enlace se rechaza, sin seguirlo" {
  mkdir -p "${ROOT}/a/b"
  : > "${W}/fuera/dato2"
  run _py '
def hook(i, name):
    if name == "b":
        os.rename(root + "/a/b", root + "/a/b.old")
        os.symlink(fuera, root + "/a/b")
try:
    m.safe_remove(root, root + "/a/b", _before_open=hook)
    sys.exit(9)
except m.Rejected:
    pass
'
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ -e "${W}/fuera/dato2" && -e "${W}/fuera/dato" ]]
  _intacto
}

@test "TOCTOU: un enlace intermedio ya presente se rechaza y no se borra nada fuera" {
  mkdir -p "${W}/fuera/b"
  : > "${W}/fuera/b/dato"
  ln -s "${W}/fuera" "${ROOT}/a"
  run safe_rm_rf "$ROOT" "${ROOT}/a/b"
  [[ "$status" -ne 0 ]]
  [[ -e "${W}/fuera/b/dato" ]]
  _intacto
}

@test "safe_rmtree falla cerrado si la plataforma no garantiza rmtree sin ataques de enlace" {
  run _py '
import shutil
shutil.rmtree.avoids_symlink_attacks = False
try:
    m.safe_remove(root, root + "/centinela")
    sys.exit(9)
except m.Rejected:
    pass
'
  [[ "$status" -eq 0 ]]
  _intacto
}

# ── lint: la regla sintáctica ────────────────────────────────────────────────

_fixture() {
  mkdir -p "${W}/repo/scripts/lib"
  : > "${W}/repo/scripts/path-contain.baseline"
}

# _hallazgo ORDEN [VAR]: el fichero con esa orden es hallazgo (y nombra VAR si se da).
_hallazgo() {
  _fixture
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"* ]]
  [[ -z "${2:-}" || "$output" == *"$2"* ]]
}

# _limpio ORDEN: el fichero con esa orden no es hallazgo.
_limpio() {
  _fixture
  printf '#!/bin/bash\n%b\n' "$1" > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "lint: borrado recursivo de variable fuera de safe_rm_rf es hallazgo" {
  _hallazgo 'rm -rf "$dir"' dir
}

@test "lint: safe_rm_rf con variable es limpio" {
  _limpio 'safe_rm_rf "$ROOT" "$dir"'
}

@test "lint: safe_rm_rf dentro de trap, función, && y if es limpio" {
  _limpio 'trap '"'"'safe_rm_rf "$R" "$d"'"'"' EXIT\nf() { safe_rm_rf "$R" "$1"; }\n[ -n "$x" ] && safe_rm_rf "$R" "$x"\nif safe_rm_rf "$R" "$y"; then :; fi'
}

@test "lint: formas de expansión: \$x, \${x}, \$(…), comillas inversas, \$1, \$@, \${x:-y}" {
  _hallazgo 'rm -rf $dir' dir
  _hallazgo 'rm -rf "${dir}/sub"' dir
  _hallazgo 'rm -rf "$(mktemp -d)"'
  _hallazgo 'rm -rf $(dirname "$f")'
  _hallazgo 'rm -rf `mktemp -d`'
  _hallazgo 'rm -rf "$1"'
  _hallazgo 'rm -rf "$@"'
  _hallazgo 'rm -rf "${dir:-/tmp/x}"' dir
  _hallazgo 'rm -rf "${arr[@]}"' arr
  _hallazgo 'rm -rf /tmp/fijo/"$dir"' dir
}

@test "lint: formas del borrado: -fr, -r, -R, --recursive, -rfv, -vrf, -f -r, --" {
  _hallazgo 'rm -fr "$d"' d
  _hallazgo 'rm -r "$d"' d
  _hallazgo 'rm -R "$d"' d
  _hallazgo 'rm --recursive "$d"' d
  _hallazgo 'rm -rfv "$d"' d
  _hallazgo 'rm -vrf "$d"' d
  _hallazgo 'rm -f -r "$d"' d
  _hallazgo 'rm -rf -- "$d"' d
  _hallazgo 'rm "$d" -rf' d
}

@test "lint: formas de la orden: \\rm, /bin/rm, sudo, envoltorio, xargs, -exec, trap, then, ||, ;" {
  _hallazgo '\\rm -rf "$d"' d
  _hallazgo '/bin/rm -rf "$d"' d
  _hallazgo 'sudo rm -rf "$d"' d
  _hallazgo 'run rm -rf "$d"' d
  _hallazgo 'echo "$d" | xargs rm -rf "$e"' e
  _hallazgo 'find . -exec rm -rf "$d" {} +' d
  _hallazgo "trap 'rm -rf \"\$d\"' EXIT" d
  _hallazgo 'if [ -d "$d" ]; then rm -rf "$d"; fi' d
  _hallazgo 'true || rm -rf "$d"' d
  _hallazgo 'cd /tmp; rm -rf "$d"' d
  _hallazgo 'bash -c "rm -rf \\"$d\\""' d
}

@test "lint: continuación con barra y rm dentro de un heredoc sin entrecomillar son hallazgo" {
  _hallazgo 'rm -rf \\\n  "$d"' d
  _hallazgo 'cat > /tmp/s.sh <<EOF\nrm -rf "$d"\nEOF' d
}

@test "lint: dentro de funciones, bucles y subshells sigue siendo hallazgo" {
  _hallazgo 'f() {\n  rm -rf "$1"\n}' 1
  _hallazgo 'for d in a b; do\n  rm -rf "$d"\ndone' d
  _hallazgo '( rm -rf "$d" )' d
}

@test "lint: los borrados con rutas literales y fijas no son hallazgo" {
  _limpio 'rm -rf /tmp/fijo\nrm -rf build dist\nrm -rf ./out/*\nrm -rf "/var/tmp/cache"\nrm -rf -- node_modules'
}

@test "lint: un borrado no recursivo con variable no es hallazgo" {
  _limpio 'rm -f "$f"\nrm "$f"\nrm -- "$f"\nrm -fv "$f" "$g"'
}

@test "lint: git rm, echo/printf del texto, comillas simples, comentarios y escapes no son hallazgo" {
  _limpio 'git rm -r "$d"\ngit rm -rf --cached "$d"'
  _limpio 'echo "rm -rf $d"\nprintf "%s\\n" "x"\necho -e "  quita con: rm -rf $d"'
  _limpio "rm -rf '\$d'"
  _limpio '# rm -rf "$d"\ntrue # rm -rf "$d"'
  _limpio 'rm -rf \\$d'
}

@test "lint: el nombre del hallazgo es la primera expansión; cada orden cuenta" {
  _hallazgo 'rm -rf "$uno/$dos"\nrm -rf "$tres"' uno
  [[ "$output" == *"tres"* ]]
  [[ "$output" != *"dos"* ]]
}

@test "lint: solo el cuerpo de safe_rm_rf en scripts/lib/path-contain.sh queda exento" {
  _fixture
  cp "$LIB" "${W}/repo/scripts/lib/path-contain.sh"
  run bash "$LINT" --root "${W}/repo"
  echo "$output"
  [[ "$status" -eq 0 ]]
  # La misma librería con un borrado fuera de safe_rm_rf: hallazgo.
  printf 'otra() {\n  rm -rf "$1"\n}\n' >> "${W}/repo/scripts/lib/path-contain.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/lib/path-contain.sh"* ]]
}

@test "lint: una safe_rm_rf definida en otro fichero no queda exenta" {
  _fixture
  printf '#!/bin/bash\nsafe_rm_rf() {\n  rm -rf -- "$2"\n}\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/a.sh"* ]]
}

@test "lint: solo mira shell; un borrado en un .py o .ts no es hallazgo" {
  _fixture
  printf '# rm -rf "$x"\nsubprocess.run("rm -rf $x", shell=True)\n' > "${W}/repo/scripts/a.py"
  printf '// `rm -rf $x`\n' > "${W}/repo/scripts/a.ts"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
}

@test "lint: un fichero sin extensión con shebang de bash sí se mira" {
  _fixture
  printf '#!/usr/bin/env bash\nrm -rf "$d"\n' > "${W}/repo/scripts/herramienta"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"scripts/herramienta"* ]]
}

# ── lint: lista base y repo ──────────────────────────────────────────────────

@test "lint: un hallazgo en la lista base pasa; uno nuevo no; una entrada obsoleta avisa" {
  _fixture
  printf '#!/bin/bash\nrm -rf "$d"\n' > "${W}/repo/scripts/a.sh"
  printf 'scripts/a.sh\td\nscripts/gone.sh\tx\n' > "${W}/repo/scripts/path-contain.baseline"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"AVISO"*"scripts/gone.sh"* ]]
  printf '#!/bin/bash\nrm -rf "$d"\nrm -rf "$otro"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"otro"* ]]
}

@test "lint: los scripts que borraban temporales con require_contained usan safe_rm_rf y no figuran como hallazgo" {
  local f
  for f in ci-preflight-clean ci-selector-propias-mutantes gates-basura-sweep pr-plan-gates \
           resolve-pr-conflicts savia-branch standards-compliance-gate; do
    grep -q 'safe_rm_rf' "${REPO}/scripts/${f}.sh" || { echo "sin safe_rm_rf: $f"; return 1; }
  done
  run bash "$LINT" --root "$REPO" --print-current
  [[ "$status" -eq 0 ]]
  # Los pares (fichero, variable) que antes se daban por contenidos: ya no existen. Los
  # pares antiguos de la lista base de esos ficheros (wt, wtdir, lock) siguen donde estaban.
  local par
  for par in ci-preflight-clean:tree ci-selector-propias-mutantes:W gates-basura-sweep:ISO \
             pr-plan-gates:tmpd resolve-pr-conflicts:tmpd standards-compliance-gate:tmp \
             savia-branch:'$2'; do
    [[ "$output" != *"scripts/${par%%:*}.sh"$'\t'"${par#*:}"* ]] || { echo "hallazgo: $par"; return 1; }
  done
}

@test "lint: la lista base real no crece respecto a origin/main" {
  git -C "$REPO" rev-parse --verify --quiet origin/main >/dev/null || skip "sin origin/main"
  run bash "$LINT" --root "$REPO" --base-ref origin/main
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# ── lint: banderas recursivas entrecomilladas (revisión Codex PR 1797, P2) ───

@test "lint: banderas recursivas entrecomilladas o separadas cuentan como recursivas" {
  _hallazgo "rm '-rf' \"\$d\"" d
  _hallazgo "rm \"-r\" -f \"\$d\"" d
  _hallazgo "rm -fr \"\$d\"" d
  _hallazgo "rm --recursive \"\$d\"" d
  _hallazgo "rm -R \"\$d\"" d
  _hallazgo "rm \"--recursive\" \"\$d\"" d
  _hallazgo "rm '-f''r' \"\$d\"" d
}

@test "lint: una línea que no se puede tokenizar es hallazgo (falla cerrado)" {
  _hallazgo "rm -rf 'abierta \$d" "sin-tokenizar"
}

@test "lint: rm no recursivo con comillas sigue limpio" {
  _limpio "rm '-f' \"\$d\""
  _limpio "rm \"-v\" -f -- \"\$d\""
}
