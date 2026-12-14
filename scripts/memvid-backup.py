#!/usr/bin/env python3
"""memvid-backup.py — SE-041 Slice 2 portable memory backup via memvid.

Evalua memvid (.mv2 format) como alternativa a tar-gzip para backup de memoria
externa. Fallback a tar-gzip cuando memvid no esta instalado.

Usage:
    python3 scripts/memvid-backup.py pack --src DIR --out FILE
    python3 scripts/memvid-backup.py restore --src FILE --out DIR
    python3 scripts/memvid-backup.py verify --src FILE

Exit codes:
    0 - OK
    1 - runtime error (IO, missing file)
    2 - usage error

Ref: SE-041, docs/propuestas/SE-041-memvid-portable-memory.md
Safety: backup/restore operations write files; verify is read-only.
"""

import argparse
import hashlib
import json
import os
import shutil
import sys
import tempfile
import tarfile
import time
from pathlib import Path


def parse_args():
    p = argparse.ArgumentParser(
        description="Portable memory backup wrapper (SE-041 memvid).",
    )
    sub = p.add_subparsers(dest="cmd", required=True)

    pack = sub.add_parser("pack", help="Pack directory to portable backup")
    pack.add_argument("--src", required=True, help="Source directory")
    pack.add_argument("--out", required=True, help="Output file")
    pack.add_argument("--format", choices=["auto", "memvid", "tar-gzip"],
                      default="auto", help="Format selection (auto picks memvid if available)")

    rest = sub.add_parser("restore", help="Restore from backup to directory")
    rest.add_argument("--src", required=True, help="Source backup file")
    rest.add_argument("--out", required=True, help="Output directory")
    rest.add_argument("--overwrite", action="store_true",
                      help="Allow replacing existing files (default: refuse conflicts)")

    ver = sub.add_parser("verify", help="Verify backup integrity")
    ver.add_argument("--src", required=True, help="Source backup file")

    for sp in (pack, rest, ver):
        sp.add_argument("--json", action="store_true", help="JSON output")

    return p.parse_args()


def try_memvid_available():
    """Detect memvid availability without loading it."""
    try:
        import importlib.util
        spec = importlib.util.find_spec("memvid")
        return spec is not None
    except (ImportError, ValueError):
        return False


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def sidecar_path(out_file):
    return Path(str(out_file) + ".sha256")


def pack_tar_gzip(src_dir, out_file):
    """Fallback: tar.gz packing. Private (0600), atomic, with sha256 sidecar."""
    src = Path(src_dir)
    if src.is_symlink():
        return {"ok": False, "error": f"source root is a symlink: {src_dir}"}
    if not src.is_dir():
        return {"ok": False, "error": f"not a directory: {src_dir}"}
    if not any(p.is_file() for p in src.rglob("*")):
        return {"ok": False, "error": f"no files to back up in: {src_dir}"}
    start = time.time()
    out = Path(out_file)
    old_umask = os.umask(0o077)
    tmp = out.with_name(out.name + f".tmp.{os.getpid()}")
    try:
        with tarfile.open(tmp, "w:gz") as tar:
            tar.add(src, arcname=src.name)
        os.chmod(tmp, 0o600)
        digest = sha256_file(tmp)
        os.replace(tmp, out)
        sidecar_path(out).write_text(digest + "\n")
        os.chmod(sidecar_path(out), 0o600)
    except OSError as e:
        if tmp.exists():
            tmp.unlink()
        return {"ok": False, "error": f"pack failed: {e}"}
    finally:
        os.umask(old_umask)
    return {
        "ok": True,
        "format": "tar-gzip",
        "size_bytes": out.stat().st_size,
        "sha256": digest,
        "encrypted": False,
        "warning": "archive is NOT encrypted (0600 only); keep it off shared "
                   "or remote storage, or encrypt it before moving it",
        "latency_ms": int((time.time() - start) * 1000),
    }


def pack_memvid(src_dir, out_file):
    """Memvid packing when available. Currently falls through to informative stub."""
    try:
        import contextlib
        import io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            import memvid  # noqa: F401
        sys.stderr.write(buf.getvalue())
    except ImportError:
        return None

    # Real memvid integration is Slice 3 work. For Slice 2 we acknowledge availability
    # and fall through to tar-gzip with a marker indicating memvid was detected.
    return {
        "ok": False,
        "reason": "memvid_detected_but_integration_pending",
        "note": "Slice 3 will wire actual memvid .mv2 encoding; Slice 2 uses tar-gzip.",
    }


def _extract(tar, dest):
    try:
        tar.extractall(dest, filter="data")
    except TypeError:  # Python < 3.12 sin filtros
        tar.extractall(dest)


def restore_tar_gzip(src_file, out_dir, overwrite=False):
    """Extract into a fresh temp dir, refuse conflicts, then move into place."""
    src = Path(src_file)
    if not src.is_file():
        return {"ok": False, "error": f"not a file: {src_file}"}
    check = verify_backup(src_file)
    if not check.get("ok"):
        return {"ok": False, "error": f"backup failed verification: {check.get('error')}"}
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    start = time.time()
    staging = Path(tempfile.mkdtemp(prefix=".restore-", dir=out))
    try:
        with tarfile.open(src, "r:gz") as tar:
            _extract(tar, staging)
        files = [p for p in staging.rglob("*") if not p.is_dir() or p.is_symlink()]
        conflicts = []
        for p in files:
            target = out / p.relative_to(staging)
            if os.path.lexists(target):
                conflicts.append(str(target))
        if conflicts and not overwrite:
            return {"ok": False, "error": "conflicts: refusing to overwrite",
                    "conflicts": conflicts[:20]}
        for p in sorted(files):
            target = out / p.relative_to(staging)
            target.parent.mkdir(parents=True, exist_ok=True)
            os.replace(p, target)
    except (OSError, tarfile.TarError) as e:
        return {"ok": False, "error": f"restore failed: {e}"}
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    return {
        "ok": True,
        "format": "tar-gzip",
        "files_extracted": len(files),
        "latency_ms": int((time.time() - start) * 1000),
    }


def verify_backup(src_file):
    """Integrity against the sha256 sidecar written by pack + non-empty inventory."""
    src = Path(src_file)
    if not src.is_file():
        return {"ok": False, "error": f"not a file: {src_file}"}
    size = src.stat().st_size
    if size == 0:
        return {"ok": False, "error": "empty file"}
    side = sidecar_path(src)
    if not side.is_file():
        return {"ok": False, "error": f"missing reference checksum: {side.name}"}
    expected = side.read_text().split()[0] if side.read_text().split() else ""
    actual = sha256_file(src_file)
    if expected != actual:
        return {"ok": False, "error": "sha256 does not match reference"}
    try:
        with tarfile.open(src, "r:gz") as tar:
            members = tar.getmembers()
        if not any(m.isfile() for m in members):
            return {"ok": False, "error": "archive contains no files"}
        return {
            "ok": True,
            "format": "tar-gzip",
            "size_bytes": size,
            "sha256": actual,
            "members": len(members),
        }
    except tarfile.TarError as e:
        return {"ok": False, "error": f"invalid tar.gz: {e}"}


def emit(result, use_json):
    if use_json:
        sys.stdout.write(json.dumps(result, ensure_ascii=False))
    else:
        for k, v in result.items():
            sys.stdout.write(f"{k}: {v}\n")
    sys.stdout.write("\n")


def main():
    args = parse_args()
    use_json = getattr(args, "json", False)

    if args.cmd == "pack":
        fmt = args.format
        if fmt == "auto":
            fmt = "memvid" if try_memvid_available() else "tar-gzip"

        result = None
        if fmt == "memvid":
            result = pack_memvid(args.src, args.out)
            if result is None or not result.get("ok"):
                # Graceful fallback
                result = pack_tar_gzip(args.src, args.out)
        else:
            result = pack_tar_gzip(args.src, args.out)

        emit(result, use_json)
        return 0 if result.get("ok") else 1

    elif args.cmd == "restore":
        result = restore_tar_gzip(args.src, args.out, args.overwrite)
        emit(result, use_json)
        return 0 if result.get("ok") else 1

    elif args.cmd == "verify":
        result = verify_backup(args.src)
        emit(result, use_json)
        return 0 if result.get("ok") else 1

    return 2


if __name__ == "__main__":
    sys.exit(main())
