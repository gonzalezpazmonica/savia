"""One-pass rewrite of the session registry. The caller holds the registry lock.

usage: session-registry-rewrite.py FILE STALE_SECONDS claim|register|release|heartbeat|gc SESSION BRANCH
       register takes four more: NIDO TASK WORKTREE FOCAL_STATE_PATH
exit: 0 done (claim: already held by SESSION) · 1 claim refused · 10 claim: branch free.
Lines that are not a JSON object are kept untouched.
"""
import json
import os
import sys
import tempfile
from datetime import datetime, timezone

FMT = "%Y-%m-%dT%H:%M:%SZ"
FREE = 10


def parse(line):
    try:
        entry = json.loads(line)
    except ValueError:
        return None
    return entry if isinstance(entry, dict) else None


def main():
    path, stale, op, session, branch, *extra = sys.argv[1:]
    now = datetime.now(timezone.utc).replace(microsecond=0)

    def fresh(entry):
        try:
            beat = datetime.strptime(entry.get("heartbeat_at", ""), FMT).replace(tzinfo=timezone.utc)
        except (TypeError, ValueError):
            return False
        return (now - beat).total_seconds() < int(stale)

    try:
        with open(path, encoding="utf-8", errors="surrogateescape") as source:
            lines = [line for line in source.read().split("\n") if line]
    except FileNotFoundError:
        lines = []
    rows = [[line, parse(line)] for line in lines]
    mine = [row for row in rows if row[1] is not None and row[1].get("session_id") == session]
    status, changed = 0, False

    def update(row, **fields):
        nonlocal changed
        row[1].update(fields)
        row[0] = json.dumps(row[1], ensure_ascii=False, separators=(",", ":"))
        changed = True

    if op == "claim":
        claims = [row for row in rows if row[1] is not None
                  and row[1].get("status") == "active" and row[1].get("branch") == branch]
        live = [row[1] for row in claims if fresh(row[1])]
        # The holder is whoever started first; ties keep file order.
        holder = min(live, key=lambda e: str(e.get("started_at", "")), default=None)
        if holder is not None and holder.get("session_id") != session:
            print(f"WARNING: branch '{branch}' is already claimed by session "
                  f"'{holder.get('session_id')}'", file=sys.stderr)
            return 1
        for row in claims:
            # A claim that is taken over must not come back with a heartbeat.
            if not fresh(row[1]) and row[1].get("session_id") != session:
                update(row, status="expired")
        if holder is None:
            status = FREE
        else:
            for row in mine:
                update(row, heartbeat_at=now.strftime(FMT))
    elif op == "register":
        nido, task, worktree, focal = extra
        # Never the branch: the entry keeps its old started_at and would take
        # it from a session that claimed it later. Only claim sets a branch.
        given = {"nido": nido, "task": task, "worktree": worktree}
        for row in mine:
            if row[1].get("status") != "active":
                continue
            fields = {key: value for key, value in given.items() if value and not row[1].get(key)}
            if "nido" in fields:
                fields["focal_state_path"] = focal
            update(row, heartbeat_at=now.strftime(FMT), **fields)
    elif op == "release":
        for row in mine:
            update(row, status="released", heartbeat_at=now.strftime(FMT))
    elif op == "heartbeat":
        for row in mine:
            update(row, heartbeat_at=now.strftime(FMT))
    elif op == "gc":
        kept = [row for row in rows if row[1] is None or not (
            row[1].get("status") in ("released", "expired")
            or (row[1].get("status") == "active" and not fresh(row[1])))]
        changed, rows = len(kept) != len(rows), kept
    else:
        return 2

    if changed:
        # Same directory, so readers that skip the lock never see a partial file.
        fd, tmp = tempfile.mkstemp(prefix=os.path.basename(path) + ".",
                                   dir=os.path.dirname(path) or ".")
        with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as target:
            target.write("".join(row[0] + "\n" for row in rows))
        os.replace(tmp, path)
    return status


if __name__ == "__main__":
    sys.exit(main())
