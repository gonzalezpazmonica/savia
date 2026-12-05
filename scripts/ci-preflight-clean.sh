#!/usr/bin/env bash
# ci-preflight-clean.sh — reproduce en un árbol limpio las suites BATS que CI ejecutaría para este diff.
#
# Qué hace (G21 de pr-plan):
#   1. Calcula las suites afectadas con scripts/ci-select-bats.sh (la lógica de CI, sin duplicarla) y los pasos
#      de CI con suites explícitas (p. ej. la paridad de cúpulas) que el diff toca.
#   2. Crea un worktree temporal del commit candidato (HEAD; lo no commiteado no cuenta) y lo borra al final.
#   3. Ejecuta cada suite con el entorno del paso de CI que la ejecuta: lo lee de .github/workflows/ci.yml
#      (scripts/ci-preflight-clean.py), no está copiado aquí.
#   4. Un skip en una suite que CI exige (paso con SAVIA_REQUIRE_TS / *_STRICT) es un fallo.
#   5. Compara bats, node, bun y python locales con los que fija el workflow; si difieren, WARN.
#
# Si un rojo de CI NO se reproduce aquí con el mismo SHA, es de infraestructura: se reintenta solo el job
# afectado sobre el mismo SHA (`gh run rerun <id> --job <job-id>`), nunca el workflow entero. Si SÍ se
# reproduce, se corrige antes de volver a subir; no se reintenta.
#
# Salida: una sola línea PASS|WARN|FAIL (contrato de gate de pr-plan); el detalle va a $PREFLIGHT_LOG.
# Entorno: PREFLIGHT_WORKFLOW, PREFLIGHT_BASE (origin/main), PREFLIGHT_LOG, PREFLIGHT_SUITE_TIMEOUT (600).
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "WARN: fuera de un repo git"; exit 0; }
cd "$ROOT" || exit 0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/path-contain.sh
source "$SCRIPT_DIR/lib/path-contain.sh" || { echo "WARN: no se pudo cargar lib/path-contain.sh"; exit 0; }
WORKFLOW="${PREFLIGHT_WORKFLOW:-.github/workflows/ci.yml}"
BASE="${PREFLIGHT_BASE:-origin/main}"
LOG="${PREFLIGHT_LOG:-$ROOT/output/ci-preflight-clean.log}"
SUITE_TIMEOUT="${PREFLIGHT_SUITE_TIMEOUT:-600}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null
: > "$LOG"
note() { printf '%s\n' "$*" >> "$LOG"; }

command -v bats >/dev/null 2>&1 || { echo "WARN: bats no instalado; reproducción diferida a CI"; exit 0; }
[[ -f "$WORKFLOW" ]] || { echo "WARN: workflow $WORKFLOW no encontrado"; exit 0; }
git rev-parse --verify -q "$BASE" >/dev/null || { echo "WARN: base $BASE inalcanzable"; exit 0; }

changed=$(git diff --name-only "$(git merge-base HEAD "$BASE")" HEAD 2>/dev/null)
[[ -n "$changed" ]] || { echo "PASS: sin cambios que reproducir"; exit 0; }

# ── Árbol limpio del commit candidato ─────────────────────────────────────────
tree=$(mktemp -d "${PREFLIGHT_TMPDIR:-${TMPDIR:-/tmp}}/ci-preflight.XXXXXX") || { echo "WARN: sin directorio temporal"; exit 0; }
_pf_tmproot="${PREFLIGHT_TMPDIR:-${TMPDIR:-/tmp}}"
cleanup() { git -C "$ROOT" worktree remove --force "$tree" >/dev/null 2>&1; require_contained "$_pf_tmproot" "$tree" && rm -rf "$tree"; git -C "$ROOT" worktree prune >/dev/null 2>&1; }
trap cleanup EXIT
git worktree add --detach -q "$tree" HEAD >>"$LOG" 2>&1 || { echo "WARN: no se pudo crear el árbol limpio"; exit 0; }
[[ -n "$(git status --porcelain 2>/dev/null)" ]] && note "árbol sucio: se ejecuta el commit HEAD, no los cambios sin commitear"
# Dependencias de entorno (gitignoradas): las mismas que CI instala con npm ci.
[[ -d "$ROOT/scripts/node_modules" && ! -e "$tree/scripts/node_modules" ]] && ln -s "$ROOT/scripts/node_modules" "$tree/scripts/node_modules"
cd "$tree" || exit 0
# El workflow se lee del commit candidato (el árbol limpio), no del árbol de trabajo: el entorno y las
# versiones deben ser los del SHA que se reproduce.
wf="$WORKFLOW"; [[ "$WORKFLOW" != /* && -f "$tree/$WORKFLOW" ]] && wf="$tree/$WORKFLOW"
cfg=$(python3 -I "$SCRIPT_DIR/ci-preflight-clean.py" "$wf" 2>>"$LOG")
err=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1]).get("error",""))' "$cfg" 2>/dev/null)
[[ -z "$cfg" || -n "$err" ]] && { echo "WARN: no se pudo leer el workflow (${err:-sin salida})"; exit 0; }
jget() { python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); print(eval(sys.argv[2]))' "$cfg" "$1"; }
# Lista de KEY=VALUE como array (sin partir por espacios ni expandir comodines).
to_env_array() { local -n _out="$1"; _out=(); local l; while IFS= read -r l; do [[ -n "$l" ]] && _out+=("$l"); done <<< "$2"; }

# ── Versiones: locales frente a las que fija CI ──────────────────────────────
warns=()
cmp_ver() { # nombre fijada local [solo-mayor]
  local name="$1" want="$2" have="$3" major="${4:-}"
  [[ -z "$want" || "$want" == "None" ]] && return
  local w="$want" h="$have"
  [[ -n "$major" ]] && { w="${want%%.*}"; h="${have%%.*}"; }
  [[ "$h" == "$w" ]] || warns+=("$name local ${have:-ausente} ≠ CI $want")
}
v_bats=$(bats --version 2>/dev/null | awk '{print $2}')
v_node=$(node --version 2>/dev/null | sed 's/^v//')
v_bun=$(bun --version 2>/dev/null)
v_py=$(python3 -c 'import platform; print(platform.python_version())' 2>/dev/null)
cmp_ver bats "$(jget 'd["versions"]["bats"]')" "$v_bats"
cmp_ver node "$(jget 'd["versions"]["node"]')" "$v_node" major
cmp_ver bun "$(jget 'd["versions"]["bun"]')" "$v_bun"
py_want=$(jget 'd["versions"]["python"]')
[[ "$py_want" != "None" ]] && cmp_ver python "$py_want" "$v_py" major
note "versiones: bats=$v_bats node=$v_node bun=${v_bun:-ausente} python=$v_py"

# Mismo orden que CI (ci.yml): derivados primero, después el mapa de dependencias de los tests.
[[ -f scripts/derived.sh ]] && bash scripts/derived.sh ensure >>"$LOG" 2>&1
[[ -f scripts/ci-bats-deps.sh ]] && bash scripts/ci-bats-deps.sh --generate >>"$LOG" 2>&1

# ── Suites: selector de CI + pasos con suites explícitas que el diff toca ─────
declare -A suite_env_key suite_strict
suites=()
add_suite() { # ruta clave-entorno estricto
  [[ -n "${suite_env_key[$1]+x}" ]] && { [[ "$3" == 1 ]] && suite_strict[$1]=1; return; }
  suites+=("$1"); suite_env_key[$1]="$2"; suite_strict[$1]="$3"
}
mapfile -t step_names < <(jget '"\n".join(str(i) for i in range(len(d["steps"])))')
sel_env=$(jget '"\n".join(f"{k}={v}" for k,v in d["select_env"].items())')
to_env_array sel_env_arr "$sel_env"
selected=$(env "${sel_env_arr[@]}" bash scripts/ci-select-bats.sh --base "$BASE" 2>>"$LOG"); sel_rc=$?
full=0
if [[ $sel_rc -ne 0 || "$selected" == "FULL" ]]; then
  full=1; note "selector: FULL (suite completa; no se reproduce aquí)"
else
  # Solo documentación: se decide por la salida del selector, no por la extensión. El diff es «solo docs» si
  # todos sus ficheros son .md/docs/CHANGELOG.d y el selector no devuelve nada más que las core_tests.
  if ! grep -qvE '^(docs/|CHANGELOG\.d/|.*\.md$)' <<< "$changed"; then
    core=$(python3 -I -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1]))["core_tests"]))' tests/bats/.deps.json 2>/dev/null)
    extra=$(comm -23 <(tr ' ' '\n' <<< "$selected" | sed '/^$/d' | sort -u) <(tr ' ' '\n' <<< "$core" | sed '/^$/d' | sort -u))
    if [[ -z "$extra" ]]; then echo "PASS: diff solo de docs, sin BATS"; exit 0; fi
    note "diff de docs que el mapa de dependencias asocia a suites: se reproducen"
  fi
  for s in $selected; do add_suite "tests/bats/$s" "-1" 0; done
fi
for i in "${step_names[@]}"; do
  [[ -z "$i" ]] && continue
  strict=$(jget "1 if d['steps'][$i]['strict'] else 0")
  mapfile -t listed < <(jget "'\n'.join(d['steps'][$i]['suites'])")
  hit=0
  for f in "${listed[@]}"; do
    [[ -f "$f" ]] || continue
    if grep -qxF "$f" <<< "$changed"; then hit=1; break; fi
    # el diff toca algo que la suite nombra (p. ej. un hook probado por la paridad).
    # Límite conocido: solo detecta nombres escritos literalmente en la suite (basename de 6+ caracteres); una
    # dependencia transitiva no activa el paso estricto, y un basename genérico (ci.yml, README.md) puede dar un
    # falso positivo que solo cuesta tiempo.
    while IFS= read -r c; do
      b="${c##*/}"; [[ ${#b} -ge 6 ]] && grep -qF -- "$b" "$f" && { hit=1; break; }
    done <<< "$changed"
    [[ $hit == 1 ]] && break
  done
  [[ $hit == 1 ]] && for f in "${listed[@]}"; do [[ -f "$f" ]] && add_suite "$f" "$i" "$strict"; done
done

if [[ ${#suites[@]} -eq 0 ]]; then
  if [[ $full == 1 ]]; then echo "WARN: el selector pide FULL; la suite completa queda para CI"; else echo "PASS: ningún BATS afectado"; fi
  exit 0
fi

# ── Ejecución con el entorno del paso de CI ───────────────────────────────────
fails=(); skips=(); ran=0
for s in "${suites[@]}"; do
  [[ -f "$s" ]] || { note "falta $s en el árbol limpio"; fails+=("$s (no existe)"); continue; }
  key="${suite_env_key[$s]}"
  if [[ "$key" == "-1" ]]; then env_lines="$sel_env"; else env_lines=$(jget "'\n'.join(f'{k}={v}' for k,v in d['steps'][$key]['env'].items())"); fi
  to_env_array env_arr "$env_lines"
  out=$(env "${env_arr[@]}" timeout "$SUITE_TIMEOUT" bats --tap "$s" 2>&1); rc=$?
  ran=$((ran + 1))
  { echo "=== $s (rc=$rc)"; echo "$out"; } >> "$LOG"
  if [[ $rc -ne 0 ]]; then fails+=("$s"); continue; fi
  if grep -qE '^ok [0-9]+ .*# skip' <<< "$out"; then
    if [[ "${suite_strict[$s]}" == 1 ]]; then fails+=("$s (skip donde CI lo exige como fallo)"); else skips+=("$s"); fi
  fi
done

if [[ ${#fails[@]} -gt 0 ]]; then
  note "Si CI está rojo en este SHA y aquí no se reproduce: gh run rerun <id> --job <job-id>. Si se reproduce: corregir antes de subir."
  echo "FAIL: $(IFS=', '; echo "${fails[*]}") — log: $LOG"; exit 0
fi
msg="$ran suite(s) en árbol limpio"
[[ ${#skips[@]} -gt 0 ]] && warns+=("skip no exigido en ${#skips[@]} suite(s)")
[[ $full == 1 ]] && warns+=("selector FULL: suite completa en CI")
if [[ ${#warns[@]} -gt 0 ]]; then echo "WARN: $msg; $(IFS='; '; echo "${warns[*]}")"; else echo "PASS: $msg"; fi
