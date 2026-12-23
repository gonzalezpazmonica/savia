#!/usr/bin/env bash
# push-pr.sh — CI + sign + push + create PR + release (zero re-sign commits)
# Usage: push-pr.sh [--title "title"] [--body "body"] [--no-draft] [--merge]
# Default: PR is created as DRAFT (safer). Use --no-draft for ready-for-review.
# (--draft kept for backward compat; it's a no-op since draft is now default.)
set -euo pipefail
# GIT_DIR y compañía mandan sobre el directorio actual: rama, cabeza y diff saldrían de otro
# repo. Solo se conservan la identidad de commit y el askpass, que no redirigen nada.
for _v in $(compgen -e GIT_); do
  case "$_v" in GIT_AUTHOR_*|GIT_COMMITTER_*|GIT_ASKPASS) ;; *) unset "$_v" ;; esac
done
cd "$(dirname "$(dirname "${BASH_SOURCE[0]}")")"
# Raíz del repo (los pasos F5 la usan; sin definir, `set -u` abortaba el --merge).
ROOT="$PWD"
# --merge (SE-343) no firma, no empuja ni toca el PR: mergea la cabeza ya
# publicada y firmada con el grant que la operadora firmó para esa cabeza.
# Flujo: push-pr.sh (firma + push + PR) → grant de pr:<n> → push-pr.sh --merge.

TITLE="" BODY="" DRAFT=true MERGE=false SKIP_CL=false SKIP_CI=false FROM_PR_PLAN=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --title) TITLE="$2"; shift 2 ;;  --body) BODY="$2"; shift 2 ;;
    --draft) DRAFT=true; shift ;;     --no-draft) DRAFT=false; shift ;;
    --merge) MERGE=true; shift ;;
    --skip-changelog) SKIP_CL=true; shift ;; --skip-ci) SKIP_CI=true; shift ;;
    --from-pr-plan) FROM_PR_PLAN=true; shift ;;
    --help|-h) echo "Usage: $0 [--title T] [--body B] [--no-draft] [--merge] [--skip-changelog] [--skip-ci]"; exit 0 ;;
    *) shift ;;
  esac
done

BRANCH=$(git rev-parse --abbrev-ref HEAD)
[[ "$BRANCH" == "main" || "$BRANCH" == "master" ]] && { echo "ERROR: On $BRANCH." >&2; exit 1; }

REPO=$(git remote get-url origin | sed -E 's|.*github\.com[:/]||;s|\.git$||')
# SE-343: gh actúa siempre sobre el repo de origin (para el que se firma el
# grant), nunca sobre otro elegido por GH_REPO/GH_HOST: con GH_REPO=org/B un
# grant de A#42 mergeaba B#42.
unset GH_REPO GH_HOST
TOKEN=$(git remote get-url origin | grep -oP 'ghp_[A-Za-z0-9]+' 2>/dev/null || true)
if [[ -z "$TOKEN" ]] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  USE_GH_CLI=true
else USE_GH_CLI=false; fi

# Pasos 0-6 (gate, CI, CHANGELOG, firma, push y PR): solo sin --merge. Con
# --merge, firmar o empujar movería la cabeza que firmó la operadora (SE-343).
if ! $MERGE; then
# ── Step 0: pr-plan gate ──────────────────────────────────────────────────
if ! $FROM_PR_PLAN && [[ ! -f ".pr-plan-ok" ]]; then
  echo "ERROR: /pr-plan not run. Run /pr-plan first or touch .pr-plan-ok to bypass." >&2; exit 1
fi
# Staleness check: warn if commits added after pr-plan
if ! $FROM_PR_PLAN && [[ -f ".pr-plan-ok" ]]; then
  PLAN_T=$(stat -c %Y .pr-plan-ok 2>/dev/null || stat -f %m .pr-plan-ok 2>/dev/null || echo 0)
  if [[ "$(git log -1 --format=%ct 2>/dev/null || echo 0)" -gt "$PLAN_T" ]]; then
    echo "⚠️  WARNING: New commits since /pr-plan. Re-run recommended. Continuing in 5s..." >&2; sleep 5
  fi
fi


# ── Steps 1-5: Validate → CI → CHANGELOG → Sign → Push ──────────────────
_supervisor() { local d="$1"; bash scripts/session-action-log.sh log "push-pr" "$BRANCH" "fail" "$d" >/dev/null 2>&1 || true; bash scripts/execution-supervisor.sh "push-pr" "$BRANCH" "$d" 2>&1 || true; }
echo "=== Step 1: Working tree ==="
if $FROM_PR_PLAN; then
  changed=$(git diff --name-only 2>/dev/null | grep -vE '(\.confidentiality-signature|\.scm/)' || true)
  [[ -n "$changed" ]] && { _supervisor "Uncommitted changes: $changed"; echo "ERROR: Uncommitted changes: $changed" >&2; exit 1; }
  echo "  Clean (pr-plan artifacts allowed)."
else
  [[ -n "$(git diff --name-only 2>/dev/null)" ]] && { _supervisor "Uncommitted changes"; echo "ERROR: Uncommitted changes." >&2; exit 1; }
  echo "  Clean."
fi
echo -e "\n=== Step 2: CI local ==="
if $SKIP_CI; then echo "  Skipped."
else bash scripts/validate-ci-local.sh 2>&1 | tail -5 | grep -q "safe to push" || { _supervisor "CI local failed"; echo "ERROR: CI failed." >&2; exit 1; }; echo "  Passed."; fi
echo -e "\n=== Step 3: CHANGELOG ==="
if ! $SKIP_CL; then
  CL_V=$(grep -oP '## \[\K[0-9.]+' CHANGELOG.md | head -1)
  PREV_V=$(git show origin/main:CHANGELOG.md 2>/dev/null | grep -oP '## \[\K[0-9.]+' | head -1)
  [[ "$CL_V" == "$PREV_V" ]] && { echo "ERROR: CHANGELOG not updated." >&2; exit 1; }; echo "  $CL_V."
else echo "  Skipped."; fi
echo -e "\n=== Step 4: Confidentiality scan (SE-501: sin firma) ==="
# La firma ya no se versiona. El escaneo del diff es bloqueante aquí y en la CI («Confidentiality scan (PR)»).
SAVIA_GATE_UNKNOWN=block bash scripts/confidentiality-scan.sh --pr >/dev/null 2>&1 \
  || { _supervisor "Confidentiality scan blocked"; echo "ERROR: confidentiality-scan.sh --pr no dio CLEAN." >&2; exit 1; }
echo "  Clean."
echo -e "\n=== Step 5: Push ==="; export SAVIA_PUSH_PR=1
# El reintento forzado solo procede cuando el remoto rechaza por historia divergente
# (rama rebasada). Ante cualquier otro fallo (red, permisos, hook, rama protegida)
# no se fuerza: se informa y se sale. Antes se forzaba ante cualquier fallo (ruta A02).
# Solo cuenta la línea «! [rejected] … (motivo)» que escribe el propio git: las
# líneas «remote:» las redacta el servidor y no deciden un forzado (review-1662 P2-2).
_push_branch() {
  local out
  # LC_ALL=C: el patrón de abajo lee el texto en inglés; git lo traduce si no.
  if out=$(LC_ALL=C git push origin "$1" 2>&1); then printf '%s\n' "$out" | tail -3; return 0; fi
  printf '%s\n' "$out" | tail -3
  if grep -qE '^[[:space:]]*! \[rejected\][[:space:]].*\((non-fast-forward|fetch first)\)[[:space:]]*$' <<<"$out"; then
    echo "  Retrying (historia divergente)..."
    git push --force-with-lease origin "$1" 2>&1 | tail -3
    return "${PIPESTATUS[0]}"
  fi
  echo "ERROR: el push falló por un motivo distinto de historia divergente; no se fuerza." >&2
  return 1
}
_push_branch "$BRANCH" || { _supervisor "Push failed"; exit 1; }

# ── Step 6: PR ───────────────────────────────────────────────────────────
echo -e "\n=== Step 6: PR ==="
if [[ -z "$TOKEN" ]] && ! $USE_GH_CLI; then
  echo "  No token and gh CLI not available. Create PR manually."; exit 0
fi
if [[ -z "$TITLE" ]]; then
  # Prefer first feat:/fix: in chronological order; fallback to first non-chore/non-Merge.
  # `|| true`: under `set -euo pipefail` a grep with no match aborted the
  # script silently here, so a branch without feat:/fix: commits got no PR.
  TITLE=$(git log --reverse origin/main..HEAD --oneline | grep -E '^[a-f0-9]+ (feat|fix)(\(|:)' | head -1 | cut -d' ' -f2- || true)
  [[ -z "$TITLE" ]] && TITLE=$(git log --reverse origin/main..HEAD --oneline | grep -vE '^[a-f0-9]+ (chore:|Merge)' | head -1 | cut -d' ' -f2- || true)
  [[ -z "$TITLE" ]] && TITLE="$BRANCH"
fi
if [[ -z "$BODY" ]]; then
  COMMITS=$(git log --oneline origin/main..HEAD | grep -v "^[a-f0-9]* chore: sign" | sed 's/^/- /')
  FILES=$(git diff origin/main..HEAD --stat | tail -1 | grep -oP '[0-9]+' | head -1)
  # Read .pr-summary.md if present (rule pr-natural-language-summary.md)
  # SE-300: only trust it if it belongs to THIS branch (cleanup on branch switch).
  # If missing or stale, derive a summary paragraph from the branch + title.
  # SE-300: branch-switch hook clears .pr-summary.md, so any existing file
  # belongs to this branch. If missing, derive a summary paragraph from title.
  PR_SUMMARY=""
  if [[ -f .pr-summary.md ]]; then
    PR_SUMMARY="$(cat .pr-summary.md)
"
  else
    PR_SUMMARY="## Qué hace este PR (en lenguaje no técnico)
${TITLE}. Ver resumen tecnico en la seccion Summary de este PR.
"
  fi
  BODY="${PR_SUMMARY}## Summary
${TITLE}
### Changes
${COMMITS}
### Stats
${FILES} files changed across $(echo "$COMMITS" | wc -l) commits.
## Test plan
- [x] CI passed  - [x] Signed"
fi
BODY_FILE=$(mktemp); echo "$BODY" > "$BODY_FILE"
if $USE_GH_CLI; then
  # SE-300: detect existing PR; update instead of create
  EXISTING_PR=$(gh pr list -R "$REPO" --head "$BRANCH" --state open --json number --jq '.[0].number' 2>/dev/null || echo "")
  if [[ -n "$EXISTING_PR" ]]; then
    PR_URL="https://github.com/$REPO/pull/$EXISTING_PR"
    echo "  PR #$EXISTING_PR exists - updating body..."
    # gh pr edit uses GraphQL which warns on deprecated Projects (exit 1). Use REST PATCH.
    if gh api "repos/$REPO/pulls/$EXISTING_PR" -X PATCH         -f "title=$TITLE" -F "body=@$BODY_FILE" >/dev/null 2>&1; then
      echo "  Body updated."
    else
      echo "  WARN: body update failed (existing body kept)."
    fi
  else
    GH_CMD=(gh pr create --title "$TITLE" --body-file "$BODY_FILE")
    $DRAFT && GH_CMD+=(--draft)
    PR_URL=$("${GH_CMD[@]}" 2>&1) || PR_URL="PR creation failed: $PR_URL"
  fi
else
  $DRAFT && DRAFT_PY="True" || DRAFT_PY="False"
  PR_URL=$(python3 -c "
import json,urllib.request,sys
t,r,b,ti='$TOKEN','$REPO','$BRANCH','$(echo "$TITLE" | sed "s/'/\\\\'/g")'
body=open('$BODY_FILE').read(); dr=$([[ "$DRAFT_PY" == "True" ]] && echo True || echo False)
# SE-300: first try to find existing open PR for this branch
try:
  list_req=urllib.request.Request(f'https://api.github.com/repos/{r}/pulls?head={b}&state=open',
    headers={'Authorization':f'token {t}','Accept':'application/vnd.github+json'})
  existing=json.loads(urllib.request.urlopen(list_req).read())
  if existing:
    num=existing[0]['number']
    edit_data=json.dumps({'title':ti,'body':body}).encode()
    edit_req=urllib.request.Request(f'https://api.github.com/repos/{r}/pulls/{num}',
      data=edit_data, method='PATCH',
      headers={'Authorization':f'token {t}','Accept':'application/vnd.github+json','Content-Type':'application/json'})
    json.loads(urllib.request.urlopen(edit_req).read())
    print(f'https://github.com/{r}/pull/{num} (updated)')
  else:
    raise Exception('no_existing')
except Exception as first_err:
  if 'no_existing' not in str(first_err):
    pass
  d=json.dumps({'title':ti,'body':body,'head':b,'base':'main','draft':dr}).encode()
  rq=urllib.request.Request(f'https://api.github.com/repos/{r}/pulls',data=d,
    headers={'Authorization':f'token {t}','Accept':'application/vnd.github+json','Content-Type':'application/json'})
  try:
    print(json.loads(urllib.request.urlopen(rq).read()).get('html_url','PR creation failed'))
  except urllib.error.HTTPError as e:
    err=json.loads(e.read())
    print(f'PR already exists for {b}' if 'already exists' in str(err) else 'PR creation failed')
" 2>&1)
fi
rm -f "$BODY_FILE" "$PWD/.pr-summary.md"; echo "  $PR_URL"
fi  # fin de los pasos 0-6 (sin --merge)

# ── Merge (--merge): solo verifica y mergea; nunca firma ni empuja ───────
MERGED=false
# local_blocklist <base> <raíz> <salida> — blocklist del merge local (revisión de #1488, P1-1): generador y lista
# estática de la BASE, ejecutados en un directorio aparte ($LB_DIR) que recibe las fuentes locales del checkout
# (CLAUDE.local.md, projects/<n>/ con su team/TEAM.md, identity.md). «Local» se decide frente a la BASE, no
# frente al índice de la cabeza (revisión de #1490, P1-1): una fuente que la base no versiona entra siempre,
# aunque la cabeza la haya forzado al índice; la PR no puede sacar nombres de la blocklist. Solo se omite lo
# que la base ya versiona (un proyecto público). La lista estática se añade aunque el generador de la base ya
# la emita (si un generador futuro dejara de hacerlo, no se pierde); la salida va sin duplicados.
# Límite del modelo (revisión de #1490, P2-1): las fuentes locales se leen del disco, que la persona que
# ejecuta el merge controla; quien edite su CLAUDE.local.md o un TEAM.md sin commit cambia la blocklist. El
# gate protege frente a la PR, no frente a quien opera el workspace.
# Código 1 si la base no trae el generador o la lista estática, o si el generador falla.
LB_DIR=""
local_blocklist() {
  local base=$1 root=$2 out=$3 t d n f rel pubdir rc=0 pubs=()
  LB_DIR=$(mktemp -d) || return 1
  t=$LB_DIR
  mkdir -p "$t/scripts"
  if ! git -C "$root" show "$base:scripts/generate-blocklist.sh" > "$t/scripts/generate-blocklist.sh" 2>/dev/null \
     || ! git -C "$root" show "$base:scripts/confidentiality-blocklist.txt" > "$t/scripts/confidentiality-blocklist.txt" 2>/dev/null; then
    rm -rf "$t"; LB_DIR=""; return 1
  fi
  git -C "$root" show "$base:.gitignore" > "$t/.gitignore" 2>/dev/null || rm -f "$t/.gitignore"
  # Árbol aparte ($t/pub) para los team/TEAM.md no versionados de proyectos que la base versiona (públicos):
  # aportan las personas, pero el directorio del proyecto no debe aportar su nombre (revisión de #1490, P1-1
  # de corrección: el generador cuenta cualquier projects/<n>/ como proyecto).
  mkdir -p "$t/pub/scripts"; cp "$t/scripts/"* "$t/pub/scripts/"
  if [[ -f "$t/.gitignore" ]]; then cp "$t/.gitignore" "$t/pub/"; fi
  # Local = existe en disco y la BASE no la versiona. Si ls-tree falla, cuenta como local (más patrones, no menos).
  _lb_local() { [[ ( -e "$root/$1" || -L "$root/$1" ) && -z "$(git -C "$root" ls-tree -r --name-only "$base" -- "$1" 2>/dev/null)" ]]; }
  # Solo ficheros regulares (revisión de #1490, P2-2 de seguridad): un enlace a /dev/zero o a un FIFO colgaría
  # cp. Un enlace a un fichero regular vale; cualquier otra cosa hace fallar la blocklist (no hay merge).
  _lb_copy() {
    [[ -f "$1" ]] || { echo "ERROR: fuente local de la blocklist que no es un fichero regular: ${1#"$root/"}" >&2; return 1; }
    mkdir -p "$(dirname "$2")" && cp -- "$1" "$2"
  }
  if _lb_local CLAUDE.local.md; then _lb_copy "$root/CLAUDE.local.md" "$t/CLAUDE.local.md" || rc=1; fi
  # Por fichero (revisión de #1490, P2-2): un proyecto que la base versiona (público) no aporta su nombre,
  # pero su team/TEAM.md no versionado sí aporta los nombres de las personas.
  for d in "$root"/projects/*/; do
    [[ -d "$d" ]] || continue
    n=$(basename "$d")
    pubdir=""
    if _lb_local "projects/$n"; then mkdir -p "$t/projects/$n"; else pubdir="pub/"; fi
    if _lb_local "projects/$n/team/TEAM.md"; then
      _lb_copy "$root/projects/$n/team/TEAM.md" "$t/${pubdir}projects/$n/team/TEAM.md" || rc=1
      if [[ -n "$pubdir" ]]; then pubs+=("$n"); fi
    fi
  done
  for f in "$root"/.claude/profiles/users/*/identity.md; do
    [[ -e "$f" || -L "$f" ]] || continue
    rel=${f#"$root/"}; _lb_local "$rel" || continue
    _lb_copy "$f" "$t/$rel" || rc=1
  done
  unset -f _lb_local _lb_copy
  bash "$t/scripts/generate-blocklist.sh" > "$t/bl.raw" 2>/dev/null || rc=1
  if (( ${#pubs[@]} )); then
    # Del árbol público solo valen las personas: fuera el nombre del proyecto y su variante con separadores
    # (las mismas dos formas que emite la fuente 1 del generador). Si otra fuente aporta ese mismo patrón,
    # sigue entrando por $t/bl.raw.
    for n in "${pubs[@]}"; do printf '%s\n%s\n' "$n" "$(sed 's/[-_]/.?/g' <<<"$n")"; done > "$t/pub.names"
    bash "$t/pub/scripts/generate-blocklist.sh" > "$t/pub.raw" 2>/dev/null || rc=1
    grep -vxF -f "$t/pub.names" "$t/pub.raw" >> "$t/bl.raw"
  fi
  grep -vE '^(#|[[:space:]]*$)' "$t/scripts/confidentiality-blocklist.txt" > "$t/static.txt"
  cat "$t/static.txt" >> "$t/bl.raw"
  # Orden independiente del locale de quien opera (revisión de #1490, P2-1 de seguridad).
  LC_ALL=C sort -u "$t/bl.raw" > "$out" || rc=1
  # Revisión de #1490 (seguridad, P1-1): el escáner une los patrones con «|» y los pasa a grep sin «-e»; una
  # línea que empiece por «-» (p. ej. «-ave^» en un CLAUDE.local.md forzado por la PR) se leería como opciones
  # (-a -v -e …) y daría un falso PASS. Una blocklist así no se usa: no hay merge.
  if grep -q -- '^-' "$out"; then
    echo "ERROR: la blocklist local tiene un patrón que empieza por «-» (se leería como opción de grep)." >&2
    rc=1
  fi
  # Revisión de #1490 (seguridad, 2.ª ronda, P1-1): un patrón que sale de las fuentes locales (no de la lista
  # estática de la base) no puede llevar «( ) [ ] { } | \». Son los únicos metacaracteres de ERE que agrupan,
  # escapan o alternan; sin ellos, ningún patrón puede abrir un grupo o una clase que se trague la unión con
  # «|» (p. ej. «0000(» … «zzzz)qqq» anularía el Check 1). Cerrado por construcción: no hay merge.
  if grep -vxF -f "$t/static.txt" "$out" | LC_ALL=C grep -q '[][(){}|\]'; then
    echo "ERROR: la blocklist local tiene un patrón con ( ) [ ] { } | o \\ (podría anular la unión de patrones del escáner)." >&2
    rc=1
  fi
  rm -rf "$t"; LB_DIR=""
  return "$rc"
}

if $MERGE; then
  echo "=== Merge (SE-343): rama publicada, firmada y con grant ==="
  # Revisión de #1490 (P2-2): las copias de las fuentes locales ($LB_DIR) y la blocklist ($SCAN_BL) llevan
  # nombres privados; se borran también si el proceso se interrumpe (INT/TERM) o sale por un error.
  SCAN_TMP="" SCAN_BL=""
  _merge_cleanup() { rm -rf "${LB_DIR:-}"; rm -f "${SCAN_TMP:-}" "${SCAN_BL:-}"; }
  trap _merge_cleanup EXIT
  trap '_merge_cleanup; trap - EXIT; exit 130' INT
  trap '_merge_cleanup; trap - EXIT; exit 143' TERM
  merge_prep_fail() {
    echo "ERROR: $1" >&2
    echo "  --merge no firma ni empuja: prepara antes la rama con push-pr.sh (sin --merge)," >&2
    echo "  pide el grant de pr:<n> para la cabeza publicada (operator-grant.sh grant --scope merge" >&2
    echo "  --resource pr:<n> --context \"...\"), que la operadora lo firme, y ejecuta push-pr.sh --merge." >&2
    exit 1
  }
  # Modo de test de operator-grant (gh simulado): nunca un merge real.
  if [[ "${SAVIA_GRANT_TEST_MODE:-}" == "1" || -n "${SAVIA_GH_BIN:-}" ]]; then
    echo "ERROR: SAVIA_GRANT_TEST_MODE/SAVIA_GH_BIN son solo para pruebas; push-pr.sh --merge no mergea con ellos." >&2
    exit 1
  fi
  # check del grant lee la cabeza del PR con gh: sin gh no hay merge posible.
  $USE_GH_CLI || merge_prep_fail "--merge necesita gh autenticado."
  [[ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]] \
    || merge_prep_fail "hay cambios sin commitear; no se mergea."
  LOCAL_HEAD=$(git rev-parse HEAD)
  REMOTE_HEAD=$(git ls-remote origin "refs/heads/$BRANCH" 2>/dev/null | cut -f1 | head -1 || true)
  [[ "$REMOTE_HEAD" == "$LOCAL_HEAD" ]] \
    || merge_prep_fail "la cabeza local $LOCAL_HEAD no es la publicada en origin/$BRANCH (${REMOTE_HEAD:-ninguna})."
  # SE-501: la firma ya no se versiona. Antes de mergear se re-escanea el diff de la cabeza publicada
  # con el escáner de la BASE (--pr-base, como «Confidentiality scan (PR)»): una cabeza que modifica el
  # escáner no se audita con su versión. Sin origin/main o sin --pr-base en la base: no hay merge.
  SCAN_BASE=$(git rev-parse -q --verify "origin/main^{commit}" 2>/dev/null) \
    || merge_prep_fail "sin origin/main no hay escáner de confianza para la cabeza $LOCAL_HEAD."
  SCAN_TMP=$(mktemp)
  if ! git show "$SCAN_BASE:scripts/confidentiality-scan.sh" > "$SCAN_TMP" 2>/dev/null \
     || ! grep -qE -- '^[[:space:]]*--pr-base\)' "$SCAN_TMP"; then
    rm -f "$SCAN_TMP"
    merge_prep_fail "origin/main (${SCAN_BASE:0:12}) no trae scripts/confidentiality-scan.sh con --pr-base."
  fi
  # Revisión de #1488 (P1-1): --pr-base solo conoce la lista estática de la base. Los nombres privados viven
  # en fuentes locales no versionadas (projects/, CLAUDE.local.md, TEAM.md, identity.md) y este merge local es
  # el único sitio donde se comprueban. La blocklist sale del generador de la BASE sobre esas fuentes.
  SCAN_BL=$(mktemp)
  if ! local_blocklist "$SCAN_BASE" "$ROOT" "$SCAN_BL"; then
    rm -f "$SCAN_TMP" "$SCAN_BL"
    merge_prep_fail "no se pudo generar la blocklist local con el generador de origin/main (${SCAN_BASE:0:12})."
  fi
  scan_rc=0
  scan_out=$(bash "$SCAN_TMP" --pr-base "$SCAN_BASE" --repo "$ROOT" --blocklist "$SCAN_BL" 2>&1) || scan_rc=$?
  rm -f "$SCAN_TMP" "$SCAN_BL"
  # PASS solo con código 0 Y el veredicto explícito del modo --pr-base (un escáner sin ese modo no lo emite).
  { (( scan_rc == 0 )) && grep -qxF "Confidentiality scan (PR): PASS" <<<"$scan_out"; } \
    || merge_prep_fail "el escaneo de confidencialidad (escáner de origin/main) de la cabeza $LOCAL_HEAD no dio CLEAN."
  PR_NUM=$(gh pr list -R "$REPO" --head "$BRANCH" --state open --json number --jq '.[0].number' 2>/dev/null || true)
  [[ "$PR_NUM" =~ ^[0-9]+$ ]] || merge_prep_fail "no hay un PR abierto para $BRANCH."
  echo "  PR #$PR_NUM, cabeza $LOCAL_HEAD."
  # SE-343 (revisión de seguridad de #1401, P1-1): un PR que cambia la raíz de
  # confianza del grant no se mergea nunca con --merge, traiga el grant que
  # traiga: lo mergea la operadora a mano. Dos fuentes, y basta una: el diff local
  # contra origin/main y los ficheros que GitHub lista para el PR. Si alguna no
  # se puede leer, no hay merge (fail-closed).
  SIGNERS_REL="config/operator-grant-signers"
  signers_rc=0
  git diff --quiet origin/main...HEAD -- "$SIGNERS_REL" 2>/dev/null || signers_rc=$?
  if ! PR_FILES=$(gh pr view "$PR_NUM" -R "$REPO" --json files -q '.files[].path' 2>/dev/null); then
    echo "ERROR: no se pudo leer de GitHub la lista de ficheros del PR #$PR_NUM; no se mergea." >&2
    exit 1
  fi
  if (( signers_rc != 0 )) || grep -qxF "$SIGNERS_REL" <<<"$PR_FILES"; then
    if (( signers_rc > 1 )); then
      echo "ERROR: no se pudo comparar $SIGNERS_REL con origin/main (git diff exit $signers_rc); no se mergea." >&2
    else
      echo "ERROR: el PR #$PR_NUM modifica $SIGNERS_REL, la raíz de confianza del grant de merge." >&2
    fi
    echo "  Un PR que cambia los firmantes no se mergea con --merge: lo mergea la operadora a mano." >&2
    exit 1
  fi
  # SE-343: merge requires a valid operator grant signed for THIS PR.
  GRANT_RES="pr:$PR_NUM"
  # check --print-head devuelve el head_sha que firmó la operadora. Ese valor
  # (no la cabeza local) es el que se pasa a GitHub (--match-head-commit / sha):
  # GitHub rechaza el merge si la cabeza del PR no es la firmada, aunque la
  # comprobación local se hubiera falseado.
  SIGNED_HEAD=""
  grant_ok() {
    local h
    h="$(bash scripts/operator-grant.sh check --scope merge --resource "$GRANT_RES" --print-head 2>/dev/null)" || return 1
    [[ "$h" =~ ^[0-9a-f]{40}$ ]] || return 1
    # La segunda comprobación debe ver el mismo grant que la primera.
    [[ -z "$SIGNED_HEAD" || "$h" == "$SIGNED_HEAD" ]] || return 1
    SIGNED_HEAD="$h"
  }
  if ! grant_ok; then
    echo "ERROR: merge requires a vigente operator grant for $GRANT_RES." >&2
    echo "  El grant se firma para un PR que ya existe: pide la firma para $GRANT_RES" >&2
    echo "  (operator-grant.sh grant --scope merge --resource $GRANT_RES --context \"...\"), la operadora" >&2
    echo "  la firma y se vuelve a ejecutar push-pr.sh --merge. Sin grant, el PR queda en Draft." >&2
    exit 1
  fi
  if [[ "$SIGNED_HEAD" != "$LOCAL_HEAD" ]]; then
    echo "ERROR: el grant de $GRANT_RES firma la cabeza $SIGNED_HEAD, no la actual $LOCAL_HEAD; no se mergea." >&2
    echo "  Pide un grant nuevo para la cabeza actual." >&2
    exit 1
  fi
  echo "  operator grant 'merge' vigente. Merge autorizado."
  # SE-362: gradación de riesgo — tier 3/4 requiere review humana explícita.
  # (Un grant 'merge' no basta para cambios irreversibles/críticos.)
  CHANGED_FILES=$(git diff --name-only origin/main...HEAD 2>/dev/null || git diff --name-only HEAD~1 2>/dev/null || true)
  if [[ -n "$CHANGED_FILES" ]] && [[ -f "scripts/risk-tier.py" ]]; then
    TIER_JSON=$(python3 scripts/risk-tier.py --diff "$CHANGED_FILES" --json 2>/dev/null || echo '{"tier":3}')
    RISK_TIER=$(echo "$TIER_JSON" | python3 -c "import sys,json;print(json.load(sys.stdin).get('tier',3))" 2>/dev/null || echo 3)
    if [[ "$RISK_TIER" -ge 3 ]]; then
      echo "ERROR: cambio tier $RISK_TIER (irreversible/crítico) requiere review humana explícita (SE-362)." >&2
      echo "  El grant 'merge' no es suficiente. Abrir PR Draft y esperar aprobación humana." >&2
      exit 1
    fi
    echo "  risk-tier: $RISK_TIER (auto-merge permitido)."
  fi
  # SE-387 C/F5 — reservation SOLO tras pasar grant y risk-tier:
  # una operación correctamente rechazada nunca deja reservation "reserved".
  PR_NUM_RES="$PR_NUM"
  # Mismo directorio que f5-state.sh (SAVIA_RESERVATIONS); f5-state lo crea.
  RES_DIR="${SAVIA_RESERVATIONS:-$HOME/.savia/reservations}"
  bash "$ROOT/scripts/f5-state.sh" reserve pr.merge "$PR_NUM_RES" || exit 3
  echo "F5 reservation: pr.merge/$PR_NUM_RES"
  # SE-343: merge inmediato, nunca `gh pr merge --auto`. Un auto-merge
  # programado se ejecutaría al ponerse verde el CI aunque el grant se hubiera
  # revocado o caducado entretanto. El grant se vuelve a comprobar justo antes.
  grant_ok || { echo "ERROR: el grant de $GRANT_RES ya no es vigente (revocado o caducado); no se mergea." >&2; exit 1; }
  echo "  Merging..."
  if ! gh pr merge "$PR_NUM" -R "$REPO" --squash --match-head-commit "$SIGNED_HEAD" 2>&1 | tail -1; then
    echo "ERROR: el PR #$PR_NUM no se puede mergear ahora (CI pendiente o rojo, conflictos o reglas)." >&2
    echo "  El grant de $GRANT_RES no se ha gastado: vuelve a ejecutar push-pr.sh --merge con el CI en verde." >&2
    exit 1
  fi
  # SE-387 C/F5: merge SOLICITADO != efecto consumado; el close ocurrirá
  # cuando el estado real sea MERGED (retry permite completar desde submitted)
  bash "$ROOT/scripts/f5-state.sh" mark_submitted pr.merge "$PR_NUM"
  # Check if merge completed (for release step)
  PR_STATE=$(gh pr view "$PR_NUM" -R "$REPO" --json state -q .state 2>/dev/null || echo "")
  [[ "$PR_STATE" == "MERGED" ]] && MERGED=true
  # F5: cerrar reservation solo tras merge real; en fallo queda "reserved"
  # (crash-safe: retry tras crash permite completar; retry tras close => ALREADY_EXECUTED)
  if [[ "$MERGED" == "true" ]]; then
    bash "$ROOT/scripts/f5-state.sh" close pr.merge "$PR_NUM_RES" && echo "F5 receipt: pr.merge/$PR_NUM_RES closed"
  elif [[ -f "$RES_DIR/pr.merge__${PR_NUM_RES}.json" ]]; then
    echo "F5 PENDING/SUBMITTED: merge solicitado sin efecto consumado — reservation NO se cierra"
  fi
  # SE-343: consume the merge grant after a successful merge (one-shot; id spent).
  # Si consume falla (grant caducado entre medias, ledger no escribible), se
  # revoca: revoke apunta el id aunque ya no valide. Nunca se informa de un
  # consumo que no ocurrió.
  if $MERGED; then
    if bash scripts/operator-grant.sh consume --scope merge --resource "$GRANT_RES" >/dev/null 2>&1; then
      echo "  Merge grant consumed (one-shot)."
    elif bash scripts/operator-grant.sh revoke --scope merge >/dev/null 2>&1; then
      echo "WARNING: merge hecho, pero el grant de $GRANT_RES no se pudo consumir; revocado en su lugar." >&2
    else
      echo "WARNING: merge hecho, pero el grant de $GRANT_RES NO se pudo gastar ni revocar." >&2
      echo "  Revócalo a mano: bash scripts/operator-grant.sh revoke --scope merge" >&2
    fi
  else
    # Merge pedido pero aún no consumado (p. ej. reglas de la rama): el grant no
    # se gasta aquí; sigue ligado a este repo y PR hasta caducar (TTL 6 h).
    echo "  Merge no confirmado todavía: el grant de $GRANT_RES no se ha gastado (caduca solo)."
  fi
fi

# ── Step 7: Release update (only after a confirmed merge) ───────────────
if $MERGED && command -v gh >/dev/null 2>&1; then
  echo -e "\n=== Step 7: Release ==="
  VERSION=$(grep -oP '## \[\K[0-9.]+' CHANGELOG.md | head -1)
  if [[ -n "$VERSION" ]]; then
    NOTES=$(sed -n "/^## \[$VERSION\]/,/^## \[/{ /^## \[$VERSION\]/d; /^## \[/d; p; }" CHANGELOG.md)
    if gh release view "v$VERSION" >/dev/null 2>&1; then
      gh release edit "v$VERSION" --notes "$NOTES" && echo "  Updated release v$VERSION."
    else
      gh release create "v$VERSION" --title "PM Workspace v$VERSION" --notes "$NOTES" --latest \
        && echo "  Created release v$VERSION."
    fi
  else echo "  No version in CHANGELOG.md, skipping release."; fi
fi

# Clean sentinel — pr-plan must be re-run for next PR
rm -f .pr-plan-ok
echo -e "\nDone."
