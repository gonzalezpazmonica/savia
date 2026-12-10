# Recibo de Codex para los fixtures del merge-sprint (decisión de la operadora, 2026-12-10: Codex en todos los tiers).
# codex_approve <pr> <sha>: registra en external.jsonl un informe APPROVE íntegro de Codex ligado a ese SHA.
codex_approve() {
  python3 - "$MERGE_SPRINT_HOME" "$1" "$2" <<'PY'
import hashlib,json,os,sys
root,pr,sha=sys.argv[1],int(sys.argv[2]),sys.argv[3]
os.makedirs(root,exist_ok=True)
directory=os.path.join(root,"external",f"{pr}-{sha}-test"); os.makedirs(directory,mode=0o700,exist_ok=True); os.chmod(directory,0o700)
report=os.path.join(directory,"report.json")
doc={"verdict":"APPROVE","pr":pr,"sha":sha,"p0":0,"p1":0,"p2":0,"p2_blocking":0,"findings":[],"provider":"codex-cli","reviewer":"codex"}
with open(report,"w") as f: json.dump(doc,f,sort_keys=True)
os.chmod(report,0o600)
prompt=os.path.join(directory,"prompt.txt")
with open(prompt,"w") as f: f.write("frozen prompt\n")
os.chmod(prompt,0o600)
entry={"pr":pr,"sha":sha,"verdict":"APPROVE","report":report,"reviewer":"codex","report_sha256":hashlib.sha256(open(report,"rb").read()).hexdigest(),"prompt_sha256":hashlib.sha256(open(prompt,"rb").read()).hexdigest(),"cli_version":"codex-cli 0.1.0","cli_bin":"/bin/false"}
reg=os.path.join(root,"external.jsonl"); prev="genesis"
if os.path.exists(reg) and os.path.getsize(reg): prev=hashlib.sha256(open(reg,"rb").read().splitlines(keepends=True)[-1]).hexdigest()
with open(reg,"a") as f: f.write(json.dumps(dict(entry,prev=prev),sort_keys=True,separators=(",",":"))+"\n")
PY
}

# rr_codex <pr> <fichero> [...]: review-register y, si es un APPROVE de correctness, su recibo de Codex sobre el mismo SHA.
# CODEX_FIXTURE=0 lo omite (pruebas de «sin Codex»).
rr_codex() {
  bash "$SCRIPT" review-register "$@" || return $?
  local line; line=$(head -1 "$2")
  if [[ "${CODEX_FIXTURE:-1}" == 1 && "$line" =~ ^VERDICT:\ APPROVE\ pr=([0-9]+)\ sha=([0-9a-f]{40})\ role=correctness ]]; then
    codex_approve "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  elif [[ "${CODEX_FIXTURE:-1}" == 1 && "$line" =~ ^JUDGE:\ SAFE\ pr=([0-9]+)\ from=[0-9a-f]{40}\ to=([0-9a-f]{40}) ]]; then
    codex_approve "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"   # el delta juzgado también lo revisa Codex
  fi
}
