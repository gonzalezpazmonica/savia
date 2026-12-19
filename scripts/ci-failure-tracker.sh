#!/usr/bin/env bash
# ci-failure-tracker.sh — Track CI pipeline failures for signal/noise analysis
# SPEC-SE-012 Module 2
#
# Usage:
#   ci-failure-tracker.sh record <pr-number>       Append current CI state of PR to log;
#                                                  for each red job also saves the evidence
#                                                  (sha, run, step, first failed assertion,
#                                                  local reproduction) read from its log now,
#                                                  because logs expire
#   ci-failure-tracker.sh last <pr-number>         Human-readable red-CI report for the next
#                                                  session (latest sha recorded for the PR)
#   ci-failure-tracker.sh health [--days N]        Show failure rates from log
#   ci-failure-tracker.sh top [--days N]           Top-5 recurring causes
#
# Log: $CLAUDE_PROJECT_DIR/output/ci-runs.jsonl (append-only, N3 local)
# Red-job evidence: $CLAUDE_PROJECT_DIR/output/ci-failures.jsonl (append-only, N3 local).
#   Separate file so `health`/`top` keep counting checks, not evidence lines.
#   Missing evidence is recorded as evidencia=ausente with the reason; nothing is invented.

set -uo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
LOG_FILE="$PROJECT_DIR/output/ci-runs.jsonl"
FAIL_FILE="$PROJECT_DIR/output/ci-failures.jsonl"
mkdir -p "$(dirname "$LOG_FILE")"

die() { echo "❌ $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "requires: $1"; }

# Conclusions that count as "red" for evidence capture (CANCELLED/SKIPPED do not).
_is_red() { [[ "$1" == "FAILURE" || "$1" == "TIMED_OUT" || "$1" == "STARTUP_FAILURE" ]]; }

# _normalize_log <raw> <out>: `job<TAB>step<TAB>ts msg` -> `step<TAB>msg`
_normalize_log() {
  awk -F'\t' 'NF >= 3 {
    m = $3; for (i = 4; i <= NF; i++) m = m "\t" $i
    sub(/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:.]*Z ?/, "", m)
    print $2 "\t" m
  }' "$1" > "$2"
}

# _normalize_api_log <raw> <out>: API log (`ts msg`, no job/step columns) -> `step<TAB>msg`.
# The step is the text of the latest `##[group]Run ...` header (e.g. "Run python3 -m unittest ...").
# Other groups (runner setup, nested checkout groups such as "Fetching the repository") are not steps.
_normalize_api_log() {
  awk 'BEGIN { step = "(sin paso)" } {
    sub(/\r$/, "")
    m = $0
    sub(/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:.]*Z ?/, "", m)
    if (m ~ /^##\[group\]Run /) { step = substr(m, 10) }
    print step "\t" m
  }' "$1" > "$2"
}

# _fetch_log <job_id> <run_url> <raw> <norm> <errf>
# 1) `gh run view --job --log-failed`; 2) if that fails or is empty (gh 2.46 returns
# rc=0 and no output for real jobs), the job logs API. Writes the normalized log to
# <norm>; on failure writes a motivo naming each route that failed to <errf>.
_fetch_log() {
  local job="$1" run_url="$2" raw="$3" norm="$4" errf="$5" why1="" why2="" repo=""
  if gh run view --job "$job" --log-failed > "$raw" 2> "$errf" && [[ -s "$raw" ]]; then
    _normalize_log "$raw" "$norm"
    [[ -s "$norm" ]] && return 0
    why1="log-failed con formato no reconocido"
  elif [[ -s "$errf" ]]; then
    why1="log-failed: $(head -n1 "$errf" | cut -c1-200)"
  else
    why1="log-failed: salida vacía"
  fi
  if [[ "$run_url" =~ ^https?://[^/]+/([^/]+/[^/]+)/actions/runs/ ]]; then
    repo="${BASH_REMATCH[1]}"
    if gh api "repos/$repo/actions/jobs/$job/logs" > "$raw" 2> "$errf" && [[ -s "$raw" ]]; then
      _normalize_api_log "$raw" "$norm"
      return 0
    fi
    if [[ -s "$errf" ]]; then
      why2="API de logs: $(head -n1 "$errf" | cut -c1-200)"
    else
      why2="API de logs: salida vacía"
    fi
  else
    why2="API de logs: no se pudo deducir el repositorio de la URL"
  fi
  printf 'no se pudo leer el log del job (%s; %s)' "$why1" "$why2" > "$errf"
  return 1
}

# _step_env <norm> <step>: non-secret NAME<TAB>VALUE of the first env: block of the step
_step_env() {
  awk -F'\t' -v step="$2" '
    $1 != step { next }
    state == 0 && $2 == "env:" { state = 1; next }
    state == 1 {
      if (match($2, /^  [A-Za-z_][A-Za-z0-9_]*: /)) {
        name = substr($2, 3, RLENGTH - 4); val = substr($2, RLENGTH + 1)
        if (name ~ /^(GITHUB_|RUNNER_|ACTIONS_)/) next
        if (toupper(name) ~ /TOKEN|SECRET|PASSWORD|PASS|KEY|CREDENTIAL/) next
        if (val == "***" || val == "") next
        print name "\t" val
      } else { state = 2 }
    }' "$1"
}

# _already_recorded <pr> <sha> <job_id>: true if complete evidence is already stored
# (`ausente` and `parcial` are retried on the next record)
_already_recorded() {
  [[ -s "$FAIL_FILE" ]] || return 1
  jq -e --argjson pr "$1" --arg sha "$2" --arg job "$3" \
    'select(.pr == $pr and .sha == $sha and .job_id == $job and .evidencia == "presente")' \
    "$FAIL_FILE" >/dev/null 2>&1
}

# _record_red <pr> <branch> <sha> <check> <workflow> <detailsUrl> <ts>
# Reads the failed-job log now and appends one evidence line to $FAIL_FILE.
# Returns 1 when skipped (already recorded).
_record_red() {
  local pr="$1" branch="$2" sha="$3" check="$4" workflow="$5" url="$6" now="$7"
  local run_id="" job_id="" run_url="" evid="presente" motivo=""
  local paso="" asercion="" repro=""

  if [[ "$url" =~ ^(.*/actions/runs/([0-9]+))/job/([0-9]+) ]]; then
    run_url="${BASH_REMATCH[1]}"; run_id="${BASH_REMATCH[2]}"; job_id="${BASH_REMATCH[3]}"
  fi
  if [[ -n "$job_id" ]] && _already_recorded "$pr" "$sha" "$job_id"; then
    return 1
  fi

  local raw norm errf
  raw=$(mktemp); norm=$(mktemp); errf=$(mktemp)
  if [[ -z "$job_id" ]]; then
    evid="ausente"; motivo="la URL del check no identifica run y job"
  elif ! _fetch_log "$job_id" "$run_url" "$raw" "$norm" "$errf"; then
    evid="ausente"; motivo=$(cat "$errf")
  else
    local nl
    nl=$(awk -F'\t' '$2 ~ /^not ok [0-9]+ / { print NR; exit }' "$norm")
    if [[ -n "$nl" ]]; then
      # BATS: first `not ok` line plus its `# ...` block (incl. "# (in test file ...)")
      local blk
      blk=$(tail -n +"$nl" "$norm" | awk -F'\t' 'NR == 1 { print; next } $2 ~ /^#/ && n < 10 { print; n++; next } { exit }')
      paso=$(head -n1 <<< "$blk" | cut -f1)
      asercion=$(cut -f2- <<< "$blk")
      local tname tfile
      tname=$(head -n1 <<< "$asercion" | sed -E 's/^not ok [0-9]+ //')
      if [[ "$asercion" =~ \(in\ test\ file\ ([^,]+),\ line ]]; then
        tfile="${BASH_REMATCH[1]}"
        local esc envs="" n v
        esc=$(printf '%s' "$tname" | sed -E 's/[][\\.*^$+?(){}|]/\\&/g' | sed "s/'/'\\\\''/g")
        while IFS=$'\t' read -r n v; do
          [[ -z "$n" ]] && continue
          envs+=$(printf '%s=%q ' "$n" "$v")
        done < <(_step_env "$norm" "$paso")
        repro="${envs}bats ${tfile} -f '${esc}'"
      else
        repro="sin orden automática: el log no indica el fichero de test; reproduce el paso '$paso' del job '$check'"
      fi
    else
      local errs
      # Anchor on the first `##[error]` line: its step is the red step. Look for the
      # failure only inside that step (the log may hold green noisy steps and nested
      # checkout groups), skipping the `##[group]Run` echo of the script, green `✅`
      # lines and substrings such as `pipefail` (whole words only). Prefer `❌`/`FAIL`
      # style lines; the `##[error]` line itself is the fallback.
      errs=$(awk -F'\t' '
        { st[NR] = $1; ms[NR] = $2; if (!e && $2 ~ /^##\[error\]/) e = NR }
        END {
          if (!e) exit
          s = e; while (s > 1 && st[s-1] == st[e]) s--
          skip = 0; n = 0
          for (i = s; i < e; i++) {
            if (ms[i] ~ /^##\[group\]Run /) { skip = 1; continue }
            if (skip && ms[i] ~ /^##\[endgroup\]/) { skip = 0; continue }
            if (skip || ms[i] ~ /✅/) continue
            if (ms[i] ~ /❌/ || ms[i] ~ /[A-Za-z](Error|Exception)([^A-Za-z]|$)/ || tolower(ms[i]) ~ /(^|[^a-z0-9_])(fail|failed|failure|failures|error|errors|fatal)([^a-z0-9_]|$)/) {
              if (n < 5) { print st[i] "\t" ms[i]; n++ }
            }
          }
          if (n == 0) print st[e] "\t" ms[e]
        }' "$norm")
      if [[ -n "$errs" ]]; then
        paso=$(head -n1 <<< "$errs" | cut -f1)
        asercion=$(cut -f2- <<< "$errs")
      else
        evid="parcial"
        motivo="el log no contiene ninguna línea ##[error]; no se puede atribuir el fallo a un paso. Se guardan las últimas 5 líneas del log"
        paso="(sin determinar)"
        asercion=$(tail -n5 "$norm" | cut -f2-)
      fi
      repro="sin orden automática: reproduce en local el paso '$paso' del job '$check' (workflow $workflow)"
    fi
  fi
  rm -f "$raw" "$norm" "$errf"

  jq -cn --arg ts "$now" --argjson pr "$pr" --arg branch "$branch" --arg sha "$sha" \
         --arg run_id "$run_id" --arg job_id "$job_id" --arg url "$run_url" --arg job_url "$url" \
         --arg job "$check" --arg workflow "$workflow" --arg paso "$paso" \
         --arg asercion "$asercion" --arg reproduccion "$repro" \
         --arg evidencia "$evid" --arg motivo "$motivo" \
    '{ts:$ts, pr:$pr, branch:$branch, sha:$sha, run_id:$run_id, job_id:$job_id, url:$url, job_url:$job_url,
      job:$job, workflow:$workflow, paso:$paso, asercion:$asercion, reproduccion:$reproduccion,
      evidencia:$evidencia, motivo:$motivo}' >> "$FAIL_FILE"
}

cmd_last() {
  local pr="${1:-}"
  [[ -z "$pr" ]] && die "usage: ci-failure-tracker.sh last <pr-number>"
  [[ "$pr" =~ ^[0-9]+$ ]] || die "el número de PR debe ser numérico (recibido: $pr)"
  need jq
  if [[ ! -s "$FAIL_FILE" ]] || ! jq -e --argjson pr "$pr" 'select(.pr == $pr)' "$FAIL_FILE" >/dev/null 2>&1; then
    echo "ℹ️  Sin rojos registrados para PR #$pr. Run: ci-failure-tracker.sh record $pr"
    return 0
  fi
  local sha
  sha=$(jq -r --argjson pr "$pr" 'select(.pr == $pr) | .sha' "$FAIL_FILE" | tail -n1)
  # Newest sha seen by `record` for this PR (ci-runs.jsonl): if it differs, the red may be fixed.
  local newest=""
  if [[ -s "$LOG_FILE" ]]; then
    newest=$(jq -r --argjson pr "$pr" 'select(.pr == $pr and (.sha // "") != "") | .sha' "$LOG_FILE" 2>/dev/null | tail -n1)
  fi
  jq -rs --argjson pr "$pr" --arg sha "$sha" --arg newest "$newest" '
    map(select(.pr == $pr and .sha == $sha))
    | group_by(if (.job_id // "") == "" then "job:" + .job else "id:" + .job_id end) | map(last) as $jobs
    | "PR #\($pr) · rama \($jobs[0].branch) · SHA probado: \(if $sha == "" then "(no disponible)" else $sha end)",
      (if $newest != "" and $newest != $sha then
        "AVISO: hay registros más recientes (SHA \($newest)) sin este rojo; puede estar ya corregido. Ejecuta: ci-failure-tracker.sh record \($pr)"
      else empty end),
      ($jobs[] |
        "",
        "Job rojo: \(.job)  (workflow \(.workflow))",
        "  Run: \(if .url == "" then "(no disponible)" else .url end)",
        "  Paso: \(if .paso == "" then "(no disponible)" else .paso end)",
        (if .evidencia == "ausente" then
          "  Evidencia: AUSENTE — \(.motivo)"
        else
          "  Primera aserción fallida:",
          (.asercion | split("\n") | map("    " + .) | join("\n")),
          "  Reproducir: \(.reproduccion)",
          "  Evidencia: \(.evidencia)\(if .motivo != "" then " — " + .motivo else "" end)"
        end))' "$FAIL_FILE"
}

cmd_record() {
  local pr="${1:-}"
  [[ -z "$pr" ]] && die "usage: ci-failure-tracker.sh record <pr-number>"
  need gh
  need jq

  local now
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # Fetch PR status; exit 0 even if no checks yet
  local json
  json=$(gh pr view "$pr" --json number,headRefName,headRefOid,statusCheckRollup 2>/dev/null) || {
    echo "⚠️  Could not fetch PR #$pr (may not exist or gh not authed)" >&2
    return 1
  }

  local branch
  branch=$(echo "$json" | jq -r '.headRefName')

  local sha
  sha=$(echo "$json" | jq -r '.headRefOid // ""')

  local count=0 reds=0
  while IFS=$'\t' read -r check workflow conclusion url; do
    [[ -z "$check" ]] && continue
    jq -cn --arg ts "$now" \
           --argjson pr "$pr" \
           --arg branch "$branch" \
           --arg check "$check" \
           --arg workflow "$workflow" \
           --arg conclusion "$conclusion" \
           --arg url "$url" \
           --arg sha "$sha" \
      '{ts:$ts, pr:$pr, branch:$branch, sha:$sha, workflow:$workflow, check:$check, conclusion:$conclusion, job_url:$url}' \
      >> "$LOG_FILE"
    count=$((count + 1))
    if _is_red "$conclusion"; then
      _record_red "$pr" "$branch" "$sha" "$check" "$workflow" "$url" "$now" && reds=$((reds + 1))
    fi
  done < <(echo "$json" | jq -r '
    .statusCheckRollup[]?
    | select(.conclusion != null)
    | [.name, (.workflowName // "-"), .conclusion, (.detailsUrl // "-")]
    | @tsv')

  echo "✓ Recorded $count checks for PR #$pr (branch: $branch) → $LOG_FILE ($reds rojos registrados → $FAIL_FILE)"
}

_filter_by_days() {
  # Stdin: JSONL log. Stdout: entries within last N days.
  local days="$1"
  [[ "$days" == "0" ]] && { cat; return; }
  local cutoff
  cutoff=$(date -u -d "$days days ago" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || \
           date -u -v-"${days}d" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)
  [[ -z "$cutoff" ]] && { cat; return; }
  jq -c --arg cutoff "$cutoff" 'select(.ts >= $cutoff)'
}

cmd_health() {
  local days=30
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --days) days="${2:-30}"; shift 2 ;;
      *) shift ;;
    esac
  done
  need jq

  if [[ ! -f "$LOG_FILE" ]]; then
    echo "ℹ️  No log yet at $LOG_FILE. Run: ci-failure-tracker.sh record <pr>"
    return 0
  fi

  local total failures
  total=$(_filter_by_days "$days" < "$LOG_FILE" | wc -l | tr -d ' ')
  failures=$(_filter_by_days "$days" < "$LOG_FILE" | jq -c 'select(.conclusion == "FAILURE")' | wc -l | tr -d ' ')

  if [[ "$total" == "0" ]]; then
    echo "ℹ️  No records in last $days days."
    return 0
  fi

  local fail_pct=0
  [[ "$total" -gt 0 ]] && fail_pct=$(( failures * 100 / total ))

  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "📊 CI Health — last $days days"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "  Total records ..... $total"
  echo "  Failures .......... $failures ($fail_pct%)"
  echo ""
  echo "  By check:"
  _filter_by_days "$days" < "$LOG_FILE" | jq -r '[.check, .conclusion] | @tsv' | \
    awk -F'\t' '
      { total[$1]++; if ($2 == "FAILURE") fail[$1]++ }
      END {
        for (c in total) {
          f = fail[c] + 0
          pct = (f * 100) / total[c]
          printf "    %-40s %3d runs  %3d fail  (%2d%%)\n", c, total[c], f, pct
        }
      }' | sort -k4 -nr
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

cmd_top() {
  local days=30
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --days) days="${2:-30}"; shift 2 ;;
      *) shift ;;
    esac
  done
  need jq

  [[ ! -f "$LOG_FILE" ]] && { echo "ℹ️  No log yet."; return 0; }

  echo "🔥 Top recurring failures (last $days days):"
  _filter_by_days "$days" < "$LOG_FILE" | \
    jq -r 'select(.conclusion == "FAILURE") | .check' | \
    sort | uniq -c | sort -rn | head -5 | \
    awk '{ printf "  %3d× %s\n", $1, substr($0, index($0,$2)) }'
}

case "${1:-}" in
  record)  shift; cmd_record "$@" ;;
  health)  shift; cmd_health "$@" ;;
  top)     shift; cmd_top "$@" ;;
  last)    shift; cmd_last "$@" ;;
  "")      die "usage: ci-failure-tracker.sh {record|health|top|last} [args]" ;;
  *)       die "unknown command: $1" ;;
esac
