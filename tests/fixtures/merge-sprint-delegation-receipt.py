#!/usr/bin/env python3
"""Create a local SE-488 signed-receipt fixture for merge-sprint delegation BATS."""
import datetime as dt
import importlib.util
import json
import os
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
action = sys.argv[2] if len(sys.argv) > 2 else "grant"
root.mkdir(parents=True, exist_ok=True)
gnupg = root / "gnupg"
gnupg.mkdir(mode=0o700, exist_ok=True)
env = {**os.environ, "GNUPGHOME": str(gnupg), "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}


def run(args, cwd=None, extra=None):
    return subprocess.run(args, cwd=cwd, env={**env, **(extra or {})}, check=True, capture_output=True, text=True).stdout.strip()


state_file = root / "fixture.json"
if not state_file.exists():
    run(["gpg", "--batch", "--pinentry-mode", "loopback", "--passphrase", "", "--quick-gen-key",
         "Fixture WebFlow <webflow@fixture.invalid>", "ed25519", "sign", "never"])
    fpr_out = run(["gpg", "--batch", "--with-colons", "--list-secret-keys", "webflow@fixture.invalid"])
    fpr = next(line.split(":")[9] for line in fpr_out.splitlines() if line.startswith("fpr:"))
    public_key = root / "webflow.asc"
    public_key.write_bytes(subprocess.run(["gpg", "--batch", "--armor", "--export", fpr], env=env,
                                         check=True, capture_output=True).stdout)
    bare, work, mirror = root / "origin.git", root / "work", root / "mirror"
    run(["git", "init", "-q", "--bare", str(bare)])
    work.mkdir()
    run(["git", "init", "-q", "-b", "main"], cwd=work)
    (work / "README.md").write_text("approval fixture\n", encoding="utf-8")
    run(["git", "add", "README.md"], cwd=work)
    run(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@invalid", "commit", "-q", "-m", "genesis"], cwd=work)
    genesis = run(["git", "rev-parse", "HEAD"], cwd=work)
    run(["git", "remote", "add", "origin", str(bare)], cwd=work)
    run(["git", "push", "-q", "origin", "main"], cwd=work)
    config = {"genesis": genesis, "rama": "main", "autor": {"email": "operator@fixture.invalid", "nombre": "Operator"},
              "clave_webflow": str(public_key), "huella_webflow": fpr, "tipos": ["savia-delegacion"],
              "libro": str(root / "book"), "caducidad_max_horas": 24, "espejo": str(mirror),
              "remoto": str(bare), "repo_aprobaciones": "test-org/approvals"}
    state = {"bare": str(bare), "work": str(work), "mirror": str(mirror), "config": config, "id": "delegate-main"}
    state_file.write_text(json.dumps(state), encoding="utf-8")
else:
    state = json.loads(state_file.read_text(encoding="utf-8"))

work = Path(state["work"])
config = state["config"]
if action in ("grant", "revoke", "revoke-otra", "fake"):
    spec = importlib.util.spec_from_file_location("approval_receipt", Path(__file__).parents[2] / "scripts" / "approval-receipt.py")
    ar = importlib.util.module_from_spec(spec); spec.loader.exec_module(ar)
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    if action in ("grant", "fake"):
        obj = {"accion": "grant", "id": state["id"], "repos": ["gonzalezpazmonica/savia", "gonzalezpazmonica/savia-cortex"],
               "tiers": [1, 2, 3, 4], "max_merges_per_day": 2}
    elif action == "revoke-otra":
        # Revoca OTRA delegación: no debe tocar la evaluada (AC-D3).
        obj = {"accion": "revoke", "id": "revoke-otra", "delegacion_id": "otra-delegacion"}
    else:
        obj = {"accion": "revoke", "id": "revoke-main", "delegacion_id": state["id"]}
    path, artifact = ar.nuevo_artefacto("savia-delegacion", obj, now, 24)
    branch = f"approval-{action}-{now.strftime('%H%M%S')}"
    run(["git", "checkout", "-q", "-b", branch], cwd=work)
    dest = work / path; dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(artifact, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
    run(["git", "add", path], cwd=work)
    run(["git", "-c", "user.name=Approval Bot", "-c", "user.email=bot@fixture.invalid", "commit", "-q", "-m", "add approval artifact"], cwd=work)
    run(["git", "checkout", "-q", "main"], cwd=work)
    stamp = now.strftime("%Y-%m-%dT%H:%M:%S+0000")
    op_env = {"GIT_AUTHOR_NAME": "Operator", "GIT_AUTHOR_EMAIL": "operator@fixture.invalid", "GIT_AUTHOR_DATE": stamp,
              "GIT_COMMITTER_NAME": "GitHub", "GIT_COMMITTER_EMAIL": "noreply@github.com", "GIT_COMMITTER_DATE": stamp}
    merge_args = ["git", "-c", f"user.signingkey={config['huella_webflow']}", "merge", "--no-ff", "-q"]
    if action != "fake": merge_args.append("-S")
    merge_args.extend(["-m", "Merge approval", branch])
    run(merge_args, cwd=work, extra=op_env)
    run(["git", "push", "-q", "origin", "main"], cwd=work)
    state["grant_path"] = path if action in ("grant", "fake") else state.get("grant_path")
    state_file.write_text(json.dumps(state), encoding="utf-8")
elif action == "withdraw":
    path = state.get("grant_path")
    if not path:
        raise SystemExit("fixture has no grant to withdraw")
    run(["git", "rm", "-q", "--", path], cwd=work)
    run(["git", "-c", "user.name=Operator", "-c", "user.email=operator@fixture.invalid", "commit", "-q", "-m", "withdraw approval artifact"], cwd=work)
    run(["git", "push", "-q", "origin", "main"], cwd=work)
else:
    raise SystemExit("action must be grant, fake, revoke, or withdraw")

if not Path(config["espejo"]).exists():
    run(["git", "clone", "-q", config["remoto"], config["espejo"]])
    run(["git", "remote", "set-url", "origin", "https://github.com/test-org/approvals.git"], cwd=config["espejo"])
else:
    run(["git", "-C", config["espejo"], "fetch", "-q", config["remoto"], "refs/heads/main:refs/heads/main"])
Path(root / "config.json").write_text(json.dumps(config), encoding="utf-8")
print(root / "config.json")
