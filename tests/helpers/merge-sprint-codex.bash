# Recibo de Codex para los fixtures de merge-sprint (decisión de la operadora, 2026-12-10: Codex en todos los tiers).
#
# codex_approve <pr> <sha>: añade a $MERGE_SPRINT_HOME/external.jsonl un informe APPROVE íntegro de Codex ligado a ese
# SHA exacto (40 hex). Es lo que deja `external-review` y lo que `external_ok` verifica: informe y prompt con permisos
# privados y hash, cadena de registro, versión de CLI y binario igual al `external_bin` de la política. Las suites usan
# `external_bin=/bin/false` en su política; este binario no se ejecuta nunca, solo se compara.
codex_approve() {
  python3 - "$MERGE_SPRINT_HOME" "$1" "$2" <<'PY'
import hashlib,json,os,sys
root,pr,sha=sys.argv[1],int(sys.argv[2]),sys.argv[3]
os.makedirs(root,exist_ok=True)
d=os.path.join(root,"external",f"{pr}-{sha}-fixture"); os.makedirs(d,mode=0o700,exist_ok=True); os.chmod(d,0o700)
report=os.path.join(d,"report.json"); prompt=os.path.join(d,"prompt.txt")
doc={"verdict":"APPROVE","pr":pr,"sha":sha,"p0":0,"p1":0,"p2":0,"p2_blocking":0,"findings":[],"provider":"codex-cli","reviewer":"codex"}
with open(report,"w") as f: json.dump(doc,f,sort_keys=True)
with open(prompt,"w") as f: f.write("frozen prompt\n")
for p in (report,prompt): os.chmod(p,0o600)
entry={"pr":pr,"sha":sha,"verdict":"APPROVE","report":report,"reviewer":"codex",
       "report_sha256":hashlib.sha256(open(report,"rb").read()).hexdigest(),
       "prompt_sha256":hashlib.sha256(open(prompt,"rb").read()).hexdigest(),
       "cli_version":"codex-cli 1.0","cli_bin":"/bin/false"}
reg=os.path.join(root,"external.jsonl"); prev="genesis"
if os.path.exists(reg) and os.path.getsize(reg): prev=hashlib.sha256(open(reg,"rb").read().splitlines(keepends=True)[-1]).hexdigest()
with open(reg,"a") as f: f.write(json.dumps(dict(entry,prev=prev),sort_keys=True,separators=(",",":"))+"\n")
PY
}
