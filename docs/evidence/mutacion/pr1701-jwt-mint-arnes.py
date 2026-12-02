#!/usr/bin/env python3
"""Arnés de mutación de docs/evidence/mutacion/pr1701-jwt-mint.md.

Cada mutante es un reemplazo literal único en una copia de la rama fuera del repo (nunca en el
worktree): cambia la línea, pasa las suites existentes y la suite nueva, y restaura la línea.

Uso (desde la raíz del repo):
  d="$(mktemp -d)"; git archive HEAD scripts tests docs | tar -x -C "$d"
  python3 docs/evidence/mutacion/pr1701-jwt-mint-arnes.py "$d" [A1 B6 ...]
Salida, una línea por mutante: id, suites existentes, suite nueva, primer test que falla.
"""
import subprocess, sys, pathlib

COPY = pathlib.Path(sys.argv[1])
NEW = ["tests/test-jwt-mint-json-claims.bats"]
OLD = ["tests/test-jwt-mint-injection.bats", "tests/test-spec-se-036-jwt-mint.bats",
       "tests/structure/test-jwt-mint-primitive.bats"]
J, E = "scripts/jwt-mint.sh", "scripts/enterprise/jwt-mint.sh"

M = [
 # ── líneas de #1701 en scripts/jwt-mint.sh ──
 ("A1", J, "jq -nc --arg e \"$msg\" '{ok:false, error:$e}'", "printf '{\"ok\":false,\"error\":\"%s\"}\\n' \"$msg\""),
 ("A2", J, "printf '%s' \"${1//$q/$q$q}\"", "printf '%s' \"$1\""),
 ("A3", J, "^[0-9a-f]{8}$ ]]; }", "[0-9a-f]{8}$ ]]; }"),
 ("A4", J, "^[0-9a-f]{8}$ ]]; }", "^[0-9a-f]{8} ]]; }"),
 ("A5", J, "^[0-9a-f]{8}$ ]]; }", "^[0-9a-f]{1,8}$ ]]; }"),
 ("A6", J, "^[0-9a-f]{8}$ ]]; }", "^[0-9a-fA-F]{8}$ ]]; }"),
 ("A7", J, "^[A-Za-z0-9:._,*-]{1,128}$ ]]", "[A-Za-z0-9:._,*-]{1,128}$ ]]"),
 ("A8", J, "^[A-Za-z0-9:._,*-]{1,128}$ ]]", "^[A-Za-z0-9:._,*-]{1,128} ]]"),
 ("A9", J, "^[A-Za-z0-9:._,*-]{1,128}$ ]]", "^[A-Za-z0-9:._,*\"-]{1,128}$ ]]"),
 ("A10", J, "^[A-Za-z0-9:._,*-]{1,128}$ ]]", "^[A-Za-z0-9:._,*-]{1,129}$ ]]"),
 ("A11", J, "^[A-Za-z0-9:._,*-]{1,128}$ ]]", "^[A-Za-z0-9:._,*| -]{1,128}$ ]]"),
 ("A12", J, "^[1-9][0-9]{0,6}$ ]]", "^[0-9][0-9]{0,6}$ ]]"),
 ("A13", J, "^[1-9][0-9]{0,6}$ ]]", "^[1-9][0-9]*$ ]]"),
 ("A14", J, "^[1-9][0-9]{0,6}$ ]]", "^[1-9][0-9]{0,6} ]]"),
 ("A15", J, "^[1-9][0-9]{0,6}$ ]]", "[1-9][0-9]{0,6}$ ]]"),
 ("A16", J, "  [[ -n \"$name\" ]] || _json_err \"missing --name\"\n  _valid_scope \"$scope\" || _json_err", "  [[ -n \"$name\" ]] || _json_err \"missing --name\"\n  true || _json_err"),
 ("A17", J, "'$(_sql_q \"$name\")'", "'${name}'"),
 ("A18", J, "\" \\\n    || _json_err \"could not store the key\"", "\""),
 ("A19", J, "jq -nc --arg p \"$key_prefix\" --arg k \"$key\" --arg n \"$name\" --arg s \"$scope\" \\\n      '{ok:true, data:{key_prefix:$p, key:$k, name:$n, scope:$s}}'",
            "printf '{\"ok\":true,\"data\":{\"key_prefix\":\"%s\",\"key\":\"%s\",\"name\":\"%s\",\"scope\":\"%s\"}}\\n' \"$key_prefix\" \"$key\" \"$name\" \"$scope\""),
 ("A20", J, "  [[ -n \"$key_prefix\" ]] || _json_err \"missing key_prefix argument\"\n  _valid_prefix \"$key_prefix\" || _json_err \"invalid key_prefix (8 hex chars)\"\n\n  local rows_affected",
            "  [[ -n \"$key_prefix\" ]] || _json_err \"missing key_prefix argument\"\n\n  local rows_affected"),
 ("A21", J, "jq -nc --arg p \"$key_prefix\" '{ok:true, data:{key_prefix:$p, status:\"revoked\"}}'",
            "printf '{\"ok\":true,\"data\":{\"key_prefix\":\"%s\",\"status\":\"revoked\"}}\\n' \"$key_prefix\""),
 ("A22", J, "  _valid_prefix \"$key_prefix\" || _json_err \"invalid key_prefix (8 hex chars)\"\n  _valid_ttl", "  _valid_ttl"),
 ("A23", J, "  _valid_ttl \"$ttl\" || _json_err \"invalid --ttl (positive integer seconds)\"\n", ""),
 ("A24", J, "  [[ -z \"$scope\" ]] || _valid_scope \"$scope\" || _json_err", "  true || _json_err"),
 ("A25", J, "  [[ -z \"$scope\" ]] || _valid_scope", "  [[ -n \"$scope\" ]] || _valid_scope"),
 ("A26", J, "payload_json=\"$(jq -nc --arg sub \"$key_prefix\" --arg scope \"$effective_scope\" --argjson iat \"$now\" --argjson exp \"$exp\" \\\n    '{sub:$sub, scope:$scope, iat:$iat, exp:$exp}')\"",
            "payload_json=\"$(printf '{\"sub\":\"%s\",\"scope\":\"%s\",\"iat\":%d,\"exp\":%d}' \"$key_prefix\" \"$effective_scope\" \"$now\" \"$exp\")\""),
 ("A27", J, " || _json_err \"could not build the JWT payload\"", ""),
 ("A28", J, "'$(_sql_q \"$effective_scope\")', ${ttl}", "'${effective_scope}', ${ttl}"),
 ("A29", J, "jq -nc --arg j \"$jwt\" --arg e \"$expires_at\" --arg s \"$effective_scope\" '{ok:true, data:{jwt:$j, expires_at:$e, scope:$s}}'",
            "printf '{\"ok\":true,\"data\":{\"jwt\":\"%s\",\"expires_at\":\"%s\",\"scope\":\"%s\"}}\\n' \"$jwt\" \"$expires_at\" \"$effective_scope\""),
 ("A30", J, "printf '%s' \"${1//$q/$q$q}\"", "printf '%s' \"${1//$q/\\\\$q}\""),
 # ── líneas de esta rama ──
 ("B1", J, "jq -nc --argjson rows \"${rows:-[]}\" '{ok:true, data:$rows}'", "printf '{\"ok\":true,\"data\":%s}\\n' \"$rows\""),
 ("B2", J, "\"${rows:-[]}\"", "\"${rows}\""),
 ("B3", J, " || rows=\"\"", ""),
 ("B4", E, "--arg agent \"$AGENT_ID\"", "--arg agent \"${AGENT_ID//\\\"/}\""),
 ("B5", E, "--arg session \"$SESSION_ID\"", "--arg session \"${SESSION_ID//\\\"/}\""),
 ("B6", E, "split(\"\\n\")[] | ", ""),
 ("B7", E, "gsub(\"^[ \\t]+|[ \\t]+$\"; \"\") | ", ""),
 ("B8", E, "gsub(\"^[ \\t]+|[ \\t]+$\"; \"\")", "gsub(\"^[ \\t]+\"; \"\")"),
 ("B9", E, " | select(. != \"\")", ""),
 ("B10", E, "--argjson iat \"$NOW\"", "--arg iat \"$NOW\""),
 ("B11", E, "{\"tenant_id\":$tenant, \"agent_id\":$agent, \"session_id\":$session,", "{\"agent_id\":$agent, \"tenant_id\":$tenant, \"session_id\":$session,"),
 ("B12", E, "|| {\n  echo \"ERROR: could not build the JWT payload\" >&2\n  exit 9\n}", "|| {\n  echo \"ERROR: could not build the JWT payload\" >&2\n}"),
 ("B13", E, "--arg tenant \"$TENANT_ID\"", "--arg tenant \"${TENANT_ID//\\\"/}\""),
 ("B14", E, "--argjson exp \"$EXP\"", "--argjson exp \"$((EXP+1))\""),
 ("B15", E, "split(\",\")[]", "split(\";\")[]"),
 # ── revisión r1: rechazo de bytes no UTF-8 en scripts/enterprise/jwt-mint.sh ──
 ("U1", E, "    exit 2\n  fi\ndone", "    true\n  fi\ndone"),
 ("U2", E, "&& [[ \"${o%x}\" == \"$1\" ]]", "&& true"),
 ("U3", E, " \"--scope:$SCOPE_CSV\"", ""),
 ("U4", E, " \"--session-id:$SESSION_ID\"", ""),
 ("U5", E, "must be valid UTF-8\" >&2\n    exit 2", "must be valid UTF-8\" >&2\n    exit 0"),
 ("U6", E, "'$v'; printf x)\" && [[ \"${o%x}\"", "'$v')\" && [[ \"${o}\""),
 ("J1", E, "if ! command -v jq >/dev/null 2>&1; then", "if false; then"),
 ("J2", E, "JWT payload.\" >&2\n  exit 5", "JWT payload.\" >&2\n  exit 0"),
]

def suites(paths):
    r = subprocess.run(["bats", *paths], cwd=COPY, capture_output=True, text=True)
    fails = [l for l in r.stdout.splitlines() if l.startswith("not ok")]
    return r.returncode != 0, fails

only = set(sys.argv[2:])
for mid, f, old, new in M:
    if only and mid not in only:
        continue
    p = COPY / f
    orig = p.read_text()
    n = orig.count(old)
    if n != 1:
        print(f"{mid}\tERROR: {n} apariciones", flush=True); continue
    p.write_text(orig.replace(old, new))
    try:
        ko_old, f_old = suites(OLD)
        ko_new, f_new = suites(NEW)
    finally:
        p.write_text(orig)
    first = (f_new[0] if f_new else "-")[:90]
    print(f"{mid}\t{'muere' if ko_old else 'SOBREVIVE'}\t{'muere' if ko_new else 'SOBREVIVE'}\t{first}", flush=True)
