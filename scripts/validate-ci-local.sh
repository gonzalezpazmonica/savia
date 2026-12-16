#!/usr/bin/env bash
# ── validate-ci-local.sh — Parallel CI validation ────────────────────────
# Runs checks in parallel for speed (~5x faster on Windows).
# Usage: bash scripts/validate-ci-local.sh [--quick] [--clean-state] | --clean-state-only [--repo DIR]
# SE-407 S1: incluye la frescura de los artefactos generados (bloquea); --quick omite solo sam.py check.
# --fresh-only: solo la frescura de los artefactos generados (lo ejecuta la CI en ci.yml; combinable con --quick).
# SE-407 S2: --clean-state añade el estado limpio al cerrar (advisory: solo PASS/WARN).
set -uo pipefail

# Ningún test debe heredar GIT_DIR/GIT_WORK_TREE/... del agente: operarían sobre el repo real.
source "$(dirname "${BASH_SOURCE[0]}")/lib/mock-env.sh"; git_env_clean

QUICK_MODE=false; CLEAN_STATE=false; CLEAN_ONLY=false; FRESH_ONLY=false
CLEAN_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick) QUICK_MODE=true ;;
    --clean-state) CLEAN_STATE=true ;;
    --clean-state-only) CLEAN_ONLY=true ;;
    --fresh-only) FRESH_ONLY=true ;;
    --repo) CLEAN_REPO="${2:-}"; shift ;;
  esac
  shift
done

# ── SE-407 S2: estado limpio al cerrar (advisory, nunca bloquea) ──────────
# Tres dimensiones en líneas PASS/WARN: checkout principal sin cambios fuera de output/;
# worktrees agent/* retirables (sin cambios y con su contenido ya en main, también tras
# squash por patch-id); commits en main posteriores a la última actualización del traspaso
# privado (~/.savia/session-handoff.md o $SAVIA_HANDOFF_FILE; nunca dentro del repo).
clean_state_report() {
  local REPO="$1" MAIN_REF PRIMARY DIRTY RETIRABLE path branch base files merged pid HANDOFF LAST AFTER
  if ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
    echo "ERROR: $REPO no es un repositorio git" >&2
    return 2
  fi
  MAIN_REF=origin/main
  git -C "$REPO" rev-parse -q --verify "$MAIN_REF" >/dev/null || MAIN_REF=main

  # 1. Checkout principal: el primer worktree de la lista es el principal.
  PRIMARY=$(git -C "$REPO" worktree list --porcelain | awk '/^worktree /{print substr($0, 10); exit}')
  # Falla cerrado: si git status falla o el recuento no es numérico, nunca PASS.
  local STATUS_OUT
  if ! STATUS_OUT=$(git -C "$PRIMARY" status --porcelain --untracked-files=all 2>/dev/null); then
    echo "ERROR: git status falló en el checkout principal ($PRIMARY); no se puede afirmar que esté limpio" >&2
    return 2
  fi
  DIRTY=$(printf '%s\n' "$STATUS_OUT" | awk 'NF {p=substr($0, 4)} NF && p !~ /^output\// {n++} END {print n+0}')
  if [[ ! "$DIRTY" =~ ^[0-9]+$ ]]; then
    echo "ERROR: recuento de cambios no numérico ('$DIRTY') en $PRIMARY" >&2
    return 2
  fi
  if [[ "$DIRTY" -eq 0 ]]; then
    echo "PASS Checkout principal limpio"
  else
    echo "WARN Checkout principal: $DIRTY cambios fuera de output/ ($PRIMARY)"
  fi

  # 2. Worktrees agent/* retirables.
  RETIRABLE=0
  while IFS=$'\t' read -r path branch; do
    [[ "$branch" == agent/* ]] || continue
    [[ -z "$(git -C "$path" status --porcelain 2>/dev/null)" ]] || continue
    base=$(git -C "$REPO" merge-base "$MAIN_REF" "$branch" 2>/dev/null) || continue
    files=$(git -C "$REPO" diff --name-only "$base" "$branch")
    merged=false
    if [[ -z "$files" ]] || git -C "$REPO" diff --quiet "$MAIN_REF" "$branch" -- $files; then
      merged=true
    else
      # Squash merge seguido de otros cambios en los mismos ficheros: el diff completo de la
      # rama coincide (patch-id) con un commit de main posterior a la base (últimos 500).
      pid=$(git -C "$REPO" diff "$base" "$branch" | git patch-id --stable | cut -d' ' -f1)
      if [[ -n "$pid" ]] && git -C "$REPO" log -p -500 --format='commit %H' "$base..$MAIN_REF" \
          | git patch-id --stable | cut -d' ' -f1 | grep -qx "$pid"; then
        merged=true
      fi
    fi
    if $merged; then
      echo "WARN Worktree retirable: $branch ($path): su contenido ya está en main y no tiene cambios"
      RETIRABLE=$((RETIRABLE + 1))
    fi
  done < <(git -C "$REPO" worktree list --porcelain | awk '
    /^worktree /{p=substr($0, 10)} /^branch refs\/heads\//{b=substr($0, 19); print p "\t" b}')
  [[ "$RETIRABLE" -eq 0 ]] && echo "PASS Worktrees agent/*: ninguno retirable"

  # 3. Traspaso de sesión: privado, fuera del repo público; nunca se versiona.
  HANDOFF="${SAVIA_HANDOFF_FILE:-$HOME/.savia/session-handoff.md}"
  if git -C "$REPO" cat-file -e "$MAIN_REF:docs/propuestas/session-handoff.md" 2>/dev/null; then
    echo "WARN Traspaso: docs/propuestas/session-handoff.md está versionado en $MAIN_REF; es estado interno y debe salir del repo público"
  fi
  if [[ ! -f "$HANDOFF" ]]; then
    echo "WARN Traspaso: no existe el traspaso privado ($HANDOFF)"
  else
    LAST=$(stat -c %Y "$HANDOFF" 2>/dev/null || stat -f %m "$HANDOFF")
    AFTER=$(git -C "$REPO" rev-list --count --since="@$LAST" "$MAIN_REF")
    if [[ "$AFTER" -gt 0 ]]; then
      echo "WARN Traspaso: $AFTER commit(s) en main desde la última actualización del traspaso privado"
    else
      echo "PASS Traspaso al día"
    fi
  fi
}

if $CLEAN_ONLY; then
  clean_state_report "$CLEAN_REPO"
  exit $?
fi
TMPDIR_CI=$(mktemp -d) || { echo "ERROR: mktemp -d fallo; no se usa una ruta fija en /tmp" >&2; exit 2; }
trap 'rm -rf "$TMPDIR_CI"' EXIT
mkdir -p "$TMPDIR_CI/raw"

echo ""
echo "--- Validacion CI Local — pm-workspace (parallel) ---"
echo ""

# ── Check functions (each writes result to tmpfile) ──────────────────────
check_coherence() {
  local out="$TMPDIR_CI/9-coherence"
  local g rc=0 blocks
  g=$(bash "$(dirname "${BASH_SOURCE[0]}")/coherence-gates.sh" 2>&1) || rc=$?
  printf '%s\n' "$g" > "$TMPDIR_CI/raw/coherence.log"  # SE-387 §17
  # Falla cerrado: un BLOCK (en cualquier posición de línea) o un código ≠ 0
  # nunca pueden acabar en PASS/WARN. FAIL prevalece sobre WARN.
  blocks=$(printf '%s\n' "$g" | grep -E '^BLOCK|BLOCK coherence' | paste -sd'|' - | sed 's/|/ | /g')
  if [ -n "$blocks" ]; then
    echo "FAIL Coherence: $blocks" > "$out"
  elif [ "$rc" -ne 0 ]; then
    local last
    last=$(printf '%s\n' "$g" | grep -v '^[[:space:]]*$' | tail -n 1)
    echo "FAIL Coherence: coherence-gates.sh terminó con código $rc${last:+ (última línea: $last)}" > "$out"
  elif ! printf '%s\n' "$g" | grep -qE '^(PASS|WARN) coherence/'; then
    # Sin ningún resultado de gate reconocible no hay evidencia de que se ejecutaran.
    echo "FAIL Coherence: sin resultados de gates reconocibles (salida vacía o ilegible)" > "$out"
  elif printf '%s\n' "$g" | grep -q "WARN coherence"; then
    echo "WARN Coherence: $(printf '%s\n' "$g" | grep -c WARN) gate(s) en advisory" > "$out"
  else
    echo "PASS Coherence: negative-tests, chaos, entropy, debt-budget" > "$out"
  fi
}

check_branch() {
  local out="$TMPDIR_CI/0-branch"
  local b; b=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
  if [[ "$b" == "main" || "$b" == "master" ]]; then
    echo "FAIL Branch: on $b" > "$out"
  else echo "PASS Branch: $b" > "$out"; fi
}

check_file_sizes() {
  local out="$TMPDIR_CI/1-sizes" fails=0 checked=0
  for pattern in ".opencode/commands/*.md" ".opencode/skills/*/SKILL.md" ".opencode/agents/*.md"; do
    for file in $pattern; do
      [ -f "$file" ] || continue; checked=$((checked+1))
      local lines; lines=$(wc -l < "$file")
      [ "$lines" -gt 150 ] && { echo "FAIL Size: $file ($lines lines)" >> "$out.fails"; fails=$((fails+1)); }
    done
  done
  if [ "$fails" -gt 0 ]; then cat "$out.fails" > "$out"
  else echo "PASS Sizes: $checked files OK" > "$out"; fi
  rm -f "$out.fails"
}

check_frontmatter() {
  local out="$TMPDIR_CI/2-frontmatter" fails=0 legacy=0
  for file in .opencode/commands/*.md; do
    [ -f "$file" ] || continue
    if head -1 "$file" | grep -q "^---$"; then
      grep -q "^name:" "$file" || { echo "FAIL FM: $file missing name" >> "$out.f"; fails=$((fails+1)); }
      grep -q "^description:" "$file" || { echo "FAIL FM: $file missing description" >> "$out.f"; fails=$((fails+1)); }
    else legacy=$((legacy+1)); fi
  done
  if [ "$fails" -gt 0 ]; then cat "$out.f" > "$out"
  else echo "PASS Frontmatter OK ($legacy legacy)" > "$out"; fi
  rm -f "$out.f"
}

check_settings_json() {
  local out="$TMPDIR_CI/3-settings"
  if [ -f ".claude/settings.json" ]; then
    if python3 -c "import json; json.load(open('.claude/settings.json'))" 2>/dev/null; then
      echo "PASS settings.json valid" > "$out"
    else echo "FAIL settings.json invalid JSON" > "$out"; fi
  else echo "WARN settings.json not found" > "$out"; fi
}

check_changelog() {
  local out="$TMPDIR_CI/4-changelog"
  if [ ! -f "CHANGELOG.md" ]; then echo "FAIL CHANGELOG.md not found" > "$out"; return; fi
  local m; m="<""<""<""<""<""<""<"
  if grep -qE "^${m}" CHANGELOG.md; then echo "FAIL CHANGELOG: merge conflict markers" > "$out"; return; fi
  local vers; vers=$(grep -oP '(?<=^## \[)[0-9]+\.[0-9]+\.[0-9]+' CHANGELOG.md)
  local dups; dups=$(echo "$vers" | sort | uniq -d)
  if [ -n "$dups" ]; then echo "FAIL CHANGELOG: duplicate versions: $dups" > "$out"; return; fi
  local count; count=$(echo "$vers" | wc -l)
  echo "PASS CHANGELOG OK ($count versions)" > "$out"
}

check_required_files() {
  local out="$TMPDIR_CI/5-required" fails=0
  for f in LICENSE README.md CHANGELOG.md CONTRIBUTING.md CODE_OF_CONDUCT.md SECURITY.md; do
    [ -f "$f" ] || { echo "FAIL Missing: $f" >> "$out.f"; fails=$((fails+1)); }
  done
  if [ "$fails" -gt 0 ]; then cat "$out.f" > "$out"
  else echo "PASS Required files present" > "$out"; fi
  rm -f "$out.f"
}

check_secrets() {
  local out="$TMPDIR_CI/6-secrets" hits rc
  # Auditoría 2026-12-11: un error de grep (fichero ilegible) no es «sin secretos». rc 0 = coincidencias,
  # 1 = ninguna, >=2 = error de lectura/herramienta: bloquea en vez de dar PASS.
  hits=$(grep -rn --include="*.md" --include="*.sh" --include="*.json" --include="*.yml" \
    -E '[a-z0-9]{52}' --exclude-dir=".git" --exclude-dir="node_modules" \
    --exclude-dir="projects" \
    --exclude-dir="output" \
    . 2>/dev/null); rc=$?
  if [ "$rc" -ge 2 ]; then
    echo "FAIL Secret scan incomplete (grep exit $rc): unreadable files or tool error" > "$out"
  elif [ "$rc" -eq 0 ] && printf '%s\n' "$hits" | grep -qv "mock\|example\|placeholder\|test-data\|\"hash\"\|sha256\|Hash:"; then
    echo "WARN Possible secret pattern detected" > "$out"
  else echo "PASS No secrets detected" > "$out"; fi
}

# ── SE-407 S1: artefactos generados al día ───────────────────────────────
# Usa los --check de cada generador (no los reimplementa). SE-501: los derivados D (reglas y .scm) no se
# versionan; sus filas comprueban que la generación funciona, es válida y es determinista. Cada línea:
# artefacto|comprobación|cómo regenerarlo. SAVIA_FRESH_CHECKS_FOR_TESTS solo para tests.
FRESH_CHECKS_DEFAULT='derivados de reglas (SE-501)|bash scripts/derived.sh verify --only rules|bash scripts/derived.sh ensure (rule-manifest.json e INDEX.md no se versionan)
settings-hooks pin|bash scripts/contract-pin.sh check settings-hooks|revisar el cambio de .claude/settings.json y, si es intencionado, bash scripts/contract-pin.sh pin settings-hooks --path .claude/settings.json
.scm generado (SE-501)|bash scripts/derived.sh verify --only scm|bash scripts/derived.sh ensure (.scm generado no se versiona; revisar el generador si falla)
docs/propuestas/INDEX.md|bash scripts/propuestas-index-gen.sh --check|bash scripts/propuestas-index-gen.sh
planning-state.json|bash scripts/roadmap.sh validate --diff origin/main|registrar o corregir la spec con bash scripts/roadmap.sh register SE-NNN --status ... (escribe docs/propuestas/planning.d/SE-NNN.json y LOG.d/SE-NNN-ESTADO.md; la base solo cambia con roadmap.sh consolidate) y bash scripts/roadmap.sh render
docs/critical-facts.md|bash scripts/generate-critical-facts.sh --check|bash scripts/generate-critical-facts.sh
arranque sin datos personales (SE-487)|bash scripts/validate-critical-facts-cap.sh --clean-clone|mover el dato personal a un fichero local gitignored (CLAUDE.local.md, perfil activo)
skills y comandos sin ejecución de shell al cargarse|bash scripts/lint-skill-shell-injection.sh|quitar la línea !`orden` o el bloque ```! que nombra bash scripts/lint-skill-shell-injection.sh (Claude Code la ejecuta antes de los hooks)
sin rutas fijas nuevas en /tmp (#1718)|bash scripts/lint-tmp-fijo.sh|usar d=$(mktemp -d) con trap de limpieza; bash scripts/lint-tmp-fijo.sh lista las nuevas (la lista base solo se recorta, nunca se amplía)
lint dato en programa (L2, L3)|bash scripts/lint-dato-en-programa.sh && bash scripts/lint-dato-en-programa.sh --baseline-shrinks-from origin/main|bash scripts/lint-dato-en-programa.sh nombra el caso nuevo: pasar el dato por argv (python3 - con heredoc citado y sys.argv; bash -c con argumentos); la lista base solo encoge, nunca se le añaden entradas
contención de rm -rf (L13)|bash scripts/path-contain-lint.sh && bash scripts/path-contain-lint.sh --base-ref origin/main|bash scripts/path-contain-lint.sh nombra el borrado recursivo con variable fuera de safe_rm_rf (scripts/lib/path-contain.sh); la lista base solo encoge, nunca se le añaden entradas'
REPO_ROOT_CI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FRESH_EXPECTED=0  # nº de comprobaciones lanzadas; --fresh-only exige una línea PASS por cada una
check_generated_fresh() {
  local i=0 name check regen table
  table="${SAVIA_FRESH_CHECKS_FOR_TESTS:-$FRESH_CHECKS_DEFAULT}"
  # En CI la tabla por defecto no se sobrescribe por entorno: solo bats (BATS_VERSION) puede.
  if [[ "${CI:-}" == "true" && -z "${BATS_VERSION:-}" ]]; then table="$FRESH_CHECKS_DEFAULT"; fi
  while IFS='|' read -r name check regen; do
    [[ -z "${name// /}" ]] && continue
    # --quick puede omitir sam.py check (el más lento), nunca los otros.
    # SE-501: la fila del SAM es ahora «derived.sh verify --only scm» (generación y determinismo).
    if $QUICK_MODE && [[ "$check" == *"sam.py check"* || "$check" == *"verify --only scm"* ]]; then continue; fi
    i=$((i+1))
    # El motivo se conserva: antes se tiraba y un error de herramienta (p. ej. awk) se leía como
    # «dato personal» sin serlo. La salida de la comprobación va a ficheros del TMPDIR de la CI desde
    # dentro de la orden; la línea que la ejecuta no cambia (sigue siendo la entrada L3 conocida de
    # lint-dato-en-programa.baseline: no se esquiva el lint ni se toca la lista base).
    # Solo la PRIMERA línea de diagnóstico llega al log, que en CI es público.
    why_f="$TMPDIR_CI/8-why-$i"
    check="( $check ) >\"$why_f\" 2>&1; rc=\$?; echo \$rc > \"$why_f.rc\"; exit \$rc"
    ( if (cd "$REPO_ROOT_CI" && bash -c "$check") >/dev/null 2>&1; then
        echo "PASS Generado al día: $name"
      else
        # Una sola línea: el informe completo solo conserva las líneas PASS/FAIL.
        why=$(grep -v '^[[:space:]]*$' "$why_f" 2>/dev/null | head -1 | cut -c1-200)
        rc=$(cat "$why_f.rc" 2>/dev/null)
        echo "FAIL Generado desfasado: $name → regenerar: $regen${why:+ | motivo (exit ${rc:-?}): $why}"
      fi ) > "$TMPDIR_CI/8-fresh-$i" &
  done <<< "$table"
  FRESH_EXPECTED=$i
  wait
}

# ── SE-532 S1: catálogo de agentes (bloquea; ~1 s, también en --quick) ──
check_agent_catalog() {
  # SE-532 S1: esquema de cabecera y referencias cruzadas del catálogo (fail-closed).
  local out="$TMPDIR_CI/3-agent-catalog" g rc
  g=$(python3 "$(dirname "${BASH_SOURCE[0]}")/validate-agent-catalog.py" 2>&1); rc=$?
  if [[ $rc -eq 0 ]]; then
    echo "PASS Catálogo de agentes: esquema y referencias (SE-532)" > "$out"
  else
    echo "FAIL Catálogo de agentes (exit $rc): $(grep -m1 -E '^(ERROR|agentes)' <<< "$g")" > "$out"
  fi
}

# ── SE-425: lockfiles versionados coherentes con su package.json (aviso) ──
# Comparación estática de dependencias declaradas (sin red): `npm ci` en CI fallaría igual.
LOCK_DIRS_DEFAULT='scripts projects/savia-vaults'
check_lockfiles() {
  local i=0 dir
  for dir in ${SAVIA_LOCK_DIRS_FOR_TESTS:-$LOCK_DIRS_DEFAULT}; do
    [[ "$dir" = /* ]] || dir="$REPO_ROOT_CI/$dir"
    [[ -f "$dir/package.json" ]] || continue
    i=$((i+1))
    local rel="${dir#"$REPO_ROOT_CI"/}"
    if [[ ! -f "$dir/package-lock.json" ]]; then
      echo "WARN Lockfile ausente: $rel/package-lock.json → npm install --package-lock-only --prefix $rel" > "$TMPDIR_CI/8-lock-$i"
    elif python3 - "$dir" <<'PY' 2>/dev/null
import json, sys
d = sys.argv[1]
pkg = json.load(open(f"{d}/package.json")); root = json.load(open(f"{d}/package-lock.json"))["packages"][""]
keys = ("dependencies", "devDependencies", "optionalDependencies", "peerDependencies")
sys.exit(0 if all(pkg.get(k, {}) == root.get(k, {}) for k in keys) else 1)
PY
    then
      echo "PASS Lockfile al día: $rel" > "$TMPDIR_CI/8-lock-$i"
    else
      echo "WARN Lockfile desfasado: $rel/package.json cambió sin su lock → npm install --package-lock-only --prefix $rel" > "$TMPDIR_CI/8-lock-$i"
    fi
  done
}

# ── SE-407 S2: estado limpio al cerrar (advisory) ─────────────────────────
# ── Frescura de la cúpula savia-docs (advisory, nunca bloquea; ~50 ms, también en --quick) ──
# Solo git local. Silencio si la cúpula no existe en esta máquina (CI, otros operadores).
check_vault_freshness() {
  local msg
  msg=$(timeout 5 bash "$REPO_ROOT_CI/scripts/vaults-freshness.sh" --summary 2>/dev/null | head -1)
  [[ -n "$msg" ]] && echo "WARN $msg" > "$TMPDIR_CI/9c-vault-freshness"
  return 0
}

# ── Parada de ciclos documentales (advisory, nunca bloquea; también en --quick) ──
# Enmiendas de spec fechadas sin «Motivo de la versión:» admitido (docs/rules/domain/document-cycle-stop.md).
check_document_cycle() {
  local out
  out=$(timeout 10 bash "$REPO_ROOT_CI/scripts/document-cycle-check.sh" --root "$REPO_ROOT_CI" 2>/dev/null)
  [[ -n "$out" ]] && echo "WARN Ciclo documental: $(grep -c '^WARN' <<< "$out") enmienda(s) sin motivo de versión → bash scripts/document-cycle-check.sh" > "$TMPDIR_CI/9d-document-cycle"
  return 0
}

check_clean_state() {
  # Advisory: un ERROR del informe se muestra como WARN visible, nunca se descarta en silencio.
  clean_state_report "$REPO_ROOT_CI" 2>&1 | sed -E 's/^ERROR: /WARN Estado limpio: no se pudo comprobar: /' \
    | grep -E '^(PASS|WARN) ' > "$TMPDIR_CI/9b-clean-state"
}

# ── SE-453: gates en «unknown» frente al baseline (primer ciclo: aviso) ──
check_gate_unknown() {
  bash "$REPO_ROOT_CI/.claude/hooks/lib/gate-result.sh" check > "$TMPDIR_CI/9c-gate-unknown" 2>&1
}

# ── SE-444: cobertura no verificada (solo informa; nunca altera el código de salida) ──
# Lista los AC de la vista de planificación (SE-500 S1: base + fragmentos) cuya autoridad de
# verificación falta o es inferior a la requerida.
report_unverified_coverage() {
  [[ "${SAVIA_AUTHORITY_REPORT:-on}" == "off" ]] && return 0
  local state="${SAVIA_PLANNING_STATE_FOR_TESTS:-}"
  if [[ -z "$state" ]]; then
    state="$TMPDIR_CI/planning-view.json"
    python3 "$REPO_ROOT_CI/scripts/planning-view.py" --root "$REPO_ROOT_CI" state > "$state" 2>/dev/null || return 0
  fi
  [[ -f "$state" ]] && command -v jq >/dev/null 2>&1 || return 0
  . "$REPO_ROOT_CI/scripts/lib/planning-completion.sh" || return 0
  local id completion line total=0 weak=0 missing=0 shown=0 out=""
  while IFS=$'\t' read -r id completion; do
    while IFS=$'\t' read -r crit st got req; do
      [[ -z "$crit" ]] && continue
      total=$((total+1))
      if [[ "$st" == "insuficiente" ]]; then
        weak=$((weak+1))
        out+="    $id · $crit: autoridad $got < requerida $req"$'\n'
      else
        missing=$((missing+1))
      fi
    done < <(planning_unverified_authority_list "$completion")
  done < <(jq -r '.initiatives[]? | select(.completion != null) | [.id, (.completion|tojson)] | @tsv' "$state" 2>/dev/null)
  echo ""
  echo "--- Cobertura no verificada (informativa) ---"
  echo "  $total criterios sin autoridad suficiente: $weak inferior a la requerida, $missing con autoridad ausente (cierres previos a SE-444)"
  [[ -n "$out" ]] && printf '%s' "$out"
  return 0
}

# SE-468 AC5: gates de CI que el detector de vacuidad (SE-456) no cubre; solo informa, sin afirmar
# que sean vacuos ni que no lo sean. Registro: scripts/lib/unverified-gates.tsv.
report_unverified_gates() {
  [[ "${SAVIA_AUTHORITY_REPORT:-on}" == "off" ]] && return 0
  local reg="${SAVIA_UNVERIFIED_GATES_FOR_TESTS:-$REPO_ROOT_CI/scripts/lib/unverified-gates.tsv}"
  [[ -f "$reg" ]] || return 0
  local wf name spec reason out=""
  while IFS=$'\t' read -r wf name spec reason || [[ -n "$wf" ]]; do
    [[ -z "$wf" || "$wf" == \#* ]] && continue
    out+="    $name ($wf, $spec): $reason"$'\n'
  done < "$reg"
  [[ -z "$out" ]] && return 0
  echo "  Gates sin cobertura del detector de vacuidad (no verificado, SE-444):"
  printf '%s' "$out"
  return 0
}

# ── Run checks in parallel ───────────────────────────────────────────────
if $FRESH_ONLY; then
  check_generated_fresh
  # Sin tuberías: con pipefail, un grep que sale pronto mata a cat con SIGPIPE y se pierde el FAIL (falso verde).
  fresh_out=$(cat "$TMPDIR_CI"/8-fresh-* 2>/dev/null)
  [[ -n "$fresh_out" ]] && echo "$fresh_out"
  # Fail-closed: ninguna FAIL y exactamente una PASS por comprobación lanzada (una perdida no es OK).
  fresh_fail=$(grep -c '^FAIL' <<< "$fresh_out")
  fresh_pass=$(grep -c '^PASS' <<< "$fresh_out")
  [[ "$FRESH_EXPECTED" -gt 0 && "$fresh_fail" -eq 0 && "$fresh_pass" -eq "$FRESH_EXPECTED" ]] || exit 1
  exit 0
fi
check_branch &
check_coherence &
check_file_sizes &
check_frontmatter &
check_agent_catalog &
check_settings_json &
check_changelog &
check_generated_fresh &
check_lockfiles &
check_gate_unknown &
check_vault_freshness &
check_document_cycle &
$CLEAN_STATE && check_clean_state &
if ! $QUICK_MODE; then
  check_required_files &
  check_secrets &
fi
wait

# ── SE-387 §17: informe de cierre desde la evidencia ya capturada (no repite gates)
closure_status_report() {
  local gen; gen="$(dirname "${BASH_SOURCE[0]}")/coherence-closure-status.py"
  [ -f "$gen" ] || return 0
  cat "$TMPDIR_CI"/8-fresh-* > "$TMPDIR_CI/raw/fresh.log" 2>/dev/null
  if ! python3 "$gen" --root "$REPO_ROOT_CI" --gates-log "$TMPDIR_CI/raw/coherence.log" \
       --fresh-log "$TMPDIR_CI/raw/fresh.log" >/dev/null 2>&1; then
    echo "WARN Closure status: coherence-closure-status.py falló; informe §17 no regenerado" > "$TMPDIR_CI/9-closure"
  fi
}
closure_status_report

# ── Collect results ──────────────────────────────────────────────────────
PASS=0; FAIL=0; WARN=0; ERRORS=""
for f in "$TMPDIR_CI"/*; do
  [ -f "$f" ] || continue
  while IFS= read -r line; do
    case "$line" in
      PASS*) PASS=$((PASS+1)); echo "  OK ${line#PASS }" ;;
      FAIL*) FAIL=$((FAIL+1)); ERRORS+="  ${line#FAIL }\n"; echo "  FAIL ${line#FAIL }" ;;
      WARN*) WARN=$((WARN+1)); echo "  WARN ${line#WARN }" ;;
    esac
  done < "$f"
done

report_unverified_coverage
report_unverified_gates
echo ""
echo "--- Results: $PASS passed, $FAIL failed, $WARN warnings ---"

if [ "$FAIL" -gt 0 ]; then
  echo -e "\n  BLOCKED:\n$ERRORS"
  echo "  Run again after fixing: bash scripts/validate-ci-local.sh"
  exit 1
fi
echo ""
echo "  safe to push"
exit 0
