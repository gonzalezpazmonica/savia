"""Regression tests for portable backup export failures."""
import importlib.util
import os
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest import mock

SPEC = importlib.util.spec_from_file_location(
    "memvid_backup", os.environ.get("MEMVID_TEST_SCRIPT") or
    Path(__file__).resolve().parents[1] / "scripts/memvid-backup.py"
)
backup = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(backup)


class BackupAuditTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.src = self.root / "src"
        self.src.mkdir()
        (self.src / "data").write_text("data")
        self.out = self.root / "backup.tar.gz"

    def test_external_symlink_does_not_include_target_contents(self):
        external = self.root / "external"
        external.write_text("outside content")
        (self.src / "link").symlink_to(external)
        result = backup.pack_tar_gzip(self.src, self.out)
        if result["ok"]:
            with tarfile.open(self.out, "r:gz") as archive:
                link = archive.getmember("src/link")
                self.assertTrue(link.issym())
                contents = [archive.extractfile(m).read() for m in archive.getmembers() if m.isfile()]
                self.assertNotIn(b"outside content", contents)
        else:
            self.assertFalse(self.out.exists())

    def test_output_is_private_despite_umask_and_existing_destination(self):
        self.out.write_text("old")
        self.out.chmod(0o644)
        previous = os.umask(0o022)
        try:
            result = backup.pack_tar_gzip(self.src, self.out)
        finally:
            os.umask(previous)
        self.assertTrue(result["ok"])
        self.assertEqual(self.out.stat().st_mode & 0o777, 0o600)

    def test_output_is_accessible_with_restrictive_umask(self):
        previous = os.umask(0o777)
        try:
            result = backup.pack_tar_gzip(self.src, self.out)
        finally:
            os.umask(previous)
        self.assertTrue(result["ok"])
        self.assertEqual(self.out.stat().st_mode & 0o777, 0o600)

    def test_empty_source_is_rejected_without_replacing_destination(self):
        (self.src / "data").unlink()
        (self.src / "subdir").mkdir()
        self.out.write_text("old")
        result = backup.pack_tar_gzip(self.src, self.out)
        self.assertFalse(result["ok"])
        self.assertEqual(self.out.read_text(), "old")

    def test_verify_rejects_archive_without_regular_files(self):
        with tarfile.open(self.out, "w:gz") as archive:
            info = tarfile.TarInfo("empty")
            info.type = tarfile.DIRTYPE
            archive.addfile(info)
        self.assertFalse(backup.verify_backup(self.out)["ok"])

    def test_empty_source_with_destination_inside_is_rejected(self):
        (self.src / "data").unlink()
        destination = self.src / "backup.tar.gz"
        self.assertFalse(backup.pack_tar_gzip(self.src, destination)["ok"])
        self.assertFalse(destination.exists())

    def test_pack_failure_preserves_existing_destination_and_cleans_temp(self):
        self.out.write_text("old")
        def fail_add(*args, **kwargs):
            raise OSError("simulated write failure")
        with mock.patch.object(tarfile.TarFile, "add", side_effect=fail_add):
            try:
                result = backup.pack_tar_gzip(self.src, self.out)
                self.assertFalse(result["ok"])
            except OSError:
                pass
        self.assertEqual(self.out.read_text(), "old")
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), ["backup.tar.gz", "src"])


if __name__ == "__main__":
    unittest.main()
