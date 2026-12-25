"""Topes del listado del guard de cúpulas: por encima se frena. Sin crear los ficheros que harían falta y
sin ninguna opción en el control para cambiar el tope."""
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", ".claude", "hooks", "lib"))
import dome_guard as guard  # noqa: E402

FILES = 5001


class Entry:
    def __init__(self, name, regular=True):
        self.name, self.regular = name, regular

    def is_file(self, follow_symlinks=True):
        return self.regular


class Listing:
    """Lo que devuelve `os.scandir`, con `n` entradas inventadas."""

    def __init__(self, n, regular=True):
        self.entries = (Entry(f"f{i}", regular) for i in range(n))

    def __iter__(self):
        return self.entries

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class PerDirectory(unittest.TestCase):
    def links(self, n, regular=True):
        with mock.patch.object(guard.os, "scandir", lambda d: Listing(n, regular)):
            return guard.symlinks_into("/no-existe", "/cupula", 1)

    def test_total_cap_blocks(self):
        self.assertEqual(self.links(guard.MAX_LISTED), [])
        self.assertIsNone(self.links(guard.MAX_LISTED + 1))

    def test_links_and_directories_cap_blocks(self):
        self.assertEqual(self.links(guard.MAX_ENTRIES, regular=False), [])
        self.assertIsNone(self.links(guard.MAX_ENTRIES + 1, regular=False))


class OnDisk(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.base = os.path.realpath(tmp.name)
        for d in ("runs", "veces", "cupula"):
            os.mkdir(os.path.join(cls.base, d))
        for i in range(FILES):
            open(os.path.join(cls.base, "runs", f"f{i}"), "w").close()

    def expand(self, times):
        for i in range(times):
            os.makedirs(os.path.join(self.base, "veces", f"d{i}"), exist_ok=True)
        for name in os.listdir(os.path.join(self.base, "veces")):
            if int(name[1:]) >= times:
                os.rmdir(os.path.join(self.base, "veces", name))
        return guard.expand_glob(self.base, "veces/*/../../runs/*")

    def test_total_cap_counts_every_listing(self):
        below = guard.MAX_LISTED // (FILES + 1)
        self.assertEqual(len(self.expand(below)), below * FILES)
        self.assertIsNone(self.expand(below + 1))

    def test_file_swapped_for_link_after_listing_is_resolved_into_the_dome(self):
        matches = guard.expand_glob(self.base, "runs/f1?")
        swapped = os.path.join(self.base, "runs", "f10")
        os.unlink(swapped)
        self.addCleanup(lambda: (os.unlink(swapped), open(swapped, "w").close()))
        os.symlink(os.path.join(self.base, "cupula"), swapped)
        cup = os.path.join(self.base, "cupula")
        self.assertTrue(any(guard.under(guard.resolve(m), cup) for m in matches))


if __name__ == "__main__":
    unittest.main()
