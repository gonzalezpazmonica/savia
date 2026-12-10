#!/usr/bin/env bash
# merge-sprint.sh — SE-433 v1: merges en serie bajo autorización humana previa y acotada.
#
#   review-register <pr> <informe>   registra una revisión (VERDICT: …) o un veredicto del juez (JUDGE: …, §2.7)
#   plan                             manifiesto: PRs abiertos con revisión APPROVE sobre su head actual
#   grant <manifest-digest>          emite el grant (regla «ask»: la operadora lo aprueba desde el frontend)
#   run                              ejecuta el sprint del grant vigente, en serie y en el orden del manifiesto (SE-500 S3)
#   status | stop | revoke | report | verify-ledger
#   policy-plan | policy-request | policy-verify   SE-512 S1: grant de política (scripts/merge-sprint-policy.py)
#
# Estado: ${MERGE_SPRINT_HOME:-$HOME/.savia/merge-sprint} (fuera del repo). Política: config/merge-sprint-policy.conf.
# Nunca: rebase, force-push, revert automático, tier 4 núcleo, reintento de CI.
# Salida de run: 0 terminado o parado (STOP manual, TTL, máximo, main no verde) · 5 anomalía o sprint ya parado
# (hace falta un grant nuevo) · 6 en pausa, un PR espera al juez (§2.7) · 3/4 sin grant, cerrojo o datos manipulados.
# Modo cola (apagado por defecto; MERGE_SPRINT_QUEUE=1 o merge_queue=1 en la política): cada PR autorizada entra en
# la cola de fusión de GitHub sobre su head revisado, en el orden del manifiesto, sin re-sincronizar; el ejecutor
# espera a que GitHub la fusione o la expulse. Grant, manifiesto, equivalencia, juez y ledger no cambian.
# Al salir, el trap saca de la cola lo que quede; si no lo consigue, exit 5 (dequeue_fallo) y reserva conservada.
# Límite: un kill -9 o la caída del host no ejecutan el trap y dejan PR en la cola sin vigilar. Tras una caída,
# revisar la cola de main en GitHub y sacar a mano las PR del sprint (o dejar que el siguiente run las reconcilie).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_MODE="${MERGE_SPRINT_TEST_MODE:-0}"
if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
  HOME_MS="${MERGE_SPRINT_HOME:-}"
  POLICY="${MERGE_SPRINT_POLICY:-$ROOT/config/merge-sprint-policy.conf}"
  REPO="${MERGE_SPRINT_REPO:-gonzalezpazmonica/savia}"
  ORCH="${MERGE_SPRINT_ORCHESTRATOR:-savia-orchestrator savia-orquestadora}"
  GITROOT="${MERGE_SPRINT_GIT_ROOT:-$ROOT}"
  BASE="${MERGE_SPRINT_BASE:-main}"
  RESYNC="${MERGE_SPRINT_RESYNC:-1}"
else
  # Production authority inputs come from this checkout and the canonical repository.
  # Environment values must not redirect policy, repository, base, or git operations.
  HOME_MS="$HOME/.savia/merge-sprint"
  POLICY="$ROOT/config/merge-sprint-policy.conf"
  REPO="gonzalezpazmonica/savia"
  ORCH="savia-orchestrator savia-orquestadora"
  GITROOT="$ROOT"
  BASE=main
  RESYNC=1
fi
if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then GH="${GH:-gh}"; else GH=gh; fi
if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
  JUDGE_MIN="${MERGE_SPRINT_JUDGE_MIN:-60}"
else
  JUDGE_MIN=60
fi
if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
  # In tests only, callers may supply a fixture after the temporary HOME_MS check above.
  DELEGATION_CONFIG="${MERGE_SPRINT_APPROVAL_POLICY:-$ROOT/config/merge-sprint-approval-policy.json}"
else
  # Approval authority is loaded only from this fixed, ignored installation file.
  # Environment variables cannot redirect the verifier to an agent-created repository/config.
  DELEGATION_CONFIG="$ROOT/config/merge-sprint-approval-policy.json"
  [[ -f "$DELEGATION_CONFIG" ]] || DELEGATION_CONFIG=""
fi
DELEGATED=0; DELEGATION_JSON=""; DELEGATION_ID=""; DELEGATION_REF=""; DELEGATION_LIMIT=0

die() { echo "merge-sprint: $*" >&2; exit "${2:-1}"; }
is_orch() { [[ " $ORCH " == *" $1 "* ]]; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
sha() { sha256sum | cut -d' ' -f1; }
case "$TEST_MODE" in
  0|1|2)
    if [[ "$TEST_MODE" == 0 && -n "${MERGE_SPRINT_HOME:-}" ]]; then
      # A caller may isolate state without entering fixture mode only under a validated temporary directory.
      TEST_HOME="$MERGE_SPRINT_HOME"
    elif [[ "$TEST_MODE" != 0 ]]; then
      TEST_HOME="${MERGE_SPRINT_HOME:-}"
    else
      TEST_HOME=""
    fi
    if [[ -n "$TEST_HOME" ]]; then
    [[ -n "${MERGE_SPRINT_HOME:-}" ]] || die "modo de prueba requiere MERGE_SPRINT_HOME temporal explícito" 3
    python3 - "$TEST_HOME" "${TMPDIR:-/tmp}" <<'PY' || die "modo de prueba requiere MERGE_SPRINT_HOME temporal explícito" 3
from pathlib import Path
import sys
try:
    home=Path(sys.argv[1])
    tmp=Path(sys.argv[2]).resolve(strict=True)
    user_home=Path.home().resolve(strict=True)
    resolved=home.resolve(strict=False)
    resolved.relative_to(tmp)
    try: resolved.relative_to(user_home)
    except ValueError: pass
    else: raise ValueError("temporary state must stay outside the real home")
    if not home.is_absolute() or resolved == tmp: raise ValueError("home must be a child of TMPDIR")
except Exception:
    sys.exit(1)
PY
      HOME_MS="$TEST_HOME"
    elif [[ "$TEST_MODE" != 0 ]]; then
      die "modo de prueba requiere MERGE_SPRINT_HOME temporal explícito" 3
    fi
    case "${1:-}" in
      plan|run|external-review|external-check|policy-*) NEED_FAKE_GH=1 ;;
      *) NEED_FAKE_GH=0 ;;
    esac
    if [[ "$TEST_MODE" == 2 && "$NEED_FAKE_GH" == 1 ]]; then
      python3 - "${GH:-gh}" "${TMPDIR:-/tmp}" <<'PY' || die "modo fixture requiere GH falso bajo TMPDIR" 3
from pathlib import Path
import hashlib,shutil,sys
p=Path(sys.argv[1])
found=Path(shutil.which(str(p)) or p)
resolved=found.resolve(strict=False)
tmp=Path(sys.argv[2]).resolve(strict=True)
try: resolved.relative_to(tmp)
except Exception: sys.exit(1)
if not resolved.is_file() or found.is_symlink(): sys.exit(1)
data=resolved.read_bytes()
if not data.startswith(b"#!"): sys.exit(1)   # un binario (ELF) no es un gh falso
import os
dig=hashlib.sha256(data).digest()
for d in os.environ.get("PATH","").split(os.pathsep):   # copia del contenido de cualquier gh del PATH que viva fuera de TMPDIR
    c=Path(d or ".")/"gh"
    try:
        r=c.resolve(strict=True)
        if not r.is_file(): continue
        try: r.relative_to(tmp); continue
        except ValueError: pass
        if hashlib.sha256(r.read_bytes()).digest()==dig: sys.exit(1)
    except OSError: continue
PY
    fi
    ;;
  *) die "MERGE_SPRINT_TEST_MODE inválido: use 0, 1 o 2" 3 ;;
esac
REG="$HOME_MS/reviews.jsonl"; JREG="$HOME_MS/judge.jsonl"; EREG="$HOME_MS/external.jsonl"; LEDGER="$HOME_MS/ledger.jsonl"; GRANT="$HOME_MS/grant.json"
STOPF="$HOME_MS/STOP"; MANIFEST="$HOME_MS/manifest.json"
mkdir -p "$HOME_MS" && chmod 700 "$HOME_MS"
if [[ "$TEST_MODE" == 2 && "${NEED_FAKE_GH:-0}" == 1 ]]; then
  # El gh de prueba corre con entorno mínimo (env -i + lista de permitidos): sin tokens, sin HOME real, sin gh en el PATH.
  SAFEBIN="$HOME_MS/safe-bin"
  if [[ ! -x "$SAFEBIN/.ready" ]]; then   # construcción atómica: otro run concurrente nunca ve el directorio a medias
    SB_TMP=$(mktemp -d "$HOME_MS/safe-bin.XXXXXX")
    for t in bash sh env cat dirname basename sha256sum date sort awk sed grep egrep tr cut head tail printf echo wc mkdir cp mv ls ln touch tee uniq paste xargs find readlink realpath mktemp sleep true false test stat python3 jq git diff comm id uname hostname expr flock timeout kill rm rmdir chmod ps pgrep nohup setsid od base64 gzip tar cmp yes seq nl rev fold gpg gpgconf gpg-agent gpg-connect-agent; do
      tp=$(PATH="/usr/local/bin:/usr/bin:/bin" command -v "$t" 2>/dev/null) && [[ "$tp" == /* ]] && ln -sf "$tp" "$SB_TMP/$t"
    done
    : > "$SB_TMP/.ready"; chmod +x "$SB_TMP/.ready"
    mv -T "$SB_TMP" "$SAFEBIN" 2>/dev/null || find "$SB_TMP" -delete
  fi
  GH_INNER=$(python3 -c 'import shutil,sys;from pathlib import Path;print(Path(shutil.which(sys.argv[1]) or sys.argv[1]).resolve())' "$GH")
  {
    printf '#!%s\n' "$SAFEBIN/bash"
    mkdir -p "$SAFEBIN/home"
    printf 'a=(HOME=%q PATH=%q)\n' "$SAFEBIN/home" "$SAFEBIN"
    printf '%s\n' 'while IFS= read -r n; do case "$n" in HOME|PATH) continue;; GH_FLIP_*|GH_TIER4*|GH_RENAME|GH_MISSING_PREVIOUS) ;; GH_*|GITHUB_*|XDG_*|SSH_*|AWS_*|ANTHROPIC_*|OPENAI_*|*TOKEN*|*SECRET*|*PASSWORD*|*PASSWD*|*CREDENTIAL*|*API_KEY*) continue;; esac; a+=("$n=${!n}"); done < <(compgen -e)'
    printf 'exec %q -i "${a[@]}" %q "$@"\n' "$SAFEBIN/env" "$GH_INNER"
  } > "$SAFEBIN/gh-sandbox"
  chmod 700 "$SAFEBIN/gh-sandbox"
  GH="$SAFEBIN/gh-sandbox"
fi

policy() {  # policy <clave> → valor; fail-closed si falta el fichero o la clave
  [[ -f "$POLICY" ]] || die "política ausente: $POLICY" 2
  local v; v=$(awk -F'=' -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; exit}' "$POLICY")
  [[ -n "$v" ]] || die "política sin '$1'" 2
  echo "$v"
}

policy_optional() {  # policy_optional <clave> → valor vacío si el campo todavía no está fijado
  [[ -f "$POLICY" ]] || die "política ausente: $POLICY" 2
  awk -F'=' -v k="$1" '$1==k {sub(/^[^=]*=/,""); print; found=1; exit} END {if (!found) print ""}' "$POLICY"
}

main_policy_digest() {  # el pin de delegación solo procede del ref de autoridad actualizado, nunca del worktree
  local value
  value=$(git -C "$GITROOT" show "origin/main:config/merge-sprint-policy.conf" 2>/dev/null) || return 1
  awk -F= '$1=="delegation_policy_sha256" {sub(/^[^=]*=/,""); print; found++} END {if (found != 1) exit 1}' <<<"$value"
}

delegation_digest_guard() {  # compara el pin del manifiesto con origin/main antes de ejecutar y de cada merge
  local pinned current
  pinned=$(python3 - "$MANIFEST" <<'PY'
import json,sys
try:
    value=json.load(open(sys.argv[1])).get("delegation_policy_sha256")
    if not isinstance(value,str): raise ValueError()
    print(value)
except Exception:
    sys.exit(1)
PY
  ) || return 1
  if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
    current=$(policy_optional delegation_policy_sha256) || return 1
  else
    git -C "$GITROOT" fetch -q origin 2>/dev/null || return 1
    current=$(main_policy_digest) || return 1
  fi
  [[ "$pinned" == "$current" ]]
}

delegation_policy_enabled() {  # activa solo con digest versionado y coincidencia byte a byte
  local expected actual
  if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
    expected=$(policy_optional delegation_policy_sha256) || die "no se pudo leer delegation_policy_sha256" 2
  else
    expected=$(main_policy_digest) || die "no se pudo leer delegation_policy_sha256 desde origin/main" 2
  fi
  [[ -n "$expected" ]] || return 1
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || die "delegation_policy_sha256 inválido" 3
  [[ -n "$DELEGATION_CONFIG" && -r "$DELEGATION_CONFIG" ]] || die "digest de delegación fijado pero falta la política SE-488" 3
  actual=$(sha256sum -- "$DELEGATION_CONFIG") || die "no se pudo leer la política SE-488" 3
  actual=${actual%% *}
  [[ "$actual" == "$expected" ]] || die "digest de política SE-488 distinto del fijado" 3
  return 0
}

queue_mode() {  # 0 si el modo cola está activo; la variable manda sobre la política; fail-closed ante otro valor
  local v=""
  [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]] && v="${MERGE_SPRINT_QUEUE:-}"
  if [[ -z "$v" ]]; then
    [[ -f "$POLICY" ]] || die "política ausente: $POLICY" 2
    v=$(awk -F'=' '$1=="merge_queue" {sub(/^[^=]*=/,""); print; exit}' "$POLICY"); v="${v:-0}"
  fi
  case "$v" in 1) return 0 ;; 0) return 1 ;; *) die "merge_queue inválido: '$v' (0 o 1)" 2 ;; esac
}

chain_append() {  # chain_append <fichero> <json-sin-prev> → añade {"prev":…} encadenado, bajo cerrojo exclusivo
  local f="$1" body="$2"
  (
    flock -x 8 || exit 1   # sin cerrojo, dos escritores concurrentes rompen la cadena (prev duplicado)
    local prev="genesis"
    [[ -s "$f" ]] && prev=$(tail -1 "$f" | sha)
    python3 -c 'import json,sys; d=json.loads(sys.argv[1]); d["prev"]=sys.argv[2]; print(json.dumps(d,sort_keys=True,separators=(",",":")))' "$body" "$prev" >> "$f"
  ) 8>"$f.lock"
}

verify_chain() {  # verify_chain <fichero> → 0 íntegro
  local f="$1" prev="genesis" line
  [[ -s "$f" ]] || return 0
  while IFS= read -r line; do
    [[ "$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("prev",""))' "$line")" == "$prev" ]] || return 1
    prev=$(printf '%s\n' "$line" | sha)
  done < "$f"
}

ledger() { chain_append "$LEDGER" "$(python3 -c 'import json,sys; print(json.dumps(dict(a.split("=",1) for a in sys.argv[1:])))' "ts=$(now)" "$@")"; }

parse_verdict() {  # parse_verdict <primera línea> → imprime "verdict pr sha role tier reviewer author" o falla
  python3 - "$1" <<'PY'
import re, sys
m = re.fullmatch(r"VERDICT: (APPROVE|HOLD) pr=(\d+) sha=([0-9a-f]{40}) role=(correctness|security) tier=([1-4]) "
                 r"reviewer=([A-Za-z0-9._-]+) author=([A-Za-z0-9._-]+) p0=(\d+) p1=(\d+) p2=(\d+) p2_blocking=(\d+)",
                 sys.argv[1], re.ASCII)   # S-MS1: identificadores con lista blanca cerrada; nada que inyectar
if not m: sys.exit(1)
v, pr, sha, role, tier, rv, au, p0, p1, p2, p2b = m.groups()
if v == "APPROVE" and (int(p0) or int(p1) or int(p2b)): v = "HOLD"
print(v, pr, sha, role, tier, rv, au)
PY
}

cmd_review_register() {
  local pr="$1" file="$2"
  [[ -f "$file" ]] || die "informe inexistente: $file"
  [[ "$pr" =~ ^[0-9]+$ ]] || die "pr inválido: $pr" 3
  [[ "$(head -c 9 "$file")" != "EXTERNAL:" ]] || die "EXTERNAL no se acepta por review-register" 3
  if [[ "$(head -c 6 "$file")" == "JUDGE:" ]]; then
    # Veredicto del juez de cambios (§2.7): se registra tal cual; run lo valida y, si no es válido, para.
    local copy="$HOME_MS/judge/$pr-$(sha < "$file" | cut -c1-12).verdict.md"
    mkdir -p "$HOME_MS/judge"; cp "$file" "$copy"; chmod 600 "$copy"
    chain_append "$JREG" "$(python3 -c 'import json,sys,time; print(json.dumps({"ts":sys.argv[1],"ts_epoch":int(time.time()),"pr":int(sys.argv[2]),"file":sys.argv[3],"hash":sys.argv[4]}))' \
      "$(now)" "$pr" "$copy" "$(sha < "$copy")")" || die "no se pudo escribir el registro de jueces" 4
    echo "veredicto de juez registrado: #$pr"; return 0
  fi
  local parsed; parsed=$(parse_verdict "$(head -1 "$file")") || die "primera línea sin gramática VERDICT válida" 3
  read -r v p s role tier rv au <<<"$parsed"
  [[ "$p" == "$pr" ]] || die "pr del veredicto ($p) ≠ $pr" 3
  [[ "$rv" != "$au" ]] && ! is_orch "$rv" || die "revisor no independiente ($rv)" 3
  local copy="$HOME_MS/reviews/$pr-$s-$role-$(sha < "$file" | cut -c1-12).md"
  mkdir -p "$HOME_MS/reviews"; cp "$file" "$copy"; chmod 600 "$copy"
  # S-MS1: la línea se codifica con json.dumps (nunca printf) y un fallo de escritura no se anuncia como éxito.
  local body
  body=$(python3 -c 'import json,sys; a=sys.argv[1:]; print(json.dumps({"ts":a[0],"pr":int(a[1]),"sha":a[2],"role":a[3],"tier":int(a[4]),"verdict":a[5],"reviewer":a[6],"author":a[7],"file":a[8],"hash":a[9]}))' \
    "$(now)" "$pr" "$s" "$role" "$tier" "$v" "$rv" "$au" "$copy" "$(sha < "$copy")") || die "no se pudo codificar la revisión" 4
  chain_append "$REG" "$body" || die "no se pudo escribir el registro de revisiones; nada registrado" 4
  echo "registrada: #$pr $role $v sobre ${s:0:8}"
}

reviews_ok() {  # reviews_ok <pr> <sha> <tier> → 0 si hay APPROVE suficientes y ningún HOLD para (pr,sha), con hashes intactos
  python3 - "$REG" "$1" "$2" "$3" <<'PY'
import hashlib, json, sys
reg, pr, sha, tier = sys.argv[1], int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
roles, hold = set(), False
try: lines = open(reg).read().splitlines()
except FileNotFoundError: sys.exit(1)
for l in lines:
    d = json.loads(l)
    if d["pr"] != pr or d["sha"] != sha: continue
    try: h = hashlib.sha256(open(d["file"], "rb").read()).hexdigest()
    except OSError: sys.exit(1)
    if h != d["hash"]: sys.exit(1)
    if d["verdict"] != "APPROVE": hold = True
    else: roles.add(d["role"])
need = {"correctness"} | ({"security"} if tier >= 3 else set())
sys.exit(0 if not hold and need <= roles else 1)
PY
}

delegated_reviews_ok() {  # además exige revisores distintos para correctness y security en tier 3/4
  python3 - "$REG" "$1" "$2" "$3" "$ORCH" <<'PY'
import hashlib,json,sys
reg,pr,sha,tier,orch=sys.argv[1],int(sys.argv[2]),sys.argv[3],int(sys.argv[4]),sys.argv[5]
need=("correctness","security") if tier>=3 else ("correctness",)
orchestrators={x.lower() for x in orch.split()}
roles={}
try:
    for line in open(reg,encoding="utf-8"):
        d=json.loads(line)
        if d.get("pr")!=pr or d.get("sha")!=sha: continue
        if hashlib.sha256(open(d["file"],"rb").read()).hexdigest()!=d["hash"]: sys.exit(1)
        if d.get("verdict")!="APPROVE": sys.exit(1)
        reviewer,author=d.get("reviewer"),d.get("author")
        if not isinstance(reviewer,str) or not isinstance(author,str): sys.exit(1)
        reviewer,author=reviewer.lower(),author.lower()
        if reviewer==author or reviewer in orchestrators: sys.exit(1)
        roles.setdefault(d.get("role"),set()).add(reviewer)
    if any(not roles.get(r) for r in need): sys.exit(1)
    if len(need)>1 and not any(a!=b for a in roles[need[0]] for b in roles[need[1]]): sys.exit(1)
except Exception:
    sys.exit(1)
PY
}

hold_blocks() {  # hold_blocks <pr> <sha_usado> <cabeza_actual> → 0 si un HOLD retiene la PR (incidente #1642)
  # reviews_ok solo mira (pr, sha_usado): una cabeza equivalente posterior con HOLD pasaba con la APPROVE antigua.
  # Retiene: cualquier HOLD sobre la cabeza actual o sobre el sha usado; y cualquier otro HOLD de la PR que no
  # tenga detrás, en el registro, una APPROVE íntegra del mismo rol sobre el sha usado, siendo ese sha posterior
  # al retenido (no ancestro suyo: re-aprobar un sha antiguo equivalente no levanta nada, PR #1653 P1-1).
  # Un HOLD con el informe ilegible o alterado sigue reteniendo. Error, registro ausente o git dudoso: retiene.
  # Límites conocidos: el rol lo declara la revisora (mismo modelo de confianza que reviews_ok) y un HOLD
  # registrado entre esta comprobación y merge_at no se ve (ventana TOCTOU mínima, --match-head-commit acota).
  python3 - "$REG" "$1" "$2" "$3" "$GITROOT" <<'PY'
import hashlib, json, subprocess, sys
def intact(d):
    try: return hashlib.sha256(open(d["file"], "rb").read()).hexdigest() == d["hash"]
    except OSError: return False
def predates(a, b):  # True salvo que git confirme que a NO es ancestro de b (exit 1); igual o error: True
    try: return a == b or subprocess.run(["git", "-C", gitroot, "merge-base", "--is-ancestor", a, b],
                                         capture_output=True).returncode != 1
    except Exception: return True
try:   # cualquier excepción sale con 1 («libre»): todo error de argumentos o registro retiene (2)
    reg, pr, used, cur, gitroot = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
    entries = [json.loads(l) for l in open(reg).read().splitlines()]
    holds, approves = [], []
    for i, d in enumerate(entries):
        if d["pr"] != pr: continue
        if d["verdict"] != "APPROVE": holds.append((i, d["sha"], d["role"]))
        elif d["sha"] == used and intact(d): approves.append((i, d["role"]))
except Exception: sys.exit(2)
for i, s, role in holds:
    if s in (cur, used) or predates(used, s): sys.exit(0)
    if not any(j > i and r == role for j, r in approves): sys.exit(0)
sys.exit(1)
PY
  [[ $? -ne 1 ]]
}

gh_no_changes_requested() {  # gh_no_changes_requested <pr> <sha> → 0 si no hay CHANGES_REQUESTED vigente; API ilegible = rechazo
  local raw
  raw=$($GH api --paginate "repos/$REPO/pulls/$1/reviews" --jq '.[] | @json') || return 1
  python3 - "$2" "$raw" <<'PY'
import json,sys
sha,raw=sys.argv[1:]
try:
    reviews=[json.loads(line) for line in raw.splitlines() if line]
    latest={}
    for r in sorted(reviews,key=lambda x:x.get("submitted_at") or ""):
        login=(r.get("user") or {}).get("login")
        if not isinstance(login,str) or not isinstance(r.get("state"),str): raise ValueError("review malformed")
        latest[login.lower()]=r
    if any(r.get("state")=="CHANGES_REQUESTED" for r in latest.values()): sys.exit(1)
except Exception:
    sys.exit(2)
PY
}

pr_tier() {  # tier calculado por risk-tier.py sobre los ficheros del PR
  local rows result files
  if rows=$($GH api --paginate "repos/$REPO/pulls/$1/files" --jq '.[] | [if (.status=="renamed" and (.previous_filename|type)=="string") then "R100" elif .status=="renamed" then "?" elif .status=="added" then "A" elif .status=="removed" then "D" elif (.status=="modified" or .status=="changed") then "M" else "?" end, (if (.status=="renamed" or .status=="removed") then (.previous_filename // .filename) else .filename end), (if .status=="renamed" then .filename else "" end)] | @tsv' 2>/dev/null); then
    [[ -n "$rows" ]] || { echo 4; return; }
    result=$(python3 "$ROOT/scripts/risk-tier.py" --name-status "$rows" --base "origin/$BASE" --json 2>/dev/null) || { echo 4; return; }
    python3 -c 'import json,sys; print(json.load(sys.stdin).get("tier",4))' <<<"$result" 2>/dev/null || echo 4
    return
  fi
  # El diff omite previous_filename: un fallo de API no puede rebajar el riesgo.
  echo 4
}

pr_core() {  # true si alguna ruta nueva o antigua del PR está en el núcleo; error = fail-closed
  local rows
  if ! rows=$($GH api --paginate "repos/$REPO/pulls/$1/files" --jq '.[] | [if (.status=="renamed" and (.previous_filename|type)=="string") then "R100" elif .status=="renamed" then "?" elif .status=="added" then "A" elif .status=="removed" then "D" elif (.status=="modified" or .status=="changed") then "M" else "?" end, (if (.status=="renamed" or .status=="removed") then (.previous_filename // .filename) else .filename end), (if .status=="renamed" then .filename else "" end)] | @tsv' 2>/dev/null); then return 0; fi
  python3 - "$ROOT/scripts/risk-tier.py" "$rows" <<'PY'
import importlib.util, sys
spec=importlib.util.spec_from_file_location("risk_tier",sys.argv[1]); mod=importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
try:
    rows=[line.split("\t") for line in sys.argv[2].splitlines() if line]
    if not rows: raise ValueError("empty PR file list")
    for row in rows:
        if len(row)<2 or row[0] not in ("M","A","D","T","R100"): raise ValueError("malformed file row")
        if row[0]=="R100" and (len(row)<3 or not row[2]): raise ValueError("rename without previous filename")
        if mod.is_core(row[1]) or (len(row)>2 and row[2] and mod.is_core(row[2])): sys.exit(0)
except Exception: sys.exit(0)
sys.exit(1)
PY
}

pr_delegation_exclusion() {  # imprime núcleo_SE-362, excepción_SE-362 o vacío; entrada/API dudosa = excluida
  local rows
  if ! rows=$($GH api --paginate "repos/$REPO/pulls/$1/files" --jq '.[] | [if (.status=="renamed" and (.previous_filename|type)=="string") then "R100" elif .status=="renamed" then "?" elif .status=="added" then "A" elif .status=="removed" then "D" elif (.status=="modified" or .status=="changed") then "M" else "?" end, (if (.status=="renamed" or .status=="removed") then (.previous_filename // .filename) else .filename end), (if .status=="renamed" then .filename else "" end)] | @tsv' 2>/dev/null); then echo clasificacion_ilegible; return 0; fi
  python3 - "$ROOT/scripts/risk-tier.py" "$rows" <<'PY'
import importlib.util,sys
s=importlib.util.spec_from_file_location("risk_tier",sys.argv[1]); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
try:
    rows=[line.split("\t") for line in sys.argv[2].splitlines() if line]
    if not rows: raise ValueError("empty PR file list")
    paths=[]
    for r in rows:
        if len(r)<2 or r[0] not in ("M","A","D","T","R100"): raise ValueError("bad status")
        paths.extend([r[1]] + ([r[2]] if len(r)>2 and r[2] else []))
    if any(m.is_core(p) for p in paths): print("nucleo_SE-362")
    elif any(p.replace("\\","/").lower() in tuple(x.lower() for x in m.TIER_3_EXACT) for p in paths): print("excepcion_SE-362")
    else: print("")
except Exception:
    print("clasificacion_ilegible")
PY
}

human_ok() {  # human_ok <pr> <sha>: última revisión de una persona independiente con escritura
  python3 - "$GH" "$REPO" "$1" "$2" "$ORCH" <<'PY'
import json, subprocess, sys
gh, repo, pr, sha, orch=sys.argv[1:]
def call(*args):
    r=subprocess.run([gh,*args],capture_output=True,text=True)
    if r.returncode: raise RuntimeError("gh api failed")
    return json.loads(r.stdout)
try:
    detail=call("pr","view",pr,"-R",repo,"--json","author,headRefOid")
    if detail.get("headRefOid") != sha: sys.exit(1)
    author=detail["author"]["login"].lower()
    sprint=call("api","user")["login"].lower()
    orchestrators={x.lower() for x in orch.split()}
    raw=subprocess.run([gh,"api","--paginate",f"repos/{repo}/pulls/{pr}/reviews","--jq",".[] | @json"],capture_output=True,text=True)
    if raw.returncode: raise RuntimeError("gh reviews failed")
    reviews=[json.loads(line) for line in raw.stdout.splitlines() if line]
    if not isinstance(reviews,list): sys.exit(1)
    latest={}
    for review in reviews:
        login=(review.get("user") or {}).get("login")
        if login: latest[login.lower()]=review
    if any((r.get("commit_id") == sha and r.get("state") == "CHANGES_REQUESTED") for r in latest.values()): sys.exit(1)
    for login, review in latest.items():
        if login in (author,sprint) or login in orchestrators or review.get("commit_id") != sha or review.get("state") != "APPROVED": continue
        if call("api",f"users/{login}").get("type") != "User": continue
        perm=call("api",f"repos/{repo}/collaborators/{login}/permission").get("permission")
        if perm in ("write","maintain","admin"):
            print(review.get("id", "")); sys.exit(0)
except Exception as exc:
    print(f"merge-sprint: no se pudo validar aprobación humana: {exc}", file=sys.stderr)
sys.exit(1)
PY
}

ci_full() {  # ci_full <sha>: todos los check-runs de la cabeza deben terminar en success
  local checks; checks=$($GH api --paginate "repos/$REPO/commits/$1/check-runs" --jq '.check_runs[] | [.name,.status,.conclusion] | @tsv' 2>/dev/null) || return 1
  python3 - "$checks" <<'PY'
import sys
rows=[x.split("\t") for x in sys.argv[1].splitlines() if x]
sys.exit(0 if rows and all(len(r)==3 and r[1]=="completed" and r[2]=="success" for r in rows) else 1)
PY
}

external_ok() {  # external_ok <pr> <sha>: informe íntegro creado por external-review, APPROVE sin P0/P1/bloqueantes
  python3 - "$EREG" "$HOME_MS/external" "$1" "$2" "$(policy external_bin)" <<'PY'
import hashlib,json,os,sys
reg,root,pr,sha,configured_bin=sys.argv[1],sys.argv[2],int(sys.argv[3]),sys.argv[4],sys.argv[5]
try:
    prev="genesis"; found=[]
    for line in open(reg):
        d=json.loads(line)
        if d.get("prev") != prev: raise ValueError("broken chain")
        prev=hashlib.sha256(line.encode()).hexdigest()
        if d.get("pr") != pr or d.get("sha") != sha: continue
        report=os.path.realpath(d["report"])
        if os.path.commonpath([os.path.realpath(root),report]) != os.path.realpath(root): raise ValueError("report outside external dir")
        parent=os.path.dirname(report); name=os.path.basename(parent)
        if os.path.dirname(parent)!=os.path.realpath(root) or not name.startswith(f"{pr}-{sha}-"): raise ValueError("report outside subcommand directory layout")
        if os.stat(parent).st_mode & 0o777 != 0o700 or os.stat(report).st_mode & 0o777 != 0o600: raise ValueError("report permissions are not private")
        if not os.path.isfile(report) or hashlib.sha256(open(report,"rb").read()).hexdigest()!=d.get("report_sha256"): raise ValueError("report hash mismatch")
        prompt=os.path.join(parent,"prompt.txt")
        if not os.path.isfile(prompt) or os.stat(prompt).st_mode & 0o777 != 0o600 or hashlib.sha256(open(prompt,"rb").read()).hexdigest()!=d.get("prompt_sha256"): raise ValueError("prompt hash mismatch")
        doc=json.load(open(report))
        if doc.get("sha")!=sha or doc.get("pr")!=pr or doc.get("verdict")!=d.get("verdict"): raise ValueError("report mismatch")
        if doc.get("provider")!="codex-cli" or doc.get("reviewer")!="codex" or d.get("reviewer")!="codex": raise ValueError("wrong reviewer")
        version=d.get("cli_version",""); cli_bin=d.get("cli_bin","")
        if not isinstance(version,str) or not __import__("re").fullmatch(r"codex-cli[ \t]+[0-9]+(?:\.[0-9]+){1,2}",version): raise ValueError("not a configured Codex CLI version")
        if not isinstance(cli_bin,str) or not os.path.isabs(cli_bin) or os.path.realpath(cli_bin)!=os.path.realpath(configured_bin): raise ValueError("not the configured Codex CLI binary")
        findings=doc.get("findings")
        if not isinstance(findings,list): raise ValueError("invalid findings")
        counts={"P0":0,"P1":0,"P2":0}; blocking=0
        for f in findings:
            if not isinstance(f,dict) or set(f)!={"sev","file","line","text","blocking"} or f.get("sev") not in counts or type(f.get("line")) is not int or f["line"]<0 or not isinstance(f.get("file"),str) or not isinstance(f.get("text"),str) or type(f.get("blocking")) is not bool: raise ValueError("invalid finding")
            counts[f["sev"]]+=1
            if f["sev"]=="P2" and f["blocking"]: blocking+=1
        if (doc.get("p0"),doc.get("p1"),doc.get("p2"),doc.get("p2_blocking"))!=(counts["P0"],counts["P1"],counts["P2"],blocking): raise ValueError("finding counters mismatch")
        if doc.get("verdict")!="APPROVE" or any(type(doc.get(k)) is not int or doc.get(k)!=0 for k in ("p0","p1","p2_blocking")): raise ValueError("not approvable")
        found.append(d)
    sys.exit(0 if found and not any(d.get("verdict")!="APPROVE" for d in found) else 1)
except Exception: sys.exit(1)
PY
}

github_holds_clear() {  # bloquea si una revisión vigente de cualquier login pide cambios sobre el SHA exacto
  local reviews
  reviews=$($GH api --paginate "repos/$REPO/pulls/$1/reviews" --jq '.[] | @json' 2>/dev/null) || return 1
  python3 - "$1" "$2" "$reviews" <<'PY'
import json,sys
pr,sha,raw=int(sys.argv[1]),sys.argv[2],sys.argv[3]
try:
    latest={}
    for line in raw.splitlines():
        if not line: continue
        r=json.loads(line); login=(r.get("user") or {}).get("login")
        if login: latest[login.lower()]=r
    sys.exit(1 if any(r.get("commit_id")==sha and r.get("state")=="CHANGES_REQUESTED" for r in latest.values()) else 0)
except Exception: sys.exit(1)
PY
}

cmd_external_review() {  # external-review <pr>: solo Codex escribe informes externos
  local pr="$1" head tier bin model timeout_min today count work prompt diff last raw report rc start finish base_sha report_hash body template schema version session_id="unavailable" invalid=0 current_head
  [[ "$pr" =~ ^[0-9]+$ ]] || die "pr inválido" 3
  if [[ -n "${MERGE_SPRINT_EXTERNAL_BIN:-}" && "${MERGE_SPRINT_TEST_MODE:-0}" != 1 ]]; then
    die "MERGE_SPRINT_EXTERNAL_BIN requiere MERGE_SPRINT_TEST_MODE=1" 3
  fi
  head=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid) || die "no se pudo leer la cabeza" 4
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || die "SHA inválido" 4
  tier=$(pr_tier "$pr"); [[ "$tier" == 4 ]] || die "external-review requiere tier 4" 3
  pr_core "$pr" && die "external-review no revisa núcleo" 3
  reviews_ok "$pr" "$head" 4 || die "faltan APPROVE correctness/security sobre SHA exacto" 3
  ci_full "$head" || die "CI completa no está verde" 3
  verify_chain "$EREG" || die "registro externo manipulado" 4
  external_ok "$pr" "$head" && die "ya hay una aprobación externa válida para este SHA" 3
  exec 8>"$HOME_MS/external.lock"; flock -n 8 || die "otra revisión externa está en curso" 7
  today=$(date -u +%F)
  count=$(python3 - "$EREG" "$today" <<'PY'
import json,sys
try: print(sum(1 for l in open(sys.argv[1]) if json.loads(l).get("ts","").startswith(sys.argv[2])))
except FileNotFoundError: print(0)
PY
  )
  (( count < $(policy external_max_per_day) )) || { ledger event=EXTERNAL_SKIP pr="$pr" sha="$head" reason=quota; die "cuota diaria agotada" 7; }
  bin=$(policy external_bin); model=$(policy external_model); timeout_min=$(policy external_timeout_min)
  if [[ -n "${MERGE_SPRINT_EXTERNAL_BIN:-}" ]]; then
    [[ "${MERGE_SPRINT_TEST_MODE:-0}" == 1 ]] || die "MERGE_SPRINT_EXTERNAL_BIN requiere MERGE_SPRINT_TEST_MODE=1" 3
    bin="$MERGE_SPRINT_EXTERNAL_BIN"
  fi
  install_cmd='sudo install -o root -g root -m 0755 "$(command -v codex)" /usr/local/bin/codex'
  [[ -x "$bin" ]] || die "Codex debe estar instalado y ser ejecutable; instala o reinstala con: $install_cmd" 7
  if [[ "$TEST_MODE" != 1 ]]; then
    local owner
    owner=$(stat -c '%u' -- "$bin" 2>/dev/null) || die "no se pudo comprobar el propietario de Codex; instala o reinstala con: $install_cmd" 7
    [[ "$owner" == 0 ]] || die "Codex debe ser propiedad de root; instala o reinstala con: $install_cmd" 7
    version=$("$bin" --version 2>/dev/null) || die "no se pudo leer versión del CLI Codex" 7
    [[ "$version" =~ ^codex-cli[[:space:]] ]] || die "binario externo no es codex-cli" 7
    [[ "$bin" == /* ]] || die "external_bin debe ser una ruta absoluta" 7
  else
    version="codex-cli test-mode"
  fi
  mkdir -p "$HOME_MS/external"; chmod 700 "$HOME_MS/external"
  work=$(mktemp -d "$HOME_MS/external/.review-$pr-$head.XXXXXX") || die "no se pudo crear directorio de informe" 4
  chmod 700 "$work"
  base_sha=$(git -C "$GITROOT" rev-parse "origin/$BASE^{commit}" 2>/dev/null) || { safe_rm_rf "$HOME_MS/external" "$work"; die "sin base congelada" 4; }
  diff="$work/diff.patch"; prompt="$work/prompt.txt"; last="$work/last.json"; raw="$work/events.jsonl"; template="$work/review-prompt.md"; schema="$work/verdict.schema.json"
  git -C "$GITROOT" show "origin/main:config/merge-sprint-external/review-prompt.md" > "$template" || die "prompt externo no existe en origin/main" 4
  git -C "$GITROOT" show "origin/main:config/merge-sprint-external/verdict.schema.json" > "$schema" || die "esquema externo no existe en origin/main" 4
  $GH pr diff "$pr" -R "$REPO" --patch > "$diff" || { safe_rm_rf "$HOME_MS/external" "$work"; die "no se pudo obtener diff" 4; }
  current_head=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid) || { safe_rm_rf "$HOME_MS/external" "$work"; die "no se pudo volver a leer la cabeza tras el diff" 4; }
  [[ "$current_head" == "$head" ]] || { safe_rm_rf "$HOME_MS/external" "$work"; die "la cabeza de la PR cambió después de obtener el diff" 4; }
  sed -e "s/{{PR}}/$pr/g" -e "s/{{SHA}}/$head/g" -e "s/{{BASE_SHA}}/$base_sha/g" -e "s|{{DIFF_FILE}}|$diff|g" \
    "$template" > "$prompt" || { safe_rm_rf "$HOME_MS/external" "$work"; die "prompt no legible" 4; }
  start=$(date +%s)
  timeout "${timeout_min}m" "$bin" exec --json -m "$model" -s read-only -C "$ROOT" \
    -c project_doc_max_bytes=0 --output-schema "$schema" \
    -o "$last" - < "$prompt" > "$raw" 2> "$work/stderr.log"
  rc=$?; finish=$(date +%s)
  current_head=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid) || { safe_rm_rf "$HOME_MS/external" "$work"; die "no se pudo volver a leer la cabeza tras Codex" 4; }
  [[ "$current_head" == "$head" ]] || { safe_rm_rf "$HOME_MS/external" "$work"; die "la cabeza de la PR cambió durante la revisión" 4; }
  if (( rc == 0 )) && python3 - "$last" "$pr" "$head" <<'PY'
import json,sys
try:
 d=json.load(open(sys.argv[1])); assert set(d)=={"verdict","pr","sha","p0","p1","p2","p2_blocking","findings"}
 assert d["pr"]==int(sys.argv[2]) and d["sha"]==sys.argv[3]
 assert d["verdict"] in ("APPROVE","HOLD") and all(type(d[k]) is int and d[k]>=0 for k in ("p0","p1","p2","p2_blocking"))
 assert isinstance(d["findings"],list)
 counts={"P0":0,"P1":0,"P2":0}; blocking=0
 for f in d["findings"]:
  assert set(f)=={"sev","file","line","text","blocking"} and f["sev"] in ("P0","P1","P2") and type(f["line"]) is int and f["line"]>=0 and isinstance(f["file"],str) and isinstance(f["text"],str) and type(f["blocking"]) is bool
  counts[f["sev"]]+=1
  if f["sev"]=="P2" and f["blocking"]: blocking+=1
 if (d["p0"],d["p1"],d["p2"],d["p2_blocking"])!=(counts["P0"],counts["P1"],counts["P2"],blocking):
  d["verdict"]="INVALID"; json.dump(d,open(sys.argv[1],"w"),sort_keys=True)
except Exception: sys.exit(1)
PY
  then
    session_id=$(python3 - "$raw" <<'PY'
import json,sys
try:
 for line in open(sys.argv[1]):
  d=json.loads(line)
  if d.get("type")=="thread.started" and isinstance(d.get("thread_id"),str) and d["thread_id"]: print(d["thread_id"]); sys.exit(0)
except Exception: pass
sys.exit(1)
PY
    ) || rc=1
  else
    rc=1
    if python3 - "$last" <<'PY'
import json,sys
try: sys.exit(0 if json.load(open(sys.argv[1])).get("verdict")=="INVALID" else 1)
except Exception: sys.exit(1)
PY
    then invalid=1; rc=0; fi
  fi
  if (( rc != 0 )); then
    report="$work/report.json"
    python3 - "$report" "$pr" "$head" "$rc" "$start" "$finish" <<'PY'
import json,sys
json.dump({"pr":int(sys.argv[2]),"sha":sys.argv[3],"verdict":"HOLD","p0":0,"p1":0,"p2":0,"p2_blocking":1,"provider":"codex-cli","reviewer":"codex","error":"invalid or failed CLI output","exit":int(sys.argv[4])},open(sys.argv[1],"w"),sort_keys=True)
PY
  elif (( invalid )); then
    python3 - "$last" "$work/report.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); d["verdict"]="INVALID"; d["provider"]="codex-cli"; d["reviewer"]="codex"
json.dump(d,open(sys.argv[2],"w"),sort_keys=True)
PY
  else
    python3 - "$last" "$work/report.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]));
if d["verdict"]=="APPROVE" and (d["p0"]>0 or d["p1"]>0 or d["p2_blocking"]>0): d["verdict"]="HOLD"
d["provider"]="codex-cli"; d["reviewer"]="codex"; json.dump(d,open(sys.argv[2],"w"),sort_keys=True)
PY
  fi
  chmod 600 "$diff" "$prompt" "$raw" "$work/stderr.log" "$template" "$schema" "$work/report.json" || die "no se pudieron proteger los artefactos de revisión" 4
  [[ ! -e "$last" ]] || chmod 600 "$last" || die "no se pudo proteger el resultado del revisor" 4
  local final_dir; final_dir="$HOME_MS/external/$pr-$head-$(date +%s)"; mkdir -m 700 "$final_dir" || die "no se pudo crear el directorio final"
  mv "$diff" "$prompt" "$raw" "$template" "$schema" "$work/stderr.log" "$work/report.json" "$final_dir/" || die "no se pudieron conservar los artefactos"
  [[ ! -e "$last" ]] || mv "$last" "$final_dir/last.json" || die "no se pudo conservar el resultado del revisor"
  rmdir "$work" || die "directorio temporal de revisión no vacío"
  report="$final_dir/report.json"
  report_hash=$(sha < "$report")
  body=$(python3 - "$pr" "$head" "$report" "$report_hash" "$start" "$finish" "$session_id" "$version" "$model" "$bin" "$final_dir/prompt.txt" <<'PY'
import json,sys,datetime,hashlib
a=sys.argv[1:]; print(json.dumps({"ts":datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),"pr":int(a[0]),"sha":a[1],"verdict":json.load(open(a[2])).get("verdict"),"report":a[2],"report_sha256":a[3],"duration_s":int(a[5])-int(a[4]),"reviewer":"codex","session_id":a[6],"cli_version":a[7],"model":a[8],"cli_bin":a[9],"prompt_sha256":hashlib.sha256(open(a[10],"rb").read()).hexdigest(),"schema_sha256":hashlib.sha256(open(a[2].replace("report.json","verdict.schema.json"),"rb").read()).hexdigest()},sort_keys=True,separators=(",",":")))
PY
  ) || die "no se pudo codificar el informe" 4
  chain_append "$EREG" "$body" || die "no se pudo registrar el informe externo" 4
  python3 - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); print(f"external-review #{d['pr']} {d['sha'][:8]} {d['verdict']} p0={d['p0']} p1={d['p1']} p2={d['p2']}")
PY
}

tier4_gate() {  # tier4_gate <pr> <sha>: no core, third-party approval and full green CI
  pr_core "$1" && return 1
  github_holds_clear "$1" "$2" || return 1
  external_ok "$1" "$2" || return 1
  ci_full "$2"
}

blob_on_main() { git -C "$GITROOT" rev-parse -q --verify "origin/$BASE:$1" 2>/dev/null; }

required_live() {  # checks obligatorios vivos de la protección de base, uno por línea, ordenados
  $GH api "repos/$REPO/branches/$BASE/protection/required_status_checks" --jq '.contexts[]' 2>/dev/null | sort -u
}

pr_meta() {  # pr_meta <pr> → "base_ref head_repo reopens" o falla (fail-closed)
  local b r o
  b=$($GH pr view "$1" -R "$REPO" --json baseRefName --jq .baseRefName) && [[ -n "$b" ]] || return 1
  # Fork borrado: GitHub devuelve owner y nombre vacíos ("/"); sin repo de head no hay metadatos fiables.
  r=$($GH pr view "$1" -R "$REPO" --json headRepository,headRepositoryOwner --jq '.headRepositoryOwner.login+"/"+.headRepository.name') && [[ "$r" =~ ^[^/[:space:]]+/[^/[:space:]]+$ ]] || return 1
  o=$($GH api --paginate "repos/$REPO/issues/$1/events?per_page=100" --jq '[.[]|select(.event=="reopened")]|length') || return 1
  echo "$b $r $(awk '{s+=$1} END {print s+0}' <<<"$o")"
}

reviewed_shas() {  # reviewed_shas <pr> → shas con revisión registrada, del más reciente al más antiguo
  [[ -f "$REG" ]] || return 0
  python3 -c 'import json,sys
seen=[]
for l in reversed(open(sys.argv[1]).read().splitlines()):
    d=json.loads(l)
    if d["pr"]==int(sys.argv[2]) and d["sha"] not in seen: seen.append(d["sha"])
print(" ".join(seen))' "$REG" "$1"
}

clean_labels() {  # borra etiquetas merge-sprint:* de sprints muertos (kill -9 no ejecuta el trap); nunca con un run en curso
  ( flock -n 9 || exit 0
    local keep="" l
    [[ -f "$GRANT" ]] && keep="merge-sprint:$(grant_field digest | cut -c1-12)"
    # Una etiqueta por línea, sin partir en palabras ni expandir comodines: «merge-sprint:x bug» no borra «bug».
    while IFS= read -r l; do
      [[ "$l" =~ ^merge-sprint:[0-9a-f]{12}$ && "$l" != "$keep" ]] || continue
      $GH label delete "$l" -R "$REPO" --yes >/dev/null 2>&1 && ledger event=LABEL_CLEAN label="$l"
    done < <($GH label list -R "$REPO" --search merge-sprint: --limit 200 --json name --jq '.[].name' 2>/dev/null) ) 9>"$HOME_MS/run.lock"
}

pr_refs() {  # pr_refs <pr> <H0> → ids SE-NNN referenciados (JSON) desde H0: commits, .pr-summary.md y rama; [] si falla
  local br; br=$($GH pr view "$1" -R "$REPO" --json headRefName --jq .headRefName 2>/dev/null)
  python3 "$RESOLVER" refs --repo "$GITROOT" --head "$2" --base-ref "origin/$BASE" --branch "$br" 2>/dev/null || echo '[]'
}

plan_order() {  # plan_order <prs-json> → {"order":[…],"collisions":[{pr,with,files}],"warnings":[…]} (SE-500 S3)
  # Heurística por pares: git merge-tree entre los heads revisados, sin registros ni derivados (DERIVED_RE y D).
  # No decide nada en run (resync y la equivalencia siguen decidiendo): solo ordena y avisa antes del grant.
  # Orden: un conjunto sin choques entre sí por voraz (grado ascendente y luego número), después el resto ascendente.
  python3 - "$GITROOT" "$1" "$DERIVED_RE" "$REGISTRY_RE" "$(printf '%s\n' "${DERIVED_PATHS[@]}")" <<'PY'
import json, re, subprocess, sys
root, prs, derived, registry, dlist = sys.argv[1:6]
prs = sorted(json.loads(prs), key=lambda p: p["pr"])
dpaths = [d for d in dlist.splitlines() if d]
def admin(p):
    return bool(re.search(derived, p) or re.search(registry, p)
                or any(p.startswith(d) if d.endswith("/") else p == d for d in dpaths))
def has(sha):
    return subprocess.run(["git", "-C", root, "cat-file", "-e", sha + "^{commit}"], capture_output=True).returncode == 0
nums = [p["pr"] for p in prs]
adj = {n: set() for n in nums}
collisions, warnings = [], []
for i, a in enumerate(prs):
    for b in prs[i + 1:]:
        pair = "#%d y #%d" % (a["pr"], b["pr"])
        if not (has(a["head"]) and has(b["head"])):
            warnings.append(pair + ": colisión no calculable (head ausente del repo)"); continue
        r = subprocess.run(["git", "-C", root, "merge-tree", "--write-tree", "--name-only", "--no-messages", a["head"], b["head"]],
                           capture_output=True, text=True)
        if r.returncode not in (0, 1):
            warnings.append(pair + ": colisión no calculable (merge-tree falló)"); continue
        conflict = sorted({f for f in r.stdout.splitlines()[1:] if f and not admin(f)}) if r.returncode == 1 else []
        if conflict:
            collisions.append({"pr": a["pr"], "with": b["pr"], "files": conflict})
            adj[a["pr"]].add(b["pr"]); adj[b["pr"]].add(a["pr"])
        overlap = sorted((set(a["files"]) & set(b["files"])) - set(conflict))
        overlap = [f for f in overlap if not admin(f)]
        if overlap:
            warnings.append("#%d solapa con #%d en %s (sin conflicto previsto)" % (a["pr"], b["pr"], ", ".join(overlap)))
chosen = []
for n in sorted(nums, key=lambda n: (len(adj[n]), n)):
    if not adj[n] & set(chosen): chosen.append(n)
order = chosen + sorted(n for n in nums if n not in chosen)
print(json.dumps({"order": order, "collisions": collisions, "warnings": warnings}, sort_keys=True))
PY
}

cmd_plan() {
  verify_chain "$REG" || die "registro de revisiones manipulado" 4
  verify_chain "$EREG" || die "registro externo manipulado" 4
  local policy_digest
  if [[ "$TEST_MODE" == 1 || "$TEST_MODE" == 2 ]]; then
    policy_digest=$(policy_optional delegation_policy_sha256) || die "no se pudo leer delegation_policy_sha256" 2
  else
    git -C "$GITROOT" fetch -q origin 2>/dev/null || die "no se pudo actualizar origin/main" 4
    policy_digest=$(main_policy_digest) || die "no se pudo leer delegation_policy_sha256 desde origin/main" 4
  fi
  if delegation_policy_enabled; then
    DELEGATION_JSON=$(delegation_check) || die "delegación SE-488 no verificable: $DELEGATION_JSON" 3
    DELEGATED=1; delegation_load_fields || die "recibo de delegación mal formado" 3
  fi
  clean_labels
  local max_prs allowed; max_prs=$(policy max_prs) || exit 2; allowed=$(policy allowed_tiers) || exit 2
  (( DELEGATED == 0 )) || allowed="1,2,3,4"
  # Código congelado (SE-500 S2): el commit de main y el blob del resolutor entran en el manifiesto y en el digest;
  # la equivalencia de este plan ya regenera derivados con ese mismo commit.
  local mc rsb
  mc=$(git -C "$GITROOT" rev-parse -q --verify "origin/$BASE^{commit}") || die "sin origin/$BASE" 4
  rsb=$(blob_on_main scripts/merge-registry-resolve.py) || die "sin scripts/merge-registry-resolve.py en origin/$BASE" 4
  frozen_extract "$mc" plan || die "código congelado ilegible ($mc)" 4
  # La equivalencia del plan usa el mismo resolutor que verificará run: el de main congelado, no la copia local.
  RESOLVER="$FROZEN_SRC/scripts/merge-registry-resolve.py"
  [[ "$(git hash-object "$RESOLVER" 2>/dev/null)" == "$rsb" ]] || die "resolutor congelado ilegible ($mc)" 4
  local out="[]" n head tier refs
  for n in $($GH pr list -R "$REPO" --state open --limit 200 --json number --jq '[.[].number]|sort|.[]'); do
    head=$($GH pr view "$n" -R "$REPO" --json headRefOid --jq .headRefOid)
    local cur_head="$head"
    tier=$(pr_tier "$n")
    [[ ",$allowed," == *",$tier,"* ]] || continue
    local third_party=""
    if (( DELEGATED )); then
      local exclusion; exclusion=$(pr_delegation_exclusion "$n")
      [[ -z "$exclusion" ]] || { echo "excluida PR $n: $exclusion" >&2; continue; }
    fi
    if (( tier == 4 )); then
      pr_core "$n" && { echo "excluida PR $n: tier_4_nucleo" >&2; continue; }
    fi
    # El workflow remoto integra main en las ramas tras cada merge: si el head actual no tiene revisión
    # propia, vale la revisión más reciente cuyo sha sea equivalente al head (§2.6). El manifiesto lleva
    # el sha revisado; run vuelve a exigir la equivalencia con el head de ese momento.
    local review_gate=reviews_ok; (( DELEGATED == 0 )) || review_gate=delegated_reviews_ok
    if ! "$review_gate" "$n" "$head" "$tier"; then
      local cand found="" rev=0
      for cand in $(reviewed_shas "$n"); do
        "$review_gate" "$n" "$cand" "$tier" || continue
        rev=1
        head_equivalent "$cand" "$head" "$(pr_refs "$n" "$cand")" && { found="$cand"; break; }
      done
      if [[ -z "$found" ]]; then
        if (( rev )); then echo "excluida PR $n: la cabeza actual no es equivalente a ninguna revisión válida" >&2
        else echo "excluida PR $n: sin revisión válida" >&2; fi
        continue
      fi
      head="$found"
    fi
    # Incidente #1642: la revisión usada no basta si hay un HOLD sobre la cabeza actual o posterior a ella.
    if hold_blocks "$n" "$head" "$cur_head"; then
      echo "excluida PR $n: HOLD registrado sobre la cabeza actual o posterior a la revisión usada" >&2; continue
    fi
    if (( tier == 4 )); then
      external_ok "$n" "$head" || { echo "excluida PR $n: falta APPROVE de Codex sobre SHA exacto" >&2; continue; }
      third_party="codex:$(python3 - "$EREG" "$n" "$head" <<'PY'
import json,sys
for l in reversed(open(sys.argv[1]).read().splitlines()):
 d=json.loads(l)
 if d.get("pr")==int(sys.argv[2]) and d.get("sha")==sys.argv[3] and d.get("verdict")=="APPROVE": print(d.get("report_sha256","")); break
PY
)"
      ci_full "$head" || { echo "excluida PR $n: CI completa no está verde" >&2; continue; }
    fi
    local meta files; meta=$(pr_meta "$n") || continue
    # Los checks congelados son los de $BASE: un PR hacia otra rama no los tiene, no entra al manifiesto.
    [[ "${meta%% *}" == "$BASE" ]] || continue
    files=$($GH pr diff "$n" -R "$REPO" --name-only 2>/dev/null) && [[ -n "$files" ]] || continue
    refs=$(pr_refs "$n" "$head")
    out=$(python3 -c 'import json,sys; a=json.loads(sys.argv[1]); b,r,o=sys.argv[5].split(); a.append({"pr":int(sys.argv[2]),"head":sys.argv[3],"tier":int(sys.argv[4]),"base_ref":b,"head_repo":r,"reopens":int(o),"files":sorted(sys.argv[6].split()),"refs":json.loads(sys.argv[7]),"third_party":sys.argv[8] or None}); print(json.dumps(a))' "$out" "$n" "$head" "$tier" "$meta" "$files" "$refs" "$third_party")
  done
  # Blobs del ejecutor y del clasificador en origin/<base> y checks obligatorios de la protección (§2.2).
  local rb cb fb req
  rb=$(blob_on_main scripts/merge-sprint.sh) || die "sin scripts/merge-sprint.sh en origin/$BASE" 4
  cb=$(blob_on_main scripts/risk-tier.py) || die "sin scripts/risk-tier.py en origin/$BASE" 4
  fb=$(blob_on_main scripts/f5-state.sh) || die "sin scripts/f5-state.sh en origin/$BASE" 4   # decide reconciliar o merge_externo
  req=$(required_live)
  [[ -n "$req" ]] || die "la protección de $BASE no declara checks obligatorios" 4
  # SE-500 S3: orden y colisiones previstas sobre las candidatas que entran (tras el máximo), en el digest.
  local ord; ord=$(plan_order "$(python3 -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1])[:int(sys.argv[2])]))' "$out" "$max_prs")") \
    || die "no se pudo calcular el orden del plan" 4
  python3 -c 'import json,sys; a=json.loads(sys.argv[1])[:int(sys.argv[2])]; o=json.loads(sys.argv[11])
print(json.dumps({"repo":sys.argv[3],"base":sys.argv[4],"runner_blob":sys.argv[5],"classifier_blob":sys.argv[6],
 "f5_blob":sys.argv[8],"resolver_blob":sys.argv[9],"main_commit":sys.argv[10],"required_checks":sys.argv[7].splitlines(),"prs":a,
 "delegation_policy_sha256":sys.argv[12],
 "judge_min":int(sys.argv[13]),
 "order":o["order"],"collisions":o["collisions"]},sort_keys=True,separators=(",",":")))' \
    "$out" "$max_prs" "$REPO" "$BASE" "$rb" "$cb" "$req" "$fb" "$rsb" "$mc" "$ord" "$policy_digest" "$JUDGE_MIN" > "$MANIFEST"
  if (( DELEGATED )); then
    python3 - "$MANIFEST" "$DELEGATION_JSON" <<'PY' || die "no se pudo fijar el recibo de delegación en el manifiesto" 4
import json,sys
p,raw=sys.argv[1:]; d=json.loads(raw)
with open(p,encoding="utf-8") as f: m=json.load(f)
m["delegation"]={k:d[k] for k in ("id","receipt_commit","receipt_path","receipt_ref","max_merges_per_day")}
with open(p,"w",encoding="utf-8") as f: json.dump(m,f,sort_keys=True,separators=(",",":"))
PY
  fi
  chmod 600 "$MANIFEST"
  echo "manifiesto: $(python3 -c 'import json,sys; print(" ".join("#%d(t%d)"%(p["pr"],p["tier"]) for p in json.load(open(sys.argv[1]))["prs"]))' "$MANIFEST")"
  (( DELEGATED == 0 )) || echo "delegación vigente: $DELEGATION_ID ($DELEGATION_REF), máximo diario $DELEGATION_LIMIT"
  # Avisos para la pregunta del grant: colisiones previstas, solapamientos sin conflicto y pares no calculables.
  python3 -c 'import json,sys; o=json.loads(sys.argv[1])
print("orden: " + " ".join("#%d" % n for n in o["order"]))
for c in o["collisions"]: print("#%d chocará con #%d en %s" % (c["pr"], c["with"], ", ".join(c["files"])))
for w in o["warnings"]: print(w)' "$ord"
  # refs sale de la rama (commits, .pr-summary.md, nombre): quien concede el grant ve qué iniciativas habilita.
  python3 -c 'import json,sys
for p in json.load(open(sys.argv[1]))["prs"]:
    if p.get("refs"): print("refs #%d: %s" % (p["pr"], " ".join(p["refs"])))' "$MANIFEST"
  echo "digest: $(sha < "$MANIFEST")"
}

cmd_grant() {
  local digest="$1"
  [[ "$(python3 -c 'import json,sys; print(json.dumps("delegation" in json.load(open(sys.argv[1]))))' "$MANIFEST" 2>/dev/null)" != true ]] || die "el manifiesto usa delegación permanente; no requiere grant por lote" 3
  [[ -f "$MANIFEST" && "$(sha < "$MANIFEST")" == "$digest" ]] || die "el digest no coincide con el manifiesto vigente" 3
  local ttl max; ttl=$(policy ttl_hours) || exit 2; max=$(policy max_merges) || exit 2
  printf '{"digest":"%s","id":"%s","issued_at":"%s","expires_epoch":%s,"max_merges":%s,"merged":0}\n' \
    "$digest" "$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')" "$(now)" "$(( $(date +%s) + ttl*3600 ))" "$max" > "$GRANT"; chmod 600 "$GRANT"
  rm -f "$STOPF"
  ledger event=GRANT digest="$digest" ttl_h="$ttl" max="$max"
  echo "grant emitido: ${digest:0:12} (TTL ${ttl} h, máx. $max merges)"
}

grant_field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$GRANT" "$1"; }
grant_set_merged() {  # el contador se actualiza solo si el grant sigue vigente; revocado, el siguiente paso para
  # Bajo el mismo cerrojo que revoke: sin él, un revoke entre la lectura y la escritura recrearía grant.json.
  ( flock -x 7 || exit 1
    [[ -f "$GRANT" ]] || exit 0
    python3 -c 'import json,os,sys; d=json.load(open(sys.argv[1])); d["merged"]=int(sys.argv[2]); t=sys.argv[1]+".tmp"; json.dump(d,os.fdopen(os.open(t,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600),"w")); os.replace(t,sys.argv[1])' "$GRANT" "$1"
  ) 7>"$GRANT.lock"
}

main_ci() {  # pass | fail | pending sobre un SHA de main
  $GH api "repos/$REPO/commits/$1/check-runs?per_page=100" --jq '[.check_runs[] | .conclusion // "pending"] | if length==0 then "pending" elif any(.=="pending") then "pending" elif any(.=="failure" or .=="timed_out" or .=="cancelled") then "fail" else "pass" end' 2>/dev/null || echo pending
}

required_ok() {  # checks obligatorios del PR: pass | fail | pending
  local b; b=$($GH pr checks "$1" -R "$REPO" --required 2>/dev/null | awk -F'\t' '{print $2}' | sort -u | paste -sd, -)
  [[ -z "$b" ]] && { echo pending; return; }
  [[ "$b" == *fail* ]] && { echo fail; return; }
  [[ "$b" == *pending* ]] && { echo pending; return; }
  echo pass
}

# Derivados regenerables (SE-500 S2): conflictos admisibles; al comparar heads se regeneran con el código
# congelado y se comparan en su forma canónica (tabla de merge-registry-resolve.py), nunca se ignoran.
# SE-501: la firma, el .scm generado, rules/INDEX.md y rule-manifest.json (D) ya no son derivados admitidos:
# no se versionan. Quedan ROADMAP-CURRENT.md e INDEX.md de propuestas.
DERIVED_RE='^(docs/propuestas/ROADMAP-CURRENT\.md$|docs/propuestas/INDEX\.md$)'
is_derived() { grep -qE "$DERIVED_RE" <<<"$1"; }
# D (SE-501): lista cerrada de scripts/derived-paths.txt, comparación exacta o por prefijo. Sin ella, fail-closed.
# shellcheck source=derived.sh
# shellcheck source=lib/path-contain.sh
source "$ROOT/scripts/lib/path-contain.sh" || die "falta scripts/lib/path-contain.sh (L13)" 2
source "$ROOT/scripts/derived.sh"
derived_paths_load "$ROOT" || die "falta scripts/derived-paths.txt (SE-501)" 2
is_d() { is_derived_path "$1"; }
# Registros (lista cerrada): se integran con el resolutor determinista y se recalculan al comparar heads.
REGISTRY_RE='^docs/propuestas/(planning-state\.json|LOG\.md)$'
is_registry() { grep -qE "$REGISTRY_RE" <<<"$1"; }
# Directorios que contienen derivados o registros: el ejecutor y los generadores escriben bajo ellos.
WRITE_DIRS_RE='^(\.scm|docs|docs/rules|docs/rules/domain|docs/propuestas)$'
no_write_links() {  # no_write_links <commit> → 0 si ningún derivado, registro ni directorio que los contiene es un
  # enlace simbólico en el árbol del commit; 1 si lo es o si git falla (fail-closed). Un enlace de la rama en esas
  # rutas haría que una escritura del ejecutor, del resolutor o de un generador acabase fuera del worktree.
  python3 - "$GITROOT" "$1" "$DERIVED_RE" "$REGISTRY_RE" "$WRITE_DIRS_RE" <<'PY'
import re, subprocess, sys
root, commit, *rx = sys.argv[1:]
out = subprocess.run(["git", "-C", root, "ls-tree", "-r", "-z", commit], capture_output=True, check=True).stdout
bad = []
for e in out.split(b"\0"):
    if not e:
        continue
    meta, path = e.split(b"\t", 1)
    p = path.decode("utf-8", "surrogateescape")
    if meta.startswith(b"120000 ") and any(re.search(r, p) for r in rx):
        bad.append(p)
if bad:
    print("enlaces en rutas de escritura: " + ",".join(bad), file=sys.stderr)
    sys.exit(1)
PY
}
safe_target() {  # safe_target <raíz> <ruta> → 0 si ningún directorio entre <raíz> y la hoja es un enlace (retira la
  # hoja si es un enlace, para que la escritura cree un fichero nuevo en vez de seguirlo); 1 si hay un enlace intermedio.
  local d="$1" c parts=()
  IFS=/ read -ra parts <<<"$2"
  for c in "${parts[@]:0:${#parts[@]}-1}"; do d="$d/$c"; [[ ! -L "$d" ]] || return 1; done
  [[ ! -L "$1/$2" ]] || rm -f -- "$1/$2"
}

# ── Código congelado (SE-500 S2): generadores del commit de main del manifiesto y resolutor con blob propio ──
RESOLVER="$ROOT/scripts/merge-registry-resolve.py"   # en run, copia verificada contra resolver_blob
FROZEN_SRC=""   # worktree del commit de main congelado: solo se leen sus scripts, nunca los de la rama de la PR
# Rutas fijas en el directorio de estado, reutilizadas: los worktrees los crea y retira git, nada se borra a mano.
wt_reset() { git -C "$GITROOT" worktree remove --force "$1" >/dev/null 2>&1; git -C "$GITROOT" worktree prune >/dev/null 2>&1; [[ ! -e "$1" ]]; }
frozen_extract() {  # frozen_extract <commit> <nombre> → FROZEN_SRC = worktree desacoplado en ese commit
  git -C "$GITROOT" cat-file -e "${1:-x}^{commit}" 2>/dev/null || return 1
  FROZEN_SRC="$HOME_MS/frozen-$2"
  if [[ -e "$FROZEN_SRC/.git" ]]; then git -C "$FROZEN_SRC" checkout -q --detach --force "$1" >/dev/null 2>&1 || return 1
  else wt_reset "$FROZEN_SRC" && git -C "$GITROOT" worktree add -q --detach "$FROZEN_SRC" "$1" >/dev/null 2>&1 || return 1; fi
  [[ "$(git -C "$FROZEN_SRC" rev-parse HEAD)" == "$(git -C "$GITROOT" rev-parse "$1^{commit}")" ]] && git -C "$FROZEN_SRC" diff --quiet HEAD
}
# Código que ejecutan los generadores (lo que ellos mismos cargan desde su ruta): siempre del commit de main
# congelado, nunca de la rama. confidentiality-scan.sh carga .claude/hooks/lib/gate-result.sh por ruta relativa.
FROZEN_CODE=(scripts .claude/hooks/lib)
frozen_overlay() {  # frozen_overlay <destino> <dir del árbol> <ruta relativa> → enlaces al árbol salvo el código congelado
  local e n p fc pre
  for e in "$2"/* "$2"/.[!.]* "$2"/..?*; do
    [[ -e "$e" || -L "$e" ]] || continue
    n="${e##*/}"; p="${3:+$3/}$n"; pre=0
    for fc in "${FROZEN_CODE[@]}"; do
      [[ "$p" == "$fc" ]] && continue 2
      [[ "$fc" == "$p/"* ]] && pre=1
    done
    if (( pre )); then
      # Un prefijo del código congelado que en la rama es enlace o no es directorio: estado inesperado, fail-closed.
      [[ -d "$e" && ! -L "$e" ]] || return 1
      mkdir "$1/$n" && frozen_overlay "$1/$n" "$e" "$p" || return 1
    else
      ln -s "$e" "$1/$n" || return 1
    fi
  done
}
frozen_root() {  # frozen_root <árbol> <nombre> → raíz nueva con el código congelado y el resto enlazado a <árbol>:
  # los generadores calculan su raíz desde su ruta (lógica), así que leen y escriben en <árbol> con el código de main.
  # Cada llamada crea su raíz: un resto de una llamada anterior no bloquea las siguientes. Liberar con froot_release.
  local f fc
  f=$(mktemp -d "$HOME_MS/froot-$2.XXXXXX") || return 1
  # Un fallo a medio montar deja solo enlaces y directorios propios: se retiran para no acumular raíces.
  frozen_overlay "$f" "$1" "" || { froot_release "$f" >/dev/null 2>&1; return 1; }
  for fc in "${FROZEN_CODE[@]}"; do
    [[ -e "$FROZEN_SRC/$fc" ]] || continue
    mkdir -p "$f/$(dirname "$fc")" && ln -s "$FROZEN_SRC/$fc" "$f/$fc" || { froot_release "$f" >/dev/null 2>&1; return 1; }
  done
  echo "$f"
}
froot_release() {  # froot_release <raíz> → 0 si solo quedaban enlaces y directorios propios (los retira); 1 si un
  # generador escribió en la raíz en vez de en el árbol (p. ej. tmp+mv sobre un enlace): resultado no fiable.
  [[ -n "$1" && -d "$1" ]] || return 1
  [[ -z "$(find "$1" -mindepth 1 ! -type l ! -type d -print -quit)" ]] || return 1
  find "$1" -type l -delete && find "$1" -depth -type d -empty -delete && [[ ! -e "$1" ]]
}
gen_propuestas() {  # INDEX.md de propuestas (solo si su forma canónica cambió) y ROADMAP-CURRENT.md
  [[ -d "$1/docs/propuestas" ]] || return 0
  if [[ -f "$2/scripts/propuestas-index-gen.sh" ]]; then
    (cd "$1" && { bash "$2/scripts/propuestas-index-gen.sh" --check >/dev/null 2>&1 || bash "$2/scripts/propuestas-index-gen.sh" >/dev/null 2>&1; }) || return 1
  fi
  if [[ -f "$2/scripts/roadmap.sh" && -f "$1/docs/propuestas/planning-state.json" ]]; then
    (cd "$1" && REPO_ROOT="$1" bash "$2/scripts/roadmap.sh" render >/dev/null 2>&1) || return 1
  fi
}
# 0 = CLEAN o PASSED. Un escaneo incompleto (unknown) bloquea: sin él, el escáner sale con 0 sin haber escaneado.
audit() { (cd "$1" && SAVIA_GATE_UNKNOWN=block bash "$2/scripts/confidentiality-scan.sh" --pr >/dev/null 2>&1); }

equiv_tree() {  # equiv_tree <sha_revisado> <sha_actual> → árbol T = merge(revisado, main integrado en el actual)
  git -C "$GITROOT" cat-file -e "$1^{commit}" 2>/dev/null && git -C "$GITROOT" cat-file -e "$2^{commit}" 2>/dev/null || return 1
  local m tree
  m=$(git -C "$GITROOT" merge-base "$2" "origin/$BASE" 2>/dev/null) || return 1
  # Conflictos solo admisibles en derivados: merge-tree escribe el árbol aunque haya conflictos.
  tree=$(git -C "$GITROOT" merge-tree --write-tree --name-only "$1" "$m" 2>/dev/null | head -1)
  [[ -n "$tree" ]] && echo "$tree"
}

head_equivalent() {  # head_equivalent <H0> <H1> [refs] → 0 si H1 == merge(H0, main) salvo registros recalculados y
  # derivados regenerados (SE-500 S2). Deja EQK = identical | main_merge | registry_merge y REG_HASHES.
  EQK=identical; REG_HASHES=""
  [[ "$1" == "$2" ]] && return 0
  EQK=main_merge
  local tree changed m f st reg=() der=()
  tree=$(equiv_tree "$1" "$2") || return 1
  changed=$(git -C "$GITROOT" diff --name-status --no-renames "$tree" "$2" 2>/dev/null) || return 1
  while IFS=$'\t' read -r st f; do
    [[ -z "$f" ]] && continue
    # SE-501 AC-13: una ruta de D solo es admisible si H1 la borra (commit de derived.sh drop o resync);
    # añadirla o modificarla hace el head no equivalente (fail-closed). Borrar cualquier otra ruta, también.
    if is_d "$f"; then [[ "$st" == D ]] || return 1; continue; fi
    if is_registry "$f"; then reg+=("$f"); elif is_derived "$f"; then der+=("$f"); else return 1; fi
  done <<<"$changed"
  (( ${#reg[@]} + ${#der[@]} )) || return 0
  m=$(git -C "$GITROOT" merge-base "$2" "origin/$BASE" 2>/dev/null) || return 1
  for f in "${reg[@]}"; do registry_equivalent "$1" "$2" "$m" "$f" "${3:-[]}" || return 1; EQK=registry_merge; done
  (( ${#der[@]} == 0 )) || derived_equivalent "$1" "$2" "$m" "$tree" "${der[@]}"
}

registry_equivalent() {  # registry_equivalent <H0> <H1> <M> <ruta> <refs> → 0 si H1 == resolver(merge-base, H0, M) byte a byte
  local mb out="$HOME_MS/registry.resolved-${FROZEN_SRC##*-}" rc=1
  mb=$(git -C "$GITROOT" merge-base "$1" "$3" 2>/dev/null) || return 1
  rm -f "$out"
  if python3 "$RESOLVER" resolve --repo "$GITROOT" --base "$mb" --head "$1" --main "$3" --refs "$5" --path "$4" --out "$out" >/dev/null 2>&1 \
     && git -C "$GITROOT" show "$2:$4" 2>/dev/null | cmp -s - "$out"; then
    rc=0; REG_HASHES="${REG_HASHES:+$REG_HASHES,}$4:$(sha < "$out")"
  fi
  rm -f "$out"; return $rc
}

derived_equivalent() {  # derived_equivalent <H0> <H1> <M> <T> <rutas…> → 0 si cada derivado de H1 coincide con su
  # regeneración con el código congelado, en la forma canónica de su fila; la firma exige repetir la auditoría.
  # Antes de regenerar, cada derivado del worktree toma su contenido de T = merge(H0, main): lo que ningún generador
  # reescribe tiene que coincidir con T, no consigo mismo (un fichero añadido tras la revisión no es equivalente).
  local h0="$1" h1="$2" m="$3" t="$4"; shift 4
  # Rutas por modo (plan | run): un plan concurrente con un run no comparte worktree ni temporales.
  local mode="${FROZEN_SRC##*-}"; local tw="$HOME_MS/eqwt-$mode" fr="" p k gens g have rc=0 b="$HOME_MS/derived.blob-$mode"
  # H1 no está revisado: un derivado (o su directorio) convertido en enlace no es equivalente y no se toca nada.
  no_write_links "$h1" 2>/dev/null || return 1
  wt_reset "$tw" && git -C "$GITROOT" worktree add -q --detach "$tw" "$h1" >/dev/null 2>&1 || return 1
  for p in "$@"; do
    safe_target "$tw" "$p" || { rc=1; break; }
    if git -C "$GITROOT" cat-file -e "$t:$p" 2>/dev/null; then
      mkdir -p "$(dirname "$tw/$p")" && git -C "$GITROOT" show "$t:$p" > "$tw/$p" 2>/dev/null || { rc=1; break; }
    else
      rm -f "$tw/$p" || { rc=1; break; }
    fi
  done
  (( rc == 0 )) && { fr=$(frozen_root "$tw" "eq-$mode") || rc=1; }
  if (( rc == 0 )); then
    # SE-501: solo quedan derivados de propuestas; reglas y .scm no se versionan ni se regeneran aquí.
    gen_propuestas "$tw" "$fr" || rc=1
  fi
  for p in "$@"; do
    (( rc == 0 )) || break
    k=""; read -r k gens <<<"$(python3 "$RESOLVER" kind "$p" 2>/dev/null)"
    [[ -n "$k" ]] || { rc=1; break; }   # derivado sin fila en la tabla canónica: no equivalente (fail-closed)
    have=1; for g in $gens; do [[ -f "$fr/$g" ]] || have=0; done
    if [[ "$k" == audit ]]; then
      (( have )) && audit "$tw" "$fr" || rc=1
    elif (( have )); then
      rm -f "$b"; git -C "$GITROOT" show "$h1:$p" > "$b" 2>/dev/null || rm -f "$b"
      python3 "$RESOLVER" same "$p" "$b" "$tw/$p" >/dev/null 2>&1 || rc=1
    else
      # Sin generador congelado no hay regeneración posible: solo vale un contenido ya revisado (H0) o ya en main.
      g=$(git -C "$GITROOT" rev-parse -q --verify "$h1:$p" 2>/dev/null)
      [[ "$g" == "$(git -C "$GITROOT" rev-parse -q --verify "$m:$p" 2>/dev/null)" \
         || "$g" == "$(git -C "$GITROOT" rev-parse -q --verify "$h0:$p" 2>/dev/null)" ]] || rc=1
    fi
  done
  [[ -z "$fr" ]] || froot_release "$fr" || rc=1
  rm -f "$b"; wt_reset "$tw" || rc=1
  return $rc
}

resync() {  # resync <pr> <H0> <refs> → 0 al día (sincronizado y empujado) · 2 conflicto real (CONFLICT_FILES) ·
  # 3 confidencialidad · 5 fallo. Registros con el resolutor y derivados con los generadores congelados (SE-500 S2).
  local pr="$1" h0="$2" refs="${3:-[]}" br wt c f fr rc reg=() der=() other=() dd=()
  CONFLICT_FILES=""; RESOLVED=""
  br=$($GH pr view "$pr" -R "$REPO" --json headRefName --jq .headRefName) || return 5
  git -C "$GITROOT" fetch -q origin "$br" main || return 5
  # Antes de tocar el worktree: el head actual no está revisado y el resolutor y los generadores escriben en él.
  if ! no_write_links "origin/$br" 2>/dev/null; then ledger event=ENLACE_RECHAZADO pr="$pr"; return 5; fi
  wt="$HOME_MS/wt/$pr"
  if [[ -d "$wt" ]]; then git -C "$wt" switch -q --detach "origin/$br" || return 5
  else mkdir -p "$HOME_MS/wt"; git -C "$GITROOT" worktree add -q --detach "$wt" "origin/$br" || return 5; fi
  git -C "$wt" merge-base --is-ancestor origin/main HEAD && return 0
  if ! git -C "$wt" merge -q --no-edit origin/main >/dev/null 2>&1; then
    c=$(git -C "$wt" diff --name-only --diff-filter=U)
    [[ -n "$c" ]] || { git -C "$wt" merge --abort 2>/dev/null; return 5; }   # fallo sin conflicto (identidad, hooks…)
    while IFS= read -r f; do
      if is_d "$f"; then dd+=("$f")
      elif is_registry "$f"; then reg+=("$f"); elif is_derived "$f"; then der+=("$f"); else other+=("$f"); fi
    done <<<"$c"
    if (( ${#other[@]} )); then
      CONFLICT_FILES=$(IFS=,; echo "${other[*]}"); git -C "$wt" merge --abort; return 2
    fi
    # SE-501: un conflicto en D (la rama lo cambió antes del corte; main ya no lo versiona) se resuelve
    # sacándolo del índice, igual que derived.sh drop. Mecánico: no ejecuta generadores ni firma.
    if (( ${#dd[@]} )); then git -C "$wt" rm -q --cached -- "${dd[@]}" >/dev/null || return 5; fi
    if (( ${#der[@]} )); then git -C "$wt" restore -q --theirs -- "${der[@]}" && git -C "$wt" add -- "${der[@]}" || return 5; fi
    if (( ${#reg[@]} )); then resolve_registries "$wt" "$h0" "$refs" "${reg[@]}" || { git -C "$wt" merge --abort; return 2; }; fi
    git -C "$wt" commit -q --no-edit || return 5
  fi
  drop_d "$wt" || return 5
  fr=$(frozen_root "$wt" resync) || return 5
  regen_derived "$wt" "$fr"; rc=$?
  froot_release "$fr" || { (( rc )) || rc=5; }   # un generador que escribió fuera del árbol: resultado no fiable
  (( rc == 0 )) || return $rc
  # Sin forzar: si la rama se movió desde el fetch, el push falla y la PR se aparca.
  git -C "$wt" push -q origin "HEAD:$br" 2>/dev/null || return 5
  ledger event=RESYNC pr="$pr" head="$(git -C "$wt" rev-parse HEAD)" ${RESOLVED:+resolved="$RESOLVED"}
}

drop_d() {  # drop_d <wt> → 0 si la rama ya no difiere de origin/main en D (commit de derived.sh drop si hacía falta)
  # SE-501 migración §4: equivalente mecánico de derived.sh drop. Cada ruta de D distinta de main vuelve a su
  # estado en main: restaurada si main la tiene, fuera del índice si no. Nada fuera de D.
  local p todo=()
  while IFS= read -r p; do [[ -n "$p" ]] && is_d "$p" && todo+=("$p"); done \
    < <(git -C "$1" diff --name-only --no-renames origin/main HEAD 2>/dev/null)
  (( ${#todo[@]} )) || return 0
  for p in "${todo[@]}"; do
    if git -C "$1" cat-file -e "origin/main:$p" 2>/dev/null; then git -C "$1" checkout -q origin/main -- "$p" || return 1
    else git -C "$1" rm -q --cached -- "$p" >/dev/null || return 1; fi
  done
  git -C "$1" diff --cached --quiet || git -C "$1" commit -q -m "chore(derived): saca los derivados del diff de la PR (SE-501, merge-sprint)"
}

regen_derived() {  # regen_derived <wt> <raíz congelada> → 0 derivados regenerados y commiteados · 3 confidencialidad · 5 fallo
  # SE-501: D (reglas, .scm, firma) no se versiona: ni se regenera ni se firma. Quedan los derivados de propuestas
  # y el escaneo --pr, que solo lee.
  local f
  gen_propuestas "$1" "$2" || return 5
  for f in docs/propuestas/INDEX.md docs/propuestas/ROADMAP-CURRENT.md; do [[ ! -e "$1/$f" ]] || git -C "$1" add -- "$f"; done
  git -C "$1" diff --cached --quiet || git -C "$1" commit -q -m "chore(propuestas): índice y hoja de ruta regenerados (merge-sprint)"
  if [[ -f "$2/scripts/confidentiality-scan.sh" ]]; then
    # Veredicto por código de salida: 0 = CLEAN o PASSED con avisos; ≠0 = BLOCKED. Nunca por el texto.
    audit "$1" "$2" || return 3
  fi
  return 0
}

resolve_registries() {  # resolve_registries <wt> <H0> <refs> <registros…> → 0 resueltos, validados y añadidos
  # El delta sale siempre de H0 (revisado) frente al merge-base, nunca del head actual; refs, del manifiesto.
  local wt="$1" h0="$2" refs="$3" m mb f fr rej=() rc
  shift 3
  CONFLICT_FILES=$(IFS=,; echo "$*")
  m=$(git -C "$wt" rev-parse -q --verify MERGE_HEAD) && mb=$(git -C "$GITROOT" merge-base "$h0" "$m" 2>/dev/null) || return 1
  for f in "$@"; do
    safe_target "$wt" "$f" || { rej+=("$f"); continue; }
    python3 "$RESOLVER" resolve --repo "$GITROOT" --base "$mb" --head "$h0" --main "$m" --refs "$refs" --path "$f" --out "$wt/$f" >/dev/null 2>&1 || rej+=("$f")
  done
  if (( ${#rej[@]} )); then CONFLICT_FILES=$(IFS=,; echo "${rej[*]}"); return 1; fi
  git -C "$wt" add -- "$@" || return 1
  # El resultado debe pasar roadmap.sh validate con el código congelado de main; sin validador, rechazo.
  fr=$(frozen_root "$wt" resync) || return 1
  rc=1
  [[ ! -f "$fr/scripts/roadmap.sh" ]] || { (cd "$wt" && REPO_ROOT="$wt" bash "$fr/scripts/roadmap.sh" validate >/dev/null 2>&1); rc=$?; }
  froot_release "$fr" || rc=1
  (( rc == 0 )) || return 1
  RESOLVED=$(IFS=,; echo "$*"); CONFLICT_FILES=""
}

wait_ci() {  # wait_ci <pr> → CI_ST = pass | fail | pending (agotado el plazo). Sin subshell: watch_gate puede parar el run
  CI_ST=""
  for _ in $(seq 1 "${MERGE_SPRINT_CI_POLLS:-60}"); do
    watch_gate
    CI_ST=$(required_ok "$1"); [[ "$CI_ST" != pending ]] && break; sleep "${MERGE_SPRINT_POLL_S:-30}"
  done
}

READIED=""   # PRs sacados de Draft en este run: si se aparcan, vuelven a Draft (§2.5)
park() {
  if [[ " $READIED " == *" $1 "* ]]; then
    $GH pr ready "$1" -R "$REPO" --undo >/dev/null 2>&1 || ledger event=DRAFT_FALLO pr="$1"
  fi
  ledger event=PARK pr="$1" reason="$2" ${3:+files="$3"}; echo "  aparcado #$1: $2${3:+ ($3)}"
}

halt() {  # halt <motivo> → el sprint queda parado: el fichero STOP con el motivo solo lo borra un grant nuevo
  printf '%s\n' "$1" > "$STOPF"
}

anomaly() {  # anomaly <motivo> [pr] → STOP del sprint, sin merge ni revert
  halt "$1"; ledger event=STOP reason="$1" ${2:+pr="$2"}; echo "STOP: $1${2:+ #$2}"; exit 5
}

live_gate() {  # live_gate [pr] → STOP, grant vigente y TTL; sale del run (el trap saca de la cola lo encolado)
  stop_gate
  if delegation_policy_enabled; then
    (( DELEGATED == 1 )) || anomaly digest_delegacion_fijado_durante_run ${1:+"$1"}
  else
    (( DELEGATED == 0 )) || anomaly digest_delegacion_retirado ${1:+"$1"}
  fi
  if (( DELEGATED )); then
    local current current_id current_ref used
    current=$(delegation_check) || anomaly delegacion_revocada ${1:+"$1"}
    current_id=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$current") || anomaly delegacion_ilegible ${1:+"$1"}
    current_ref=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["receipt_ref"])' <<<"$current") || anomaly delegacion_ilegible ${1:+"$1"}
    [[ "$current_id" == "$DELEGATION_ID" && "$current_ref" == "$DELEGATION_REF" ]] || anomaly delegacion_cambiada ${1:+"$1"}
    used=$(delegation_daily_count) || anomaly ledger_delegacion_ilegible ${1:+"$1"}
    (( used < DELEGATION_LIMIT )) || { ledger event=STOP reason=delegacion_tope_diario used="$used" max="$DELEGATION_LIMIT"; echo "STOP: tope diario de delegación"; exit 0; }
    return 0
  fi
  [[ -f "$GRANT" && "$(grant_field digest)" == "$DIGEST" ]] || anomaly grant_revocado ${1:+"$1"}   # §2.5: anomalía, exit ≠ 0
  (( $(date +%s) < $(grant_field expires_epoch) )) || { ledger event=STOP reason=ttl; echo "STOP: grant caducado"; exit 0; }
}
# Modo cola: mientras haya PR en la cola de GitHub, toda espera (CI de otra PR, CI de main, juez) vuelve a mirar
# STOP, grant y TTL en cada consulta; si no, una PR encolada seguiría autorizada en remoto tras un STOP o revocación.
watch_gate() { [[ -z "${QUEUED// /}" ]] || live_gate; }

revocation_now() {  # → 0 vigente; 1 con el motivo en stdout si grant, delegación o STOP ya no autorizan. No sale ni escribe.
  if [[ -s "$STOPF" ]]; then echo "parado:$(head -1 "$STOPF")"; return 1; fi
  if (( DELEGATED )); then
    local cur cid cref
    cur=$(delegation_check) || { echo delegacion_revocada; return 1; }
    cid=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$cur" 2>/dev/null) || { echo delegacion_ilegible; return 1; }
    cref=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["receipt_ref"])' <<<"$cur" 2>/dev/null) || { echo delegacion_ilegible; return 1; }
    [[ "$cid" == "$DELEGATION_ID" && "$cref" == "$DELEGATION_REF" ]] || { echo delegacion_cambiada; return 1; }
    return 0
  fi
  [[ -f "$GRANT" && "$(grant_field digest)" == "$DIGEST" ]] || { echo grant_revocado; return 1; }
  (( $(date +%s) < $(grant_field expires_epoch) )) || { echo grant_caducado; return 1; }
}
pre_send_gate() {  # pre_send_gate <pr> → última revalidación inmediatamente antes de enviar la fusión (P1-4)
  # Con la reserva ya tomada: si ya no hay autoridad, se libera la reserva (nada se envió) y live_gate sale con su
  # semántica de siempre; si el estado volviera a ser vigente entre las dos lecturas, se para igualmente.
  local r; r=$(revocation_now) && return 0
  queue_release "$1"
  live_gate "$1"
  anomaly "${r%%:*}" "$1"
}

stop_gate() {  # fichero STOP: vacío = STOP manual (exit 0); con motivo = sprint ya parado, no se reanuda (exit 5)
  [[ -e "$STOPF" ]] || return 0
  local r; r=$(head -1 "$STOPF")
  [[ -z "$r" ]] && { ledger event=STOP reason=manual; echo "STOP manual"; exit 0; }
  ledger event=STOP reason=parado cause="$r"; echo "STOP: sprint parado ($r); hace falta un grant nuevo"; exit 5
}

# Reservas F5 (SE-387) pr.merge/<N> por manifiesto (digest), compartidas por los grants del mismo manifiesto:
# un merge reservado bajo un grant anterior del mismo manifiesto también es propio. Distinguen un merge propio sin registrar de uno externo.
f5() { (cd "$GITROOT" && SAVIA_GH_REPO="$REPO" SAVIA_RESERVATIONS="$HOME_MS/reservations/${DIGEST:0:12}" bash "$ROOT/scripts/f5-state.sh" "$@"); }
resv_head() { mkdir -p "$HOME_MS/reservations/${DIGEST:0:12}"; echo "$HOME_MS/reservations/${DIGEST:0:12}/pr.merge__$1.head"; }
reconcilable() {  # reconcilable <pr> → imprime el SHA reservado si el merge real es de ese SHA y lo hizo la cuenta del ejecutor
  local s real by me
  s=$(cat "$(resv_head "$1")" 2>/dev/null) && [[ -n "$s" ]] || return 1
  real=$($GH pr view "$1" -R "$REPO" --json headRefOid --jq .headRefOid 2>/dev/null) && [[ "$real" == "$s" ]] || return 1
  by=$($GH pr view "$1" -R "$REPO" --json mergedBy --jq .mergedBy.login 2>/dev/null) && [[ -n "$by" ]] || return 1
  me=$($GH api user --jq .login 2>/dev/null) && [[ "$by" == "$me" ]] || return 1
  echo "$s"
}

mf() { python3 -c 'import json,sys; v=json.load(open(sys.argv[1]))[sys.argv[2]]; print("\n".join(v) if isinstance(v,list) else v)' "$MANIFEST" "$1"; }
mf_entry() { python3 -c 'import json,sys; print(json.dumps(next(p for p in json.load(open(sys.argv[1]))["prs"] if p["pr"]==int(sys.argv[2]))))' "$MANIFEST" "$1"; }

delegation_check() {  # sincroniza y verifica el último recibo SE-488; nada local concede autoridad
  delegation_policy_enabled || return $?
  [[ -n "$DELEGATION_CONFIG" && -r "$DELEGATION_CONFIG" ]] || return 1
  python3 "$ROOT/scripts/merge-sprint-policy.py" delegation-verify --config "$DELEGATION_CONFIG" --repo "$REPO" --sync
}
delegation_load_fields() {
  DELEGATION_ID=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$DELEGATION_JSON") || return 1
  DELEGATION_REF=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["receipt_ref"])' <<<"$DELEGATION_JSON") || return 1
  DELEGATION_LIMIT=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["max_merges_per_day"])' <<<"$DELEGATION_JSON") || return 1
  [[ "$DELEGATION_LIMIT" =~ ^[1-9][0-9]*$ ]]
}

check_required() {  # checks obligatorios vivos ⊇ los del manifiesto y no vacíos (AC-16)
  local live; live=$(required_live)
  [[ -n "$live" ]] || anomaly checks_obligatorios_vacios
  [[ -z "$(comm -23 <(mf required_checks | sort -u) <(echo "$live"))" ]] || anomaly checks_obligatorios_reducidos
}

sprint_gate() {  # paso 1 de cada entrada: STOP, grant vigente, TTL, contador y checks obligatorios
  live_gate
  if (( DELEGATED )); then
    local used; used=$(delegation_daily_count) || anomaly ledger_delegacion_ilegible
    (( used + $(wc -w <<<"$QUEUED") < DELEGATION_LIMIT )) || { ledger event=STOP reason=delegacion_tope_diario used="$used" max="$DELEGATION_LIMIT"; echo "STOP: tope diario de delegación"; exit 0; }
    check_required
    return 0
  fi
  # Modo cola: las PR que esperan en la cola cuentan ya contra el máximo (GitHub puede fusionarlas todas). Al
  # tocarlo se espera a que se resuelvan: si alguna sale expulsada, su hueco vuelve a estar libre.
  (( MERGED + $(wc -w <<<"$QUEUED") < $(grant_field max_merges) )) || queue_drain
  (( MERGED + $(wc -w <<<"$QUEUED") < $(grant_field max_merges) )) || { ledger event=STOP reason=max; echo "STOP: máximo de merges"; exit 0; }
  check_required
}

main_ci_gate() {  # main_ci_gate <pr> <merge_commit> → vuelve solo si main queda en verde; si no, STOP sin revert
  local st
  for _ in $(seq 1 "${MERGE_SPRINT_MAIN_POLLS:-40}"); do watch_gate; st=$(main_ci "$2"); [[ "$st" != pending ]] && break; sleep "${MERGE_SPRINT_POLL_S:-30}"; done
  [[ "$st" == pass ]] || { halt "main_$st"; ledger event=STOP reason="main_$st" pr="$1"; echo "STOP: main '$st' tras #$1 (sin revert)"; exit 0; }
}

merge_at() {  # merge_at <pr> <S> → 0 mergeado; 1 con FAIL=<motivo>. Pasos 7–8 de §2.5 sobre el SHA S
  local pr="$1" s="$2"
  # Defensa en profundidad: ningún camino de fusión corre con el modo de prueba activo (vacío o 0 es producción).
  [[ -z "${MERGE_SPRINT_TEST_MODE:-}" || "${MERGE_SPRINT_TEST_MODE}" == 0 ]] || die "modo de prueba no puede fusionar" 3
  wait_ci "$pr"
  case "$CI_ST" in
    pass) ;;
    fail) FAIL=ci_roja; return 1 ;;
    *) FAIL=ci_pendiente; return 1 ;;
  esac
  [[ "$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid)" == "$s" ]] || { FAIL=head_movido; return 1; }
  if (( DELEGATED )); then
    check_required
    local merge_tier merge_head exclusion
    merge_tier=$(mf_entry "$pr" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tier"])')
    exclusion=$(pr_delegation_exclusion "$pr")
    [[ -z "$exclusion" ]] || { FAIL="$exclusion"; return 1; }
    delegated_reviews_ok "$pr" "$s" "$merge_tier" || { FAIL=revision_obsoleta; return 1; }
    merge_head=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid) || { FAIL=head_ilegible; return 1; }
    hold_blocks "$pr" "$s" "$merge_head" && { FAIL=hold_vigente; return 1; }
    gh_no_changes_requested "$pr" "$s" || { FAIL=changes_requested; return 1; }
    if [[ "$merge_tier" == 4 ]]; then
      external_ok "$pr" "$s" || { FAIL=codex_obsoleto; return 1; }
      ci_full "$s" || { FAIL=ci_completa_no_verde; return 1; }
    fi
    [[ "$(required_ok "$pr")" == pass ]] || { FAIL=ci_no_verde; return 1; }
  fi
  if [[ "$(mf_entry "$pr" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tier"])')" == 4 ]]; then
    tier4_gate "$pr" "$s" || { FAIL=tier4_gate; return 1; }
  fi
  [[ -e "$STOPF" ]] && { park "$pr" stop_antes_de_merge; ledger event=STOP reason=manual; echo "STOP manual"; exit 0; }
  # La espera de CI puede durar más que el TTL o coincidir con un revoke, y con la cola vacía watch_gate no mira
  # nada: grant y TTL se revalidan aquí, antes de reservar, encolar o fusionar (§2.5).
  live_gate "$pr"
  # Entre la comprobación del bucle y aquí pasan la espera de CI y, en la cola, la del juez: base, repo de
  # head y reaperturas se revalidan contra el manifiesto (AC-18); --match-head-commit solo fija el head.
  [[ "$($GH pr view "$pr" -R "$REPO" --json state --jq .state)" == OPEN ]] || { FAIL=no_abierto; return 1; }
  local meta; meta=$(pr_meta "$pr") || anomaly pr_ilegible "$pr"
  [[ "$meta" == "$(python3 -c 'import json,sys; p=json.loads(sys.argv[1]); print(p["base_ref"],p["head_repo"],p["reopens"])' "$(mf_entry "$pr")")" ]] || anomaly pr_alterado "$pr"
  # Solo vuelve a Draft al aparcarse lo que este run sacó de Draft (gh pr ready sale con 0 aunque no lo fuera).
  if [[ "$($GH pr view "$pr" -R "$REPO" --json isDraft --jq .isDraft 2>/dev/null)" == true ]]; then
    $GH pr ready "$pr" -R "$REPO" >/dev/null 2>&1 && READIED="$READIED $pr"
  fi
  # La reserva lleva el SHA solicitado: la reconciliación solo acepta un merge de ese SHA (AC-26).
  echo "$s" > "$(resv_head "$pr")" && f5 reserve pr.merge "$pr" >/dev/null && f5 mark_submitted pr.merge "$pr" >/dev/null || anomaly f5_reserva "$pr"
  if [[ "$QUEUE" == 1 ]]; then
    # Modo cola: enqueuePullRequest con expectedHeadOid, que GitHub impone (gh pr merge no garantiza pasar el head a
    # la cola). La fusión la hace GitHub tras probar el grupo (queue_drain). Manda el estado remoto, no la salida:
    # una respuesta perdida tras encolar deja la PR dentro, y un auto-merge pendiente no es una entrada en la cola.
    local id rc=1 q st
    # El método se comprobó al empezar, pero alguien puede cambiarlo durante el run: se relee antes de cada entrada.
    [[ "$(queue_method)" == SQUASH ]] || { queue_release "$pr"; anomaly cola_metodo_no_squash "$pr"; }
    id=$($GH pr view "$pr" -R "$REPO" --json id --jq .id 2>/dev/null) && [[ -n "$id" ]] || { queue_release "$pr"; FAIL=pr_ilegible; return 1; }
    # Vigilada antes de emitir la mutación: una señal (SIGTERM) entre la aceptación de GitHub y la lectura de la
    # respuesta deja la PR dentro de la cola, y el trap solo saca las que figuran en QUEUED.
    pre_send_gate "$pr"
    queue_set "$pr::$s::"
    gql -f query='mutation($id:ID!,$h:GitObjectID!){enqueuePullRequest(input:{pullRequestId:$id,expectedHeadOid:$h}){mergeQueueEntry{id}}}' \
      -f id="$id" -f h="$s" >/dev/null 2>&1 && rc=0
    # Primero la cola y después el estado (como queue_drain): GitHub puede haberla fusionado antes de la primera
    # lectura. Entonces «fuera de la cola» no es rechazo: vuelve como encolada y queue_drain la registra (contador,
    # ledger, cabeza y CI de main). Liberar aquí la reserva dejaría pasar una fusión sin contar.
    q=$(in_queue "$pr")
    # Una sola lectura «fuera» justo tras encolar puede ser desfase de GitHub (como en queue_drain): se confirma.
    [[ "$q" == false ]] && { sleep "${MERGE_SPRINT_POLL_S:-30}"; q=$(in_queue "$pr"); }
    st=$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null) || st=""
    if [[ "$q" == true || "$st" == MERGED ]]; then
      if (( rc == 0 )); then ledger event=QUEUED pr="$pr" head="$s"; else ledger event=QUEUED pr="$pr" head="$s" respuesta=perdida; fi
      return 0
    fi
    # Fuera de la cola (o auto-merge pendiente, o ilegible): se desarma y se verifica antes de liberar la reserva.
    if dequeue "$pr"; then
      # Una fusión entre la lectura anterior y la salida de la cola también es una fusión que hay que contar.
      if [[ "$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null)" == MERGED ]]; then
        ledger event=QUEUED pr="$pr" head="$s" respuesta=fusionada; return 0
      fi
      queue_forget "$pr"; queue_release "$pr"; FAIL=cola_rechazada; [[ "$q" == auto ]] && FAIL=auto_merge_pendiente; return 1
    fi
    anomaly dequeue_fallo "$pr"   # sigue en QUEUED: el trap vuelve a intentar sacarla
  fi
  # Modo serie: manda el estado remoto, no la salida de gh. Con la cola de GitHub activa o un auto-merge habilitado,
  # gh encola en vez de fusionar, y puede salir con 0 o con error (respuesta perdida): en ambos casos la PR quedaría
  # esperando sin el ejecutor. El éxito tiene que ser una fusión ya hecha: commit de fusión o estado MERGED (el
  # commit ilegible con MERGED lo para después record_merge, merge_commit_ilegible). Ambos pueden tardar en verse:
  # se relee una vez antes de decidir.
  local mrc=0 i q
  # Vigilada mientras dura la orden: con la cola de GitHub activa gh puede encolarla, y una señal antes de decidir
  # la dejaría dentro sin el ejecutor. Se olvida en cuanto se verifica la fusión.
  pre_send_gate "$pr"
  SENT_AT="$pr"   # record_merge comprueba la revocación posterior al envío de esta PR
  queue_set "$pr::$s::"
  $GH pr merge "$pr" -R "$REPO" --squash --match-head-commit "$s" >/dev/null 2>&1 || mrc=1
  # Tras un error de gh solo cuenta el estado MERGED: el commit de fusión no se consulta sin una salida 0.
  # La segunda lectura espera en los dos casos: con una respuesta perdida la fusión también tarda en verse.
  for i in 1 2; do
    (( mrc == 0 )) && [[ "$($GH pr view "$pr" -R "$REPO" --json mergeCommit --jq .mergeCommit.oid 2>/dev/null)" =~ ^[0-9a-f]{40}$ ]] && { queue_forget "$pr"; return 0; }
    [[ "$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null)" == MERGED ]] && { queue_forget "$pr"; return 0; }
    (( i == 1 )) && sleep "${MERGE_SPRINT_POLL_S:-30}"
  done
  (( mrc == 0 )) && anomaly merge_no_inmediato "$pr"
  # gh falló y no hay fusión: solo es un rechazo si se verifica que la PR no quedó en la cola ni con auto-merge.
  q=$(in_queue "$pr")
  # Dentro o ilegible: se vigila (el trap la saca y verifica) y el run para; ilegible no se da por rechazo.
  case "$q" in
    false) queue_forget "$pr" ;;
    true|auto) anomaly merge_no_inmediato "$pr" ;;
    *) anomaly merge_estado_ilegible "$pr" ;;
  esac
  FAIL="merge_rechazado:$($GH pr view "$pr" -R "$REPO" --json mergeStateStatus --jq .mergeStateStatus 2>/dev/null)"
  # Merge rechazado: la reserva no queda submitted, o un merge ajeno posterior pasaría por propio.
  if f5 release pr.merge "$pr" >/dev/null; then rm -f "$(resv_head "$pr")"; else ledger event=F5_RELEASE_FALLO pr="$pr"; fi
  return 1
}

ledger_merged() {  # ledger_merged <pr> → 0 si el ledger ya tiene el MERGED de ese PR para este manifiesto
  [[ -s "$LEDGER" ]] || return 1
  python3 -c 'import json,sys
sys.exit(0 if any(d.get("event")=="MERGED" and d.get("pr")==sys.argv[2] and d.get("digest")==sys.argv[3]
                  for d in map(json.loads, open(sys.argv[1]))) else 1)' "$LEDGER" "$1" "$DIGEST"
}
merged_count() {  # merges registrados en el ledger bajo el grant vigente: el contador sale del ledger, no de la memoria
  [[ -s "$LEDGER" ]] || { echo 0; return; }
  python3 -c 'import json,sys; print(sum(1 for d in map(json.loads, open(sys.argv[1])) if d.get("event")=="MERGED" and d.get("grant")==sys.argv[2]))' "$LEDGER" "$GRANT_ID"
}

delegation_daily_count() {
  [[ -s "$LEDGER" ]] || { echo 0; return; }
  python3 - "$LEDGER" "$DELEGATION_REF" "$(date -u +%F)" <<'PY'
import json,sys
n=0
try:
    for line in open(sys.argv[1],encoding="utf-8"):
        d=json.loads(line)
        if d.get("event")=="MERGED" and d.get("delegation_receipt")==sys.argv[2] and str(d.get("ts","" )).startswith(sys.argv[3]+"T"):
            n+=1
except Exception:
    sys.exit(2)
print(n)
PY
}

post_send_incident() {  # post_send_incident <pr> <merge_commit> <motivo> → fusión enviada con la autoridad revocada; no revierte
  halt "$3"
  ledger event=INCIDENT reason=fusion_con_revocacion pr="$1" merge_commit="$2" cause="$3"
  ledger event=STOP reason="$3" pr="$1"
  echo "INCIDENTE: #$1 se fusionó (${2:0:8}) y la autoridad quedó revocada ($3) entre la revalidación y el resultado."
  echo "No se revierte sola: revisa la fusión y, si procede, revierte a mano. El sprint queda parado."
  exit 5
}
record_merge() {  # record_merge <pr> <tier> <S> <equivalencia> [judge_ref] → ledger, contador, reserva cerrada y CI de main
  # La reserva sigue submitted hasta que el MERGED está en el ledger: una caída en cualquier punto anterior
  # la deja reconciliable, y al reconciliar no se repite un MERGED ya escrito (idempotente por PR y manifiesto).
  local mc; mc=$($GH pr view "$1" -R "$REPO" --json mergeCommit --jq .mergeCommit.oid) && [[ "$mc" =~ ^[0-9a-f]{40}$ ]] \
    || anomaly merge_commit_ilegible "$1"
  # Registros recalculados (registry_merge, o judge_safe con registros): blob del resolutor congelado y hashes.
  local rx=()
  [[ "$4" == registry_merge || -n "${REG_HASHES:-}" ]] && rx=(resolver_blob="$(git hash-object "$RESOLVER")" registry_hashes="${REG_HASHES:-}")
  if [[ "$2" == 4 ]]; then
    local review_id; review_id=$(mf_entry "$1" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("third_party") or "")')
    [[ -n "$review_id" ]] || anomaly third_party_ilegible "$1"
    rx+=(third_party="human:$review_id")
  fi
  (( DELEGATED == 0 )) || rx+=(delegation_receipt="$DELEGATION_REF")
  ledger_merged "$1" || ledger event=MERGED pr="$1" digest="$DIGEST" grant="$GRANT_ID" tier="$2" head="$3" merge_commit="$mc" equivalence="$4" ${5:+judge_ref="$5"} "${rx[@]}"
  MERGED=$(merged_count); (( DELEGATED )) || grant_set_merged "$MERGED"
  f5 close pr.merge "$1" >/dev/null || anomaly f5_close "$1"
  echo "  MERGED #$1 → ${mc:0:8}"
  if [[ "${SENT_AT:-}" == "$1" ]]; then
    SENT_AT=""
    local rv; rv=$(revocation_now) || post_send_incident "$1" "$mc" "${rv%%:*}"
  fi
  main_ci_gate "$1" "$mc"
}

# ── Juez de cambios posteriores al grant (§2.7): el ejecutor no usa LLM; solo pide, filtra y verifica ──
judge_prefilter() {  # judge_prefilter <T> <H1> <tier> <entrada-json> → vacío si pasa; si no, el motivo
  python3 - "$GITROOT" "$1" "$2" "$3" "$4" "$DERIVED_RE" "$ROOT/scripts/risk-tier.py" "origin/$BASE" <<'PY'
import json, re, subprocess, sys
root, t, h1, tier, entry, derived, classifier, base = sys.argv[1:9]
g = lambda *a: subprocess.run(["git", "-C", root, *a], capture_output=True, text=True, check=True).stdout
keep = lambda p: not re.search(derived, p)
raw = [l.split("\t") for l in g("diff", "--raw", "--no-renames", t, h1).splitlines() if l]
raw = [(m.lstrip(":").split(), p) for m, p in raw if keep(p)]
paths = [p for _, p in raw]
# Solo difieren derivados o registros y no son equivalentes: el juez no vería diff alguno, no se le pregunta.
if not paths: print("prefiltro_solo_derivados"); sys.exit(0)
out = subprocess.run(["python3", classifier, "--diff", " ".join(paths), "--base", base, "--json"], capture_output=True, text=True).stdout
dt = json.loads(out).get("tier", 4) if out else 4
if dt >= 3 or dt > int(tier): print("prefiltro_tier"); sys.exit(0)
if any(m[4] in ("A", "D") for m, _ in raw): print("prefiltro_alta_baja"); sys.exit(0)
num = [l.split("\t") for l in g("diff", "--numstat", "--no-renames", t, h1, "--", *paths).splitlines() if l]
if any(m[0] != m[1] for m, _ in raw) or any(a == "-" for a, _, _ in num): print("prefiltro_binario_modo"); sys.exit(0)
if set(paths) - set(json.loads(entry)["files"]): print("prefiltro_fuera_de_files"); sys.exit(0)
patch, cur, hunk = g("diff", "-U0", "--no-renames", t, h1, "--", *paths), "", False
is_test = lambda p: p.endswith(".bats") or re.search(r"(^|/)(tests?/|test_[^/]*\.py$|[^/]*_test\.py$|[^/]*\.(test|spec)\.[jt]sx?$)", p)
weak = re.compile(r"\bskip\b|\|\|\s*true\b|\bxfail\b|pytest\.mark\.skip|\.skip\(|\bxit\(|\bxdescribe\(")
for l in patch.splitlines():
    # Las cabeceras ---/+++ solo van antes del primer @@ de cada fichero: dentro de un hunk,
    # una línea borrada «-- x» se ve como «--- x» y sigue siendo contenido.
    if l.startswith("diff --git "): hunk = False; continue
    if not hunk:
        if l.startswith("+++ "): cur = l[6:]
        hunk = l.startswith("@@"); continue
    body = l[1:].strip()
    if l.startswith("-"):
        if ("@test" in body or re.search(r"\bassert|\bexpect\(", body) or (is_test(cur) and re.search(r"\bshould\b", body))
                or (cur.endswith(".bats") and (body.startswith("[") or body.startswith("run ")))):
            print("prefiltro_tests_eliminados"); sys.exit(0)
    elif l.startswith("+") and is_test(cur) and weak.search(body):
        print("prefiltro_tests_debilitados"); sys.exit(0)
if sum(int(a) + int(d) for a, d, _ in num) > 200: print("prefiltro_tamano"); sys.exit(0)
PY
}

judge_request_body() {  # judge_request_body <pr> <H0> <H1> <T> <tier> <epoch> → JSON de la solicitud · 1 fallo · 3 sin autor del arreglo
  local fixers
  # fix_author: identidades sin espacios (email del autor y trailer Fix-Author), una por línea. Si git falla o no
  # hay ningún autor (delta solo en commits de merge), la independencia del juez no es comprobable: fail-closed.
  fixers=$(git -C "$GITROOT" log --no-merges --format='%ae%n%(trailers:key=Fix-Author,valueonly)' "$3" "^$2" "^origin/$BASE") || return 1
  fixers=$(sed 's/^ *//;s/ *$//;/^$/d' <<<"$fixers" | sort -u)
  [[ -n "$fixers" ]] || return 3
  # El diff lo calcula python sin los derivados (§2.7): nunca viaja por argv (E2BIG por encima de 128 KB).
  python3 - "$GITROOT" "$REG" "$1" "$2" "$3" "$4" "$5" "$(mf_entry "$1")" "$fixers" "$DERIVED_RE" "$6" <<'PY'
import json, re, subprocess, sys
root, reg, pr, h0, h1, t, tier, entry, fixers, derived, epoch = sys.argv[1:12]
g = lambda *a: subprocess.run(["git", "-C", root, *a], capture_output=True, text=True, check=True).stdout
paths = [p for p in g("diff", "--name-only", "--no-renames", t, h1).splitlines() if p and not re.search(derived, p)]
diff = "".join(l + "\n" for l in g("diff", "--no-renames", t, h1, "--", *paths).splitlines() if not l.startswith("index ")) if paths else ""
revs = [json.loads(l) for l in open(reg)] if reg else []
revs = [r for r in revs if r["pr"] == int(pr) and r["sha"] == h0]
print(json.dumps({"pr": int(pr), "from": h0, "to": h1, "tier": int(tier), "entry": json.loads(entry),
  "review_sha256": [r["hash"] for r in revs], "authors": sorted({r["author"] for r in revs}),
  "fix_author": [x for x in fixers.splitlines() if x], "diff": diff, "requested_epoch": int(epoch)}, sort_keys=True, indent=1))
PY
}

judge_request() {  # judge_request <pr> <H0> <H1> <T> <tier> → escribe la solicitud y la registra; ≠0 si no pudo
  local f="$JDIR/$1-$3.request.json" body rc
  mkdir -p "$JDIR"
  body=$(judge_request_body "$1" "$2" "$3" "$4" "$5" "$(date +%s)"); rc=$?
  (( rc == 3 )) && anomaly judge_fix_author_vacio "$1"
  (( rc == 0 )) || return 1
  printf '%s\n' "$body" > "$f.tmp" && chmod 600 "$f.tmp" && mv "$f.tmp" "$f" || { rm -f "$f.tmp"; return 1; }
  ledger event=JUDGE_REQUEST pr="$1" from="$2" to="$3" request="$f"
  echo "  #$1 awaiting_judge (${3:0:8})"
}

judge_verdict() {  # judge_verdict <request> → SAFE:<hash> | PENDING | STOP:<motivo>
  python3 - "$JREG" "$1" "$ORCH" "$JUDGE_MIN" <<'PY'
import hashlib, json, os, re, sys, time
jreg, reqf, orch, minutes = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
q = json.load(open(reqf)); deadline = q["requested_epoch"] + minutes * 60
try: recs = [json.loads(l) for l in open(jreg)]
except FileNotFoundError: recs = []
recs = [r for r in recs if r["pr"] == q["pr"] and r["ts_epoch"] >= q["requested_epoch"]]
G = re.compile(r"JUDGE: (SAFE|STOP) pr=(\d+) from=([0-9a-f]{40}) to=([0-9a-f]{40}) judge=(\S+) fix_author=(\S+) "
               r"scope=(unchanged|changed) security=(unchanged|changed) reason=([a-z0-9_-]+)")
def stop(m): print("STOP:" + m); sys.exit(0)
parsed = []
for r in recs:
    data = open(r["file"], "rb").read()
    if hashlib.sha256(data).hexdigest() != r["hash"]: stop("judge_alterado")
    m = G.fullmatch(data.decode("utf-8", "replace").split("\n", 1)[0])
    if not m: stop("judge_formato")
    # Veredicto tardío de una solicitud obsoleta de este grant (mismo from, otro to con solicitud propia):
    # nunca autoriza el head actual, así que se ignora en vez de parar el sprint por un juez lento.
    _, vpr, vfr, vto = m.groups()[:4]
    if (int(vpr) == q["pr"] and vfr == q["from"] and vto != q["to"]
            and os.path.exists(os.path.join(os.path.dirname(reqf), "%s-%s.request.json" % (vpr, vto)))): continue
    parsed.append((r, m.groups()))
for r, (v, pr, fr, to, judge, fixer, scope, sec, _) in parsed:
    if int(pr) != q["pr"] or fr != q["from"] or to != q["to"]: stop("judge_from_to")
    if judge in {*orch.split(), fixer, *q["fix_author"], *q["authors"]}: stop("judge_no_independiente")
    if q["fix_author"] and fixer not in q["fix_author"]: stop("judge_fix_author")
    if r["ts_epoch"] > deadline: stop("judge_plazo")
if len(parsed) > 1: stop("judge_duplicado")
if not parsed: stop("judge_plazo") if time.time() > deadline else print("PENDING"); sys.exit(0)
r, (v, *_, scope, sec, _) = parsed[0]
stop("judge_stop") if v != "SAFE" or scope != "unchanged" or sec != "unchanged" else print("SAFE:" + r["hash"])
PY
}

LABELED=""
unlabel() {  # al terminar, el auto-rebase vuelve a ver los PRs no mergeados (D6 solo pausa el manifiesto vigente)
  local n
  for n in $LABELED; do
    [[ "$($GH pr view "$n" -R "$REPO" --json state --jq .state 2>/dev/null)" == OPEN ]] || continue
    $GH api -X DELETE "repos/$REPO/issues/$n/labels/merge-sprint:${DIGEST:0:12}" >/dev/null 2>&1
  done
}
keep_label() { LABELED=$(tr ' ' '\n' <<<"$LABELED" | grep -vx "$1" | paste -sd' ' -); }   # PR que espera al juez (D6)

# ── Modo cola: GitHub fusiona; el ejecutor solo encola, espera y aparca ──
QUEUE=0; QUEUED=""   # QUEUED: entradas «pr:tier:head:equivalencia:judge_ref» que esperan en la cola
gql() { $GH api graphql "$@"; }
queue_method() {  # método de fusión de la cola de la rama base (SQUASH, MERGE, REBASE); vacío si no hay cola o no se lee
  gql -f query='query($o:String!,$r:String!,$b:String!){repository(owner:$o,name:$r){mergeQueue(branch:$b){id configuration{mergeMethod}}}}' \
    -f o="${REPO%%/*}" -f r="${REPO#*/}" -f b="$BASE" --jq '.data.repository.mergeQueue | if . == null then "" else (.configuration.mergeMethod // "") end' 2>/dev/null
}
in_queue() {  # in_queue <pr> → true (en la cola) | auto (fuera, con auto-merge pendiente) | false; otra cosa si no se lee
  gql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){isInMergeQueue autoMergeRequest{enabledAt}}}}' \
    -f o="${REPO%%/*}" -f r="${REPO#*/}" -F n="$1" \
    --jq '.data.repository.pullRequest | if .isInMergeQueue == true then "true" elif .isInMergeQueue == false and .autoMergeRequest != null then "auto" elif .isInMergeQueue == false then "false" else "" end' 2>/dev/null
}
eject_reason() {  # eject_reason <pr> → motivo de la última expulsión (RemovedFromMergeQueueEvent), normalizado
  local r; r=$(gql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){timelineItems(last:1,itemTypes:[REMOVED_FROM_MERGE_QUEUE_EVENT]){nodes{... on RemovedFromMergeQueueEvent{reason}}}}}}' \
    -f o="${REPO%%/*}" -f r="${REPO#*/}" -F n="$1" --jq '.data.repository.pullRequest.timelineItems.nodes[0].reason // empty' 2>/dev/null)
  r=$(tr '[:upper:]' '[:lower:]' <<<"${r:-}" | tr -cs 'a-z0-9-' '_' | sed 's/^_*//;s/_*$//' | cut -c1-60)
  echo "${r:-sin_motivo}"
}
queue_release() {  # la reserva F5 no queda submitted: un merge posterior ajeno no pasaría por propio
  if f5 release pr.merge "$1" >/dev/null; then rm -f "$(resv_head "$1")"; else ledger event=F5_RELEASE_FALLO pr="$1"; fi
}
queue_forget() { QUEUED=$(tr ' ' '\n' <<<"$QUEUED" | grep -v "^$1:" | paste -sd' ' -); }
# queue_set <entrada> → sustituye (o añade) la entrada de su PR en una sola asignación: la PR nunca deja de figurar.
queue_set() { QUEUED="$(tr ' ' '\n' <<<"$QUEUED" | grep -v "^${1%%:*}:" | paste -sd' ' -) $1"; }
dequeue() {  # dequeue <pr> → 0 solo si se verifica que no está en la cola ni con auto-merge pendiente; 1 si no
  # La mutación puede fallar (red, permisos) o no hacer falta (ya salió): manda la lectura posterior, no su resultado.
  # Un auto-merge pendiente metería la PR en la cola al llegar la aprobación, después del STOP: también se desarma.
  local id q i
  for i in 1 2 3; do
    id=$($GH pr view "$1" -R "$REPO" --json id --jq .id 2>/dev/null) || id=""
    if [[ -n "$id" ]]; then
      gql -f query='mutation($id:ID!){dequeuePullRequest(input:{id:$id}){clientMutationId}}' -f id="$id" >/dev/null 2>&1
      gql -f query='mutation($id:ID!){disablePullRequestAutoMerge(input:{pullRequestId:$id}){clientMutationId}}' -f id="$id" >/dev/null 2>&1
    fi
    q=$(in_queue "$1")
    if [[ "$q" == false ]]; then
      # Una sola lectura «fuera» puede ser desfase de GitHub, también con las dos mutaciones fallidas: se confirma.
      sleep "${MERGE_SPRINT_POLL_S:-30}"; q=$(in_queue "$1")
      [[ "$q" == false ]] && { ledger event=DEQUEUE pr="$1"; return 0; }
    fi
    (( i < 3 )) && sleep "${MERGE_SPRINT_POLL_S:-30}"
  done
  [[ "$q" == true || "$q" == auto ]] || q=ilegible
  ledger event=DEQUEUE_FALLO pr="$1" queue="$q"; return 1
}
queue_abort() {  # al salir del run (STOP, anomalía, TTL, main no verde): ninguna PR sigue en la cola sin el ejecutor
  # Si una PR no sale de la cola, su reserva F5 sigue submitted y conserva la etiqueta D6: un merge posterior de
  # GitHub se reconcilia como propio (o para el siguiente run), y el sprint queda parado con anomalía (exit 5).
  local item pr fail=""
  for item in $QUEUED; do
    pr="${item%%:*}"
    [[ "$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null)" == MERGED ]] && continue   # se reconcilia en el siguiente run (F5)
    if dequeue "$pr"; then
      [[ "$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null)" == MERGED ]] || queue_release "$pr"
      echo "  #$pr sacada de la cola"
    else
      fail=1; keep_label "$pr"; echo "  #$pr SIGUE en la cola de GitHub: no se pudo sacar; reserva F5 conservada"
    fi
  done
  QUEUED=""
  [[ -z "$fail" ]] || { halt dequeue_fallo; ledger event=STOP reason=dequeue_fallo; echo "STOP: dequeue_fallo"; return 1; }
}
on_exit() { local rc=0; queue_abort || rc=5; unlabel; (( rc == 0 )) || exit "$rc"; }
queue_settle() {  # queue_settle <pr> <tier> <S> <eq> <jr> <motivo> [detalle] → retira la PR de la cola y la aparca;
  # si GitHub la fusionó antes de la retirada (dequeue también da 0 entonces), se registra como fusión: contador,
  # ledger, cabeza y CI de main. Liberar su reserva dejaría pasar una fusión sin contar.
  local pr="$1" st h
  dequeue "$pr" || anomaly dequeue_fallo "$pr"
  st=$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null) || st=""
  if [[ "$st" == MERGED ]]; then
    h=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid 2>/dev/null) || h=""
    [[ "$h" == "$3" ]] || anomaly cola_head_distinto "$pr"
    queue_forget "$pr"; record_merge "$pr" "$2" "$3" "$4" ${5:+"$5"}; return
  fi
  [[ "$st" == OPEN || "$st" == CLOSED ]] || anomaly cola_ilegible "$pr"   # no se sabe si se fusionó: no se libera
  queue_forget "$pr"; queue_release "$pr"; park "$pr" "$6" ${7:+"$7"}
}
queue_drain() {  # espera, en orden de entrada, a que GitHub fusione o expulse cada PR encolada
  # Fail-closed: estado o cabeza ilegibles son anomalía; nunca se olvida una PR que podría seguir en la cola.
  local item pr tier s eq jr inq st h ok nf
  for item in $QUEUED; do
    IFS=: read -r pr tier s eq jr <<<"$item"
    ok=""; nf=""
    # Espera por defecto 300 × 30 s = 150 min: más que el timeout de checks de la cola (120 min) más la espera de grupo.
    for _ in $(seq 1 "${MERGE_SPRINT_QUEUE_POLLS:-300}"); do
      live_gate "$pr"
      # Primero la cola y después el estado: una fusión entre las dos lecturas se ve como MERGED, no como expulsión.
      inq=$(in_queue "$pr")
      st=$($GH pr view "$pr" -R "$REPO" --json state --jq .state 2>/dev/null) || st=""
      h=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid 2>/dev/null) || h=""
      if [[ "$st" == MERGED ]]; then
        # GitHub fusionó: tiene que ser exactamente el head revisado y encolado.
        [[ "$h" == "$s" ]] || anomaly cola_head_distinto "$pr"
        queue_forget "$pr"; record_merge "$pr" "$tier" "$s" "$eq" ${jr:+"$jr"}; ok=1; break
      fi
      case "$st" in
        OPEN) ;;
        CLOSED) queue_settle "$pr" "$tier" "$s" "$eq" "$jr" no_abierto; ok=1; break ;;
        *) anomaly cola_ilegible "$pr" ;;   # vacío por error de API u otro valor: no se sabe si sigue en la cola
      esac
      [[ -n "$h" ]] || anomaly cola_ilegible "$pr"
      if [[ "$h" != "$s" ]]; then queue_settle "$pr" "$tier" "$s" "$eq" "$jr" head_movido; ok=1; break; fi
      case "$inq" in
        true) nf=""; sleep "${MERGE_SPRINT_POLL_S:-30}" ;;
        auto)
          # Fuera de la cola con auto-merge pendiente: no es una expulsión; entraría sola más tarde. Se desarma.
          queue_settle "$pr" "$tier" "$s" "$eq" "$jr" auto_merge_pendiente; ok=1; break ;;
        false)
          # Una sola lectura «fuera de la cola» puede ser desfase de GitHub justo tras encolar: se confirma con otra.
          if [[ -z "$nf" ]]; then nf=1; sleep "${MERGE_SPRINT_POLL_S:-30}"; continue; fi
          local why; why=$(eject_reason "$pr")
          ledger event=QUEUE_EJECT pr="$pr" reason="$why"
          # Sin evento de expulsión no se da por buena la lectura: dequeue verifica que ni está ni puede volver a entrar.
          queue_settle "$pr" "$tier" "$s" "$eq" "$jr" cola_expulsada "$why"; ok=1; break ;;
        *) anomaly cola_ilegible "$pr" ;;
      esac
    done
    [[ -n "$ok" ]] || queue_settle "$pr" "$tier" "$s" "$eq" "$jr" cola_agotada
  done
}

try_merge() {  # try_merge <pr> <head> <tier> [to] → RESULT=merged|awaiting_judge|<motivo>; CUR, EQ, AWAIT_TO
  # <head>: sha revisado del manifiesto. <to>: head con veredicto SAFE (§2.7); tras él solo cabe un merge de main (§2.6).
  # Si main avanza durante la espera de CI (otro merge), GitHub rechaza el merge por desfase:
  # se re-sincroniza y se vuelve a esperar, hasta MERGE_SPRINT_TRIES intentos.
  local pr="$1" head="$2" tier="$3" to="${4:-}" try rs cur tt pf refs
  RESULT=""; CONFLICT_FILES=""; REG_HASHES=""
  # refs: lista congelada en el manifiesto (cubierta por el digest); nunca el título ni el cuerpo de la PR.
  refs=$(python3 -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1]).get("refs",[]),separators=(",",":")))' "$(mf_entry "$pr")") || anomaly manifiesto_ilegible "$pr"
  for try in $(seq 1 "${MERGE_SPRINT_TRIES:-3}"); do
    # Modo cola: nunca se re-sincroniza (la cola prueba la PR sobre main al día).
    if [[ "$RESYNC" == 1 && "$QUEUE" != 1 ]]; then
      # En la cola del juez la rama ya está en <to> (SAFE): el delta de registros sale de <to>, no de H0.
      resync "$pr" "${to:-$head}" "$refs"; rs=$?
      case $rs in 0) ;; 2) RESULT=conflicto_real; return ;; 3) RESULT=confidencialidad; return ;; *) RESULT=resync_fallo; return ;; esac
      sleep "${MERGE_SPRINT_CI_SETTLE_S:-60}"
    fi
    cur=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid)
    git -C "$GITROOT" fetch -q origin 2>/dev/null
    if head_equivalent "$head" "$cur" "$refs"; then
      EQ=$EQK
    elif [[ -n "$to" ]] && head_equivalent "$to" "$cur" "$refs"; then
      EQ=judge_safe
    else
      tt=$(equiv_tree "$head" "$cur") || { RESULT=equivalencia_ilegible; return; }
      pf=$(judge_prefilter "$tt" "$cur" "$tier" "$(mf_entry "$pr")") || anomaly judge_prefiltro_fallo "$pr"
      # Derivados o registros manipulados tras la revisión: la PR se aparca; el resto del sprint sigue.
      [[ "$pf" != prefiltro_solo_derivados ]] || { RESULT=derivados_no_equivalentes; return; }
      [[ "$tier" != 4 ]] || { RESULT=externo_obsoleto; return; }  # tier 4 no puede degradar al juez Claude
      [[ -z "$pf" ]] || anomaly "judge_$pf" "$pr"    # el prefiltro para sin consultar al juez (AC-11)
      judge_request "$pr" "$head" "$cur" "$tt" "$tier" || anomaly judge_solicitud_fallo "$pr"
      AWAIT_TO="$cur"; RESULT=awaiting_judge; return
    fi
    # Último punto antes del merge: la cabeza que se va a fusionar (tras resync o espera de CI) no puede tener HOLD.
    hold_blocks "$pr" "$head" "$cur" && { RESULT=revision; return; }
    delegation_digest_guard || anomaly delegation_policy_cambiada "$pr"
    if merge_at "$pr" "$cur"; then CUR="$cur"; RESULT=merged; [[ "$QUEUE" == 1 ]] && RESULT=queued; return; fi
    RESULT=$FAIL
    if [[ "$RESYNC" == 1 && "$QUEUE" != 1 && ( "$FAIL" == *:DIRTY || "$FAIL" == *:BEHIND ) ]]; then
      ledger event=RETRY pr="$pr" try="$try" reason=main_movido; RESULT=main_movido_sin_converger; continue
    fi
    return
  done
}

cmd_run() {
  # Primera línea: cualquier valor distinto de vacío o 0 (1, 2, true, 02, espacios…) se niega antes de leer nada más.
  [[ -z "${MERGE_SPRINT_TEST_MODE:-}" || "${MERGE_SPRINT_TEST_MODE}" == 0 ]] || die "modo de prueba no puede fusionar" 3
  [[ -f "$MANIFEST" ]] || die "sin manifiesto" 3
  if [[ "$(python3 -c 'import json,sys; print(json.dumps("delegation" in json.load(open(sys.argv[1]))))' "$MANIFEST" 2>/dev/null)" == true ]]; then
    delegation_policy_enabled || die "manifiesto delegado sin digest SE-488 fijado" 3
    DELEGATED=1
    [[ -n "$DELEGATION_CONFIG" ]] || die "manifiesto delegado sin configuración SE-488" 3
  else
    [[ -f "$GRANT" ]] || die "sin grant ni delegación vigente" 3
  fi
  exec 9>"$HOME_MS/run.lock"; flock -n 9 || die "otro sprint en curso" 3
  verify_chain "$LEDGER" || die "ledger manipulado" 4
  verify_chain "$REG" || die "registro de revisiones manipulado" 4
  verify_chain "$EREG" || die "registro externo manipulado" 4
  verify_chain "$JREG" || die "registro de veredictos del juez manipulado" 4
  DIGEST=$(sha < "$MANIFEST")
  if (( DELEGATED )); then
    local planned_id planned_ref
    planned_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["delegation"]["id"])' "$MANIFEST") || die "delegación ilegible en manifiesto" 4
    planned_ref=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["delegation"]["receipt_ref"])' "$MANIFEST") || die "delegación ilegible en manifiesto" 4
    DELEGATION_JSON=$(delegation_check) || die "delegación SE-488 revocada o ilegible: $DELEGATION_JSON" 3
    delegation_load_fields || die "recibo de delegación mal formado" 3
    [[ "$DELEGATION_ID" == "$planned_id" && "$DELEGATION_REF" == "$planned_ref" ]] || die "delegación cambió desde plan; vuelva a planificar" 3
    GRANT_ID="delegation:$DELEGATION_ID"
  else
    [[ "$DIGEST" == "$(grant_field digest)" ]] || die "manifiesto alterado tras el grant" 4
    # Solicitudes al juez acotadas a este grant (§2.7): las de grants anteriores nunca se reutilizan.
    GRANT_ID=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("id") or d["digest"][:12])' "$GRANT")
  fi
  delegation_digest_guard || die "la política de delegación de origin/main cambió desde planificar" 3
  JDIR="$HOME_MS/judge/$GRANT_ID"
  local allowed; allowed=$(policy allowed_tiers) || exit 2; (( DELEGATED == 0 )) || allowed="1,2,3,4"
  stop_gate   # un sprint parado (anomalía o main no verde) no se reanuda con el mismo grant
  queue_mode && QUEUE=1
  MERGED=$(merged_count)
  local run_receipt=(); (( DELEGATED == 0 )) || run_receipt+=(delegation_receipt="$DELEGATION_REF")
  ledger event=RUN digest="$DIGEST" mode="$( [[ "$QUEUE" == 1 ]] && echo cola || echo serie )" candidates="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["prs"]))' "$MANIFEST")" "${run_receipt[@]}"
  # La base de la equivalencia y del juez es la congelada en el manifiesto, no la del entorno.
  [[ "$(mf base)" == "$BASE" ]] || anomaly base_distinta
  [[ "$(mf judge_min)" == "$JUDGE_MIN" ]] || anomaly judge_min_distinto
  # El ejecutor, el clasificador y las reservas F5 que corren deben ser los blobs congelados en el manifiesto (AC-17).
  [[ "$(git hash-object "$ROOT/scripts/merge-sprint.sh")" == "$(mf runner_blob)" ]] || anomaly blob_ejecutor
  [[ "$(git hash-object "$ROOT/scripts/risk-tier.py")" == "$(mf classifier_blob)" ]] || anomaly blob_clasificador
  [[ "$(git hash-object "$ROOT/scripts/f5-state.sh")" == "$(mf f5_blob 2>/dev/null)" ]] || anomaly blob_f5
  # SE-500 S2: el resolutor que corre es una copia del del ejecutor con el blob del manifiesto; el de la rama de
  # la PR nunca se ejecuta. Los generadores salen del commit de main congelado, en un worktree propio.
  mkdir -p "$HOME_MS/frozen-bin" && cp "$ROOT/scripts/merge-registry-resolve.py" "$HOME_MS/frozen-bin/resolver.py" || anomaly blob_resolutor
  RESOLVER="$HOME_MS/frozen-bin/resolver.py"
  [[ "$(git hash-object "$RESOLVER")" == "$(mf resolver_blob 2>/dev/null)" ]] || anomaly blob_resolutor
  frozen_extract "$(mf main_commit 2>/dev/null)" run || anomaly codigo_congelado_ilegible
  check_required
  if [[ "$QUEUE" == 1 ]]; then
    # La cola fusiona con su propio método. Solo squash: con merge commit los commits intermedios de cada PR entrarían
    # en la historia de main (repo público), y el escaneo de confidencialidad solo mira el diff neto.
    local qm; qm=$(queue_method)
    [[ -n "$qm" ]] || anomaly cola_no_activa
    [[ "$qm" == SQUASH ]] || anomaly cola_metodo_no_squash
  fi
  # SE-500 S3: run sigue el `order` congelado (en el digest) y no reordena. Debe ser una permutación exacta de
  # las PR del manifiesto; si falta, sobra, se repite (en order o en prs) o no es una lista de enteros, anomalía.
  # Las PR que pasan a awaiting_judge salen de la primera pasada y van a la cola del juez (SE-433 §2.7).
  local entries; entries=$(python3 -c 'import json,sys
d=json.load(open(sys.argv[1])); o=d["order"]; ns=[p["pr"] for p in d["prs"]]; by={p["pr"]:p for p in d["prs"]}
# Se compara con la lista de PR, no con el dict: el dict perdería en silencio una entrada repetida.
if not isinstance(o,list) or any(type(n) is not int for n in o) or len(o)!=len(set(o)) or sorted(o)!=sorted(ns): sys.exit(1)
for n in o: p=by[n]; print(p["pr"],p["head"],p["tier"],p["base_ref"],p["head_repo"],p["reopens"])' "$MANIFEST") \
    || anomaly manifiesto_ilegible
  # D6: la etiqueta merge-sprint:<id> pausa el auto-rebase de los PRs del manifiesto mientras dura el run.
  local label="merge-sprint:${DIGEST:0:12}" pr head tier base hrepo reopens st
  $GH label create "$label" -R "$REPO" --force --description "SE-433: auto-rebase en pausa" >/dev/null 2>&1 || anomaly etiqueta_fallida
  trap on_exit EXIT
  while read -r pr _; do
    [[ -n "$pr" ]] || continue
    # Sin estado legible no se sabe si hay que pausar su auto-rebase: para, no lo deja sin etiqueta.
    st=$($GH pr view "$pr" -R "$REPO" --json state --jq .state) && [[ -n "$st" ]] || anomaly etiqueta_fallida "$pr"
    [[ "$st" == OPEN ]] || continue
    # API REST de etiquetas: `gh pr edit` falla desde la deprecación de Projects (classic) en GraphQL.
    $GH api -X POST "repos/$REPO/issues/$pr/labels" -f "labels[]=$label" >/dev/null 2>&1 || anomaly etiqueta_fallida "$pr"
    LABELED="$LABELED $pr"
  done <<<"$entries"
  local awaiting=""   # PRs en awaiting_judge: vuelven al final de la cola (§2.7)
  while read -r pr head tier base hrepo reopens; do
    [[ -z "$pr" ]] && continue
    sprint_gate
    local state; state=$($GH pr view "$pr" -R "$REPO" --json state --jq .state)
    if [[ "$state" == MERGED ]]; then
      # Reconciliación tras una caída (AC-25/26): solo una reserva submitted de este grant lo hace propio.
      # Además, el merge real debe ser del SHA reservado y de la cuenta del ejecutor; si no, es ajeno.
      local rs_sha
      case "$(f5 status pr.merge "$pr")" in
        closed) continue ;;   # ya mergeado y registrado (close va después del ledger)
        submitted) rs_sha=$(reconcilable "$pr") || anomaly merge_externo "$pr"
                   echo "  #$pr mergeado sin registrar: reconciliado con la reserva F5"
                   record_merge "$pr" "$tier" "$rs_sha" reconciled; continue ;;
        *) anomaly merge_externo "$pr" ;;
      esac
    fi
    # Cerrado: se aparca sin leer metadatos (un fork borrado no los tiene y no debe parar el sprint).
    [[ "$state" == OPEN ]] || { park "$pr" no_abierto; continue; }
    local meta; meta=$(pr_meta "$pr") || anomaly pr_ilegible "$pr"
    [[ "$meta" == "$base $hrepo $reopens" ]] || anomaly "pr_alterado" "$pr"   # base, repo de head o reabierto (AC-18)
    local t; t=$(pr_tier "$pr")
    (( t <= tier )) && [[ ",$allowed," == *",$t,"* ]] || { park "$pr" "tier_$t"; continue; }
    if (( t == 4 )); then
      pr_core "$pr" && { park "$pr" tier_4_nucleo; continue; }
      tier4_gate "$pr" "$head" || { park "$pr" tier4_gate; continue; }
    fi
    reviews_ok "$pr" "$head" "$tier" || { park "$pr" revision; continue; }
    # Solicitud al juez de este grant para el head actual: se espera su veredicto, sin re-sincronizar.
    # Si el head se movió después, la solicitud es obsoleta y el head nuevo se evalúa de cero (§2.7).
    local h_now; h_now=$($GH pr view "$pr" -R "$REPO" --json headRefOid --jq .headRefOid)
    # Incidente #1642: un HOLD registrado tras el plan (sobre la cabeza de ahora u otra posterior a la revisión) aparca.
    hold_blocks "$pr" "$head" "$h_now" && { park "$pr" revision; continue; }
    [[ -f "$JDIR/$pr-$h_now.request.json" ]] && { awaiting="$awaiting $pr:$tier:$h_now"; continue; }
    try_merge "$pr" "$head" "$tier"
    case "$RESULT" in
      awaiting_judge) awaiting="$awaiting $pr:$tier:$AWAIT_TO" ;;
      merged) record_merge "$pr" "$t" "$CUR" "$EQ" ;;
      queued) queue_set "$pr:$t:$CUR:$EQ:" ;;
      *) park "$pr" "${RESULT%%:*}" "$CONFLICT_FILES" ;;
    esac
  done <<<"$entries"
  queue_drain
  # Cola del juez: SAFE → re-sync con main si hace falta (sin código nuevo sobre `to`), CI nueva y merge;
  # cualquier otra cosa para el sprint.
  local item req v to h0 tt pf qft done_q="" again=""
  for item in $awaiting; do
    IFS=: read -r pr tier to <<<"$item"
    req="$JDIR/$pr-$to.request.json"
    h0=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["head"])' "$(mf_entry "$pr")") || anomaly manifiesto_ilegible "$pr"
    qft=$(python3 -c 'import json,sys; q=json.load(open(sys.argv[1])); print(q["pr"], q["from"], q["to"], q["tier"], q["requested_epoch"])' "$req") || anomaly judge_solicitud_ilegible "$pr"
    [[ "${qft% *}" == "$pr $h0 $to $tier" ]] || anomaly judge_from_to "$pr"
    # La solicitud vive en el directorio de estado: se recalcula entera (prefiltro, diff, autores, revisiones)
    # y debe coincidir con la guardada; si no, alguien la cambió después de emitirla.
    git -C "$GITROOT" fetch -q origin 2>/dev/null
    tt=$(equiv_tree "$h0" "$to") || anomaly judge_solicitud_alterada "$pr"
    pf=$(judge_prefilter "$tt" "$to" "$tier" "$(mf_entry "$pr")") || anomaly judge_prefiltro_fallo "$pr"
    [[ -z "$pf" ]] || anomaly "judge_$pf" "$pr"
    [[ "$(judge_request_body "$pr" "$h0" "$to" "$tt" "$tier" "${qft##* }")" == "$(cat "$req")" ]] || anomaly judge_solicitud_alterada "$pr"
    for _ in $(seq 1 "${MERGE_SPRINT_JUDGE_POLLS:-120}"); do
      watch_gate
      v=$(judge_verdict "$req") || anomaly judge_verificacion_fallo "$pr"
      [[ "$v" != PENDING ]] && break; sleep "${MERGE_SPRINT_POLL_S:-30}"
    done
    ledger event=JUDGE_VERDICT pr="$pr" verdict="$v" request="$req"
    if [[ "$v" == PENDING ]]; then
      # Los PRs que siguen esperando al juez conservan la etiqueta: el auto-rebase no debe mover su head (D6).
      local w; for w in $awaiting; do [[ " $done_q " == *" ${w%%:*} "* ]] || keep_label "${w%%:*}"; done
      for w in $again; do keep_label "$w"; done
      queue_drain   # las ya encoladas se resuelven antes de la pausa
      ledger event=PAUSE reason=awaiting_judge pr="$pr"; echo "sprint en pausa: #$pr espera al juez"; exit 6
    fi
    done_q="$done_q $pr"
    [[ "$v" == SAFE:* ]] || anomaly "${v#STOP:}" "$pr"
    sprint_gate
    try_merge "$pr" "$h0" "$tier" "$to"
    case "$RESULT" in
      merged) record_merge "$pr" "$tier" "$CUR" "$EQ" "${v#SAFE:}" ;;
      queued) queue_set "$pr:$tier:$CUR:$EQ:${v#SAFE:}" ;;
      awaiting_judge) again="$again $pr" ;;   # código nuevo tras el SAFE: solicitud nueva, se evalúa de cero
      *) park "$pr" "${RESULT%%:*}" "$CONFLICT_FILES" ;;
    esac
  done
  queue_drain
  if [[ -n "$again" ]]; then
    local w; for w in $again; do keep_label "$w"; done
    ledger event=PAUSE reason=awaiting_judge pr="${again# }"; echo "sprint en pausa:$again espera al juez"; exit 6
  fi
  ledger event=END merged="$MERGED"; echo "sprint terminado: $MERGED merges"
}

cmd_report() {
  [[ -s "$LEDGER" ]] || { echo "sin actividad"; return 0; }
  python3 - "$LEDGER" <<'PY'
import json, sys
from datetime import datetime
ev = [json.loads(l) for l in open(sys.argv[1])]
m = [e for e in ev if e.get("event") == "MERGED"]; p = [e for e in ev if e.get("event") == "PARK"]
s = [e for e in ev if e.get("event") in ("STOP", "END")]
print(f"merges: {len(m)} · aparcados: {len(p)}")
for e in m: print(f"  MERGED #{e['pr']} tier {e['tier']} → {e['merge_commit'][:8]}")
for e in p: print(f"  aparcado #{e['pr']}: {e['reason']}" + (f" ({e['files']})" if e.get("files") else ""))
if s: print(f"fin: {s[-1].get('reason', 'completo')}")
# SE-500: métricas por tanda (manifiesto = digest). M1 merges frente a candidatas que llegaron a decidirse,
# sin contar CI roja; M2 integraciones administrativas sin revisión nueva (registry_merge); M3 grants y minutos
# desde el primer grant hasta el último merge.
t = lambda e: datetime.strptime(e["ts"], "%Y-%m-%dT%H:%M:%SZ")
digests = []
for e in ev:
    if e.get("event") == "GRANT" and e.get("digest") and e["digest"] not in digests: digests.append(e["digest"])
tm = tc = 0
for d in digests:
    md = [e for e in m if e.get("digest") == d]
    first_run = next((i for i, e in enumerate(ev) if e.get("event") == "RUN" and e.get("digest") == d), None)
    merged_prs = {e["pr"] for e in md}
    parked = {e["pr"] for i, e in enumerate(ev) if first_run is not None and i > first_run and e.get("event") == "PARK"
              and e.get("reason") != "ci_roja" and e["pr"] not in merged_prs
              and all(x.get("digest") in (None, d) for x in ev[first_run:i] if x.get("event") == "RUN")}
    cand = len(merged_prs | parked)
    tm += len(md); tc += cand
    g = [e for e in ev if e.get("event") == "GRANT" and e.get("digest") == d]
    mins = f"{(t(md[-1]) - t(g[0])).total_seconds() / 60:.0f} min" if md else "sin merges"
    print(f"tanda {d[:12]}: M1 {len(md)}/{cand} · M2 {sum(e.get('equivalence') == 'registry_merge' for e in md)} "
          f"registry_merge · M3 {len(g)} grant(s), {mins}")
print(f"M1 total: {tm}/{tc}" + (f" ({tm / tc:.2f})" if tc else "") + " sin contar CI roja")
print(f"M2 total: {sum(e.get('equivalence') == 'registry_merge' for e in m)} integraciones registry_merge sin revisión nueva")
print(f"M3 total: {sum(1 for e in ev if e.get('event') == 'GRANT')} grant(s) para {len(m)} merge(s)")
PY
}

case "${1:-}" in
  review-register) shift; [[ $# -eq 2 ]] || die "uso: review-register <pr> <informe>"; cmd_review_register "$@" ;;
  external-review) shift; [[ $# -eq 1 ]] || die "uso: external-review <pr>"; cmd_external_review "$1" ;;
  external-check) shift; [[ $# -eq 2 ]] || die "uso: external-check <pr> <sha>"; verify_chain "$EREG" || die "registro externo manipulado" 4; [[ "$($GH pr view "$1" -R "$REPO" --json headRefOid --jq .headRefOid)" == "$2" ]] || die "SHA no es la cabeza vigente" 3; tier4_gate "$1" "$2" || die "sin OK externo válido" 3 ;;
  plan) cmd_plan ;;
  grant) [[ $# -eq 2 ]] || die "uso: grant <manifest-digest>"; cmd_grant "$2" ;;
  run) cmd_run ;;
  status) [[ -f "$GRANT" ]] && cat "$GRANT" || echo "sin grant"; [[ -e "$STOPF" ]] && echo "STOP activo" ;;
  stop) touch "$STOPF"; ledger event=STOP_REQUEST; echo "STOP solicitado" ;;
  revoke) ( flock -x 7 && mv "$GRANT" "$HOME_MS/grant.revoked.$(date +%s)" 2>/dev/null ) 7>"$GRANT.lock"; ledger event=REVOKE; echo "grant revocado" ;;
  report) cmd_report ;;
  # SE-512 S1: grant de política (plan, petición de aprobación SE-488 y verificación). Sin run ni fusiones.
  policy-plan|policy-request|policy-verify) sub="${1#policy-}"; shift
    MERGE_SPRINT_HOME="$HOME_MS" MERGE_SPRINT_GIT_ROOT="$GITROOT" MERGE_SPRINT_ORCHESTRATOR="$ORCH" GH="$GH" \
      exec python3 "$ROOT/scripts/merge-sprint-policy.py" "$sub" "$@" ;;
  verify-ledger) verify_chain "$LEDGER" && verify_chain "$REG" && verify_chain "$JREG" && verify_chain "$EREG" && echo "íntegro" || die "cadena rota" 4 ;;
  *) die "uso: merge-sprint.sh review-register|external-review|external-check|plan|grant|run|status|stop|revoke|report|verify-ledger|policy-plan|policy-request|policy-verify" ;;
esac
