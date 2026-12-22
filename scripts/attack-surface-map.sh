#!/usr/bin/env bash
# attack-surface-map.sh — SE-243 Attack Surface Mapping
# Maps attack surface using subfinder, httpx, theHarvester, dnstwist
# REQUIRES: output/security/authorization-{target}.txt with "AUTHORIZED"
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/uint.sh
source "${SCRIPT_DIR}/lib/uint.sh" || exit 2
OUTPUT_DIR="${REPO_ROOT}/output/security"
DATE_STAMP=$(date +%Y%m%d)

TARGET=""
TOOLS="subfinder,httpx,theharvester,dnstwist"

usage() {
  echo "Usage: $0 --target <domain> [--tools subfinder,httpx,theharvester,dnstwist]"
  echo ""
  echo "Requires authorization file: output/security/authorization-{target}.txt"
  echo "Create it with: scripts/surface-map-authorize.sh --target <domain>"
  exit 1
}

# --target is a DNS name: it ends up in a file path and in tool argv, so
# anything else (path separators, leading '-', spaces, quotes) is rejected.
valid_target() {
  local t="$1"
  [[ ${#t} -le 253 ]] || return 1
  [[ "$t" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]
}

# --tools: lista cerrada. Un nombre desconocido o vacío no puede acabar en "complete".
validate_tools() {
  local list="$1" t
  [[ -n "${list}" ]] || { echo "ERROR: --tools is empty"; usage; }
  local IFS=','
  local -a items
  read -ra items <<< "${list}"
  [[ "${list}" != *,, && "${list}" != ,* && "${list}" != *,,* && "${list}" != *, ]] || { echo "ERROR: --tools has an empty entry: ${list}"; usage; }
  for t in "${items[@]}"; do
    case "${t}" in
      subfinder|httpx|theharvester|dnstwist) ;;
      *) echo "ERROR: Unknown tool: ${t}"; usage ;;
    esac
  done
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --target) [[ $# -ge 2 ]] || { echo "ERROR: --target needs a value"; usage; }; TARGET="$2"; shift 2 ;;
      --tools)  [[ $# -ge 2 ]] || { echo "ERROR: --tools needs a value"; usage; }; TOOLS="$2";  shift 2 ;;
      -h|--help) usage ;;
      *) echo "Unknown option: $1"; usage ;;
    esac
  done
  [[ -z "${TARGET}" ]] && { echo "ERROR: --target is required"; usage; }
  valid_target "${TARGET}" || { echo "ERROR: --target must be a domain name: ${TARGET}"; usage; }
  validate_tools "${TOOLS}"
}

check_authorization() {
  local target="$1"
  local auth_file="${OUTPUT_DIR}/authorization-${target}.txt"

  if [[ ! -f "${auth_file}" ]]; then
    echo "ERROR: Authorization file not found: ${auth_file}"
    echo ""
    echo "To authorize scanning of '${target}', run:"
    echo "  bash scripts/surface-map-authorize.sh --target ${target}"
    echo ""
    echo "Only scan domains you own or have explicit written permission to scan."
    exit 1
  fi

  # The first line must be exactly AUTHORIZED: "NOT AUTHORIZED" or
  # "UNAUTHORIZED" contain the word but are not a grant.
  local first_line=""
  IFS= read -r first_line < "${auth_file}" || true
  if [[ "${first_line%$'\r'}" != "AUTHORIZED" ]]; then
    echo "ERROR: Authorization file does not contain 'AUTHORIZED': ${auth_file}"
    exit 1
  fi

  # Verify file is not older than 30 days
  local file_epoch
  file_epoch=$(stat -c %Y "${auth_file}" 2>/dev/null || stat -f %m "${auth_file}" 2>/dev/null)
  local now_epoch
  now_epoch=$(date +%s)
  local max_age=$((30 * 24 * 3600))
  local age=$(( now_epoch - file_epoch ))

  if [[ ${age} -gt ${max_age} ]]; then
    echo "ERROR: Authorization file is older than 30 days (${auth_file})"
    echo "Re-authorize by running: bash scripts/surface-map-authorize.sh --target ${target}"
    exit 1
  fi

  echo "[auth] Authorization verified for target: ${target}"
}

# Cada run_* devuelve 0 (ok), 1 (la herramienta falló), 2 (no hay herramienta
# ni Docker) o 3 (httpx sin entrada). main() conserva el estado de cada
# herramienta seleccionada, lo vuelca en el informe y sale con rc != 0 si
# alguna requerida falla o falta (auditoría Codex bc04e00, P1).
# $1 = nombre, $2 = rc; imprime Done/FAILED.
report_rc() {
  require_uint rc "$2"
  [[ "$2" -eq 0 ]] && echo "[$1] Done ($3)" || echo "[$1] FAILED (rc=$2)"
}

run_subfinder() {
  local target="$1"
  local outfile="$2"
  local rc=0
  echo "[subfinder] Starting subdomain enumeration..."
  if command -v subfinder &>/dev/null; then
    subfinder -d "${target}" -silent -o "${outfile}" 2>/dev/null || rc=$?
    report_rc subfinder "${rc}" "native binary"
  elif docker info &>/dev/null 2>&1; then
    docker run --rm "projectdiscovery/subfinder" -d "${target}" -silent 2>/dev/null > "${outfile}" || rc=$?
    report_rc subfinder "${rc}" "Docker fallback"
  else
    echo "[subfinder] MISSING — required tool not available (no binary, no Docker)"
    return 2
  fi
  [[ ${rc} -eq 0 ]] || return 1
}

run_httpx() {
  local infile="$1"
  local outfile="$2"
  local rc=0
  [[ ! -s "${infile}" ]] && { echo "[httpx] SKIP — no input"; return 3; }
  echo "[httpx] Probing HTTP endpoints..."
  if command -v httpx &>/dev/null; then
    httpx -l "${infile}" -silent -json -o "${outfile}" 2>/dev/null || rc=$?
    report_rc httpx "${rc}" "native binary"
  elif docker info &>/dev/null 2>&1; then
    docker run --rm -i "projectdiscovery/httpx" -silent -json < "${infile}" > "${outfile}" 2>/dev/null || rc=$?
    report_rc httpx "${rc}" "Docker fallback"
  else
    echo "[httpx] MISSING — required tool not available"
    return 2
  fi
  [[ ${rc} -eq 0 ]] || return 1
}

run_theharvester() {
  local target="$1"
  local outdir="$2"
  local rc=0
  echo "[theHarvester] Gathering OSINT..."
  if command -v theHarvester &>/dev/null; then
    theHarvester -d "${target}" -b bing,crtsh -f "${outdir}/harvest" 2>/dev/null || rc=$?
    report_rc theHarvester "${rc}" "native binary"
  elif docker info &>/dev/null 2>&1; then
    docker run --rm "secsi/theharvester" -d "${target}" -b bing,crtsh 2>/dev/null > "${outdir}/harvest.txt" || rc=$?
    report_rc theHarvester "${rc}" "Docker fallback"
  else
    echo "[theHarvester] MISSING — required tool not available"
    return 2
  fi
  [[ ${rc} -eq 0 ]] || return 1
}

run_dnstwist() {
  local target="$1"
  local outfile="$2"
  local rc=0
  echo "[dnstwist] Detecting typosquatting domains..."
  if command -v dnstwist &>/dev/null; then
    dnstwist --registered --format json "${target}" 2>/dev/null > "${outfile}" || rc=$?
    report_rc dnstwist "${rc}" "native binary"
  elif docker info &>/dev/null 2>&1; then
    docker run --rm "elceef/dnstwist" --registered --format json "${target}" 2>/dev/null > "${outfile}" || rc=$?
    report_rc dnstwist "${rc}" "Docker fallback"
  else
    echo "[dnstwist] MISSING — required tool not available"
    return 2
  fi
  [[ ${rc} -eq 0 ]] || return 1
}

# rc de run_* -> ok|failed|missing. El rc 3 (httpx sin entrada) lo resuelve
# main: «skipped» solo si subfinder corrió bien y no encontró nada.
status_word() {
  case "$1" in 0) echo ok ;; 2) echo missing ;; *) echo failed ;; esac
}

main() {
  parse_args "$@"

  # Ensure output dir exists
  mkdir -p "${OUTPUT_DIR}"

  # Authorization gate
  check_authorization "${TARGET}"

  local report_dir="${OUTPUT_DIR}/attack-surface-${TARGET}-${DATE_STAMP}"
  mkdir -p "${report_dir}/raw"

  local subdomains_file="${report_dir}/subdomains.txt"
  local httpx_file="${report_dir}/raw/httpx.json"
  local dnstwist_file="${report_dir}/raw/dnstwist.json"
  local harvest_dir="${report_dir}/raw"

  echo "[attack-surface-map] Target: ${TARGET}"
  echo "[attack-surface-map] Report: ${report_dir}"

  # Run requested tools
  local overall="complete" tool_json="" rc st
  SUBFINDER_STATUS=""
  IFS=',' read -ra TOOL_LIST <<< "${TOOLS}"
  for tool in "${TOOL_LIST[@]}"; do
    rc=0
    case "${tool}" in
      subfinder)      run_subfinder "${TARGET}" "${subdomains_file}" || rc=$? ;;
      httpx)          run_httpx "${subdomains_file}" "${httpx_file}" || rc=$? ;;
      theharvester)   run_theharvester "${TARGET}" "${harvest_dir}" || rc=$? ;;
      dnstwist)       run_dnstwist "${TARGET}" "${dnstwist_file}" || rc=$? ;;
      *)              echo "[warn] Unknown tool: ${tool}"; overall="incomplete"; continue ;;
    esac
    if [[ "${rc}" -eq 3 ]]; then
      # sin entrada: vacío legítimo solo si subfinder ya corrió bien
      if [[ "${SUBFINDER_STATUS}" == ok ]]; then st="skipped"; else st="failed"; fi
    else
      st=$(status_word "${rc}")
    fi
    [[ "${tool}" == subfinder ]] && SUBFINDER_STATUS="${st}"
    [[ "${st}" == ok || "${st}" == skipped ]] || overall="incomplete"
    tool_json+="${tool_json:+, }\"${tool}\": \"${st}\""
  done

  # Build consolidated JSON report
  local report_json="${OUTPUT_DIR}/surface-map-${TARGET}-${DATE_STAMP}.json"
  local subcount=0
  [[ -f "${subdomains_file}" ]] && subcount=$(wc -l < "${subdomains_file}" | tr -d ' ')

  cat > "${report_json}" <<EOF
{
  "target": "${TARGET}",
  "date": "${DATE_STAMP}",
  "tools": "${TOOLS}",
  "status": "${overall}",
  "tool_status": {${tool_json}},
  "report_dir": "${report_dir}",
  "subdomains_found": ${subcount},
  "subdomains_file": "${subdomains_file}",
  "httpx_results": "${httpx_file}",
  "dnstwist_results": "${dnstwist_file}"
}
EOF

  echo "[attack-surface-map] Report written: ${report_json}"
  if [[ "${overall}" != "complete" ]]; then
    echo "[attack-surface-map] INCOMPLETE: a selected tool failed or is missing (see tool_status in the report)" >&2
    exit 1
  fi
  echo "[attack-surface-map] Done."
}

main "$@"
