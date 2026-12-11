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
import subprocess
import sys
import tarfile
import tempfile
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
    pack.add_argument("--allow-plaintext", action="store_true",
                      help="Permit an UNENCRYPTED archive (default: encrypt with MEMVID_PASSPHRASE)")
    pack.add_argument("--format", choices=["auto", "memvid", "tar-gzip"],
                      default="auto", help="Format selection (auto picks memvid if available)")

    rest = sub.add_parser("restore", help="Restore from backup to directory")
    rest.add_argument("--src", required=True, help="Source backup file")
    rest.add_argument("--out", required=True, help="Output directory")
    rest.add_argument("--overwrite", action="store_true",
                      help="Allow replacing files that already exist in the output directory")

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


SALT_MAGIC = b"Salted__"


def _openssl(mode, src, dst, passphrase):
    """Run openssl enc (-e/-d) with the passphrase passed via env, never argv."""
    env = dict(os.environ, MEMVID_PASSPHRASE=passphrase)
    proc = subprocess.run(
        ["openssl", "enc", mode, "-aes-256-cbc", "-salt", "-pbkdf2", "-iter", "100000",
         "-pass", "env:MEMVID_PASSPHRASE", "-in", str(src), "-out", str(dst)],
        env=env, capture_output=True)
    return proc.returncode == 0


def is_encrypted(path):
    with open(path, "rb") as f:
        return f.read(len(SALT_MAGIC)) == SALT_MAGIC


def pack_tar_gzip(src_dir, out_file, allow_plaintext=False):
    """tar.gz packing, AES-256 encrypted unless plaintext is explicitly allowed."""
    src = Path(src_dir)
    if not src.is_dir():
        return {"ok": False, "error": f"not a directory: {src_dir}"}
    passphrase = os.environ.get("MEMVID_PASSPHRASE", "")
    if not passphrase and not allow_plaintext:
        return {"ok": False,
                "error": "refusing unencrypted backup: set MEMVID_PASSPHRASE "
                         "or pass --allow-plaintext explicitly"}
    start = time.time()
    if passphrase:
        fd, tmp = tempfile.mkstemp(suffix=".tgz")
        os.close(fd)
        try:
            with tarfile.open(tmp, "w:gz") as tar:
                tar.add(src, arcname=src.name)
            if not _openssl("-e", tmp, out_file, passphrase):
                Path(out_file).unlink(missing_ok=True)
                return {"ok": False, "error": "encryption failed (openssl)"}
        finally:
            Path(tmp).unlink(missing_ok=True)
        fmt = "tar-gzip-aes256"
    else:
        with tarfile.open(out_file, "w:gz") as tar:
            tar.add(src, arcname=src.name)
        fmt = "tar-gzip"
    return {
        "ok": True,
        "format": fmt,
        "size_bytes": Path(out_file).stat().st_size,
        "sha256": sha256_file(out_file),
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


def _open_plain(src_file):
    """Return (path_to_tar_gz, cleanup_path|None); decrypts when needed."""
    if not is_encrypted(src_file):
        return src_file, None, None
    passphrase = os.environ.get("MEMVID_PASSPHRASE", "")
    if not passphrase:
        return None, None, "encrypted backup: set MEMVID_PASSPHRASE"
    fd, tmp = tempfile.mkstemp(suffix=".tgz")
    os.close(fd)
    if not _openssl("-d", src_file, tmp, passphrase):
        Path(tmp).unlink(missing_ok=True)
        return None, None, "decryption failed (wrong passphrase or corrupt file)"
    return tmp, tmp, None


def _unsafe_member(member, out_root):
    """Reason a tar member is unsafe, or None."""
    name = member.name
    if os.path.isabs(name) or ".." in Path(name).parts:
        return f"unsafe path: {name}"
    if not (member.isfile() or member.isdir()):
        return f"unsupported member type (links/devices not allowed): {name}"
    dest = (out_root / name).resolve()
    if dest != out_root and out_root not in dest.parents:
        return f"escapes destination: {name}"
    return None


def restore_tar_gzip(src_file, out_dir, overwrite=False):
    src = Path(src_file)
    if not src.is_file():
        return {"ok": False, "error": f"not a file: {src_file}"}
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    out_root = out.resolve()
    start = time.time()
    plain, cleanup, err = _open_plain(src)
    if err:
        return {"ok": False, "error": err}
    try:
        with tarfile.open(plain, "r:gz") as tar:
            members = tar.getmembers()
            for m in members:
                bad = _unsafe_member(m, out_root)
                if bad:
                    return {"ok": False, "error": bad}
                if m.isfile() and not overwrite and (out_root / m.name).exists():
                    return {"ok": False,
                            "error": f"refusing to overwrite existing file: {m.name} "
                                     "(use --overwrite or an empty directory)"}
            try:
                tar.extractall(out_root, members=members, filter="data")
            except TypeError:  # Python without extraction filters: members already validated
                tar.extractall(out_root, members=members)
    except tarfile.TarError as e:
        return {"ok": False, "error": f"invalid tar.gz: {e}"}
    finally:
        if cleanup:
            Path(cleanup).unlink(missing_ok=True)
    return {
        "ok": True,
        "format": "tar-gzip",
        "files_extracted": len(list(out.rglob("*"))),
        "latency_ms": int((time.time() - start) * 1000),
    }


def verify_backup(src_file):
    src = Path(src_file)
    if not src.is_file():
        return {"ok": False, "error": f"not a file: {src_file}"}
    size = src.stat().st_size
    if size == 0:
        return {"ok": False, "error": "empty file"}
    plain, cleanup, err = _open_plain(src)
    if err:
        return {"ok": False, "error": err}
    try:
        with tarfile.open(plain, "r:gz") as tar:
            members = tar.getmembers()
        if not any(m.isfile() for m in members):
            return {"ok": False, "error": "backup contains no data files"}
        return {
            "ok": True,
            "format": "tar-gzip-aes256" if cleanup else "tar-gzip",
            "size_bytes": size,
            "sha256": sha256_file(src_file),
            "members": len(members),
        }
    except tarfile.TarError as e:
        return {"ok": False, "error": f"invalid tar.gz: {e}"}
    finally:
        if cleanup:
            Path(cleanup).unlink(missing_ok=True)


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
                result = pack_tar_gzip(args.src, args.out, args.allow_plaintext)
        else:
            result = pack_tar_gzip(args.src, args.out, args.allow_plaintext)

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
