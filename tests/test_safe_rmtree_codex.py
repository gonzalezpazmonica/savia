"""Adversarial cross-provider checks for safe_rmtree's containment guarantees."""
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from scripts.lib import safe_rmtree


class SafeRmtreeAdversarialTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)

    def test_symlink_as_root_keeps_deletion_inside_resolved_root(self):
        real_root = self.base / "real-root"
        real_root.mkdir()
        victim = real_root / "victim"
        victim.write_text("remove")
        outside = self.base / "outside-sentinel"
        outside.write_text("keep")
        link_root = self.base / "root-link"
        link_root.symlink_to(real_root, target_is_directory=True)

        safe_rmtree.safe_remove(str(link_root), str(link_root / "victim"))

        self.assertFalse(victim.exists())
        self.assertTrue(outside.exists())

    def test_symlink_in_each_ancestor_of_root_cannot_escape_resolved_root(self):
        for symlink_position in ("first", "second", "root"):
            with self.subTest(symlink_position=symlink_position):
                tree = self.base / symlink_position
                actual = tree / "actual"
                root_actual = actual / "second" / "root"
                root_actual.mkdir(parents=True)
                victim = root_actual / "victim"
                victim.write_text("remove")
                outside = tree / "outside-sentinel"
                outside.write_text("keep")

                first = tree / "first"
                second = first / "second"
                root = second / "root"
                if symlink_position == "first":
                    first.symlink_to(actual, target_is_directory=True)
                elif symlink_position == "second":
                    first.mkdir(parents=True)
                    second.symlink_to(actual / "second", target_is_directory=True)
                else:
                    first.mkdir(parents=True)
                    second.mkdir()
                    root.symlink_to(root_actual, target_is_directory=True)

                safe_rmtree.safe_remove(str(root), str(root / "victim"))
                self.assertFalse(victim.exists())
                self.assertTrue(outside.exists())

    def test_replacing_ancestor_with_real_directory_after_resolve_aborts(self):
        parent = self.base / "parent"
        root = parent / "root"
        root.mkdir(parents=True)
        original_sentinel = root / "sentinel"
        original_sentinel.write_text("keep")
        moved_parent = self.base / "moved-parent"

        def replace_parent():
            parent.rename(moved_parent)
            (parent / "root").mkdir(parents=True)
            (parent / "root" / "sentinel").write_text("replacement")

        with self.assertRaises(safe_rmtree.Rejected):
            safe_rmtree.safe_remove(
                str(root), str(root / "sentinel"), _after_resolve=replace_parent
            )
        self.assertTrue(original_sentinel.exists())
        self.assertTrue((parent / "root" / "sentinel").exists())

    def test_replacing_ancestor_with_symlink_after_resolve_aborts(self):
        parent = self.base / "parent"
        root = parent / "root"
        root.mkdir(parents=True)
        sentinel = root / "sentinel"
        sentinel.write_text("keep")
        moved_parent = self.base / "moved-parent"
        outside = self.base / "outside"
        outside.mkdir()
        outside_sentinel = outside / "sentinel"
        outside_sentinel.write_text("outside")

        def replace_parent():
            parent.rename(moved_parent)
            parent.symlink_to(outside, target_is_directory=True)

        with self.assertRaises(safe_rmtree.Rejected):
            safe_rmtree.safe_remove(
                str(root), str(root / "sentinel"), _after_resolve=replace_parent
            )
        self.assertTrue((moved_parent / "root" / "sentinel").exists())
        self.assertTrue(outside_sentinel.exists())

    def test_hardlink_removal_unlinks_only_the_in_tree_name(self):
        root = self.base / "root"
        root.mkdir()
        outside = self.base / "outside-hardlink"
        outside.write_text("shared inode")
        in_tree = root / "hardlink"
        os.link(outside, in_tree)

        safe_rmtree.safe_remove(str(root), str(in_tree))

        self.assertFalse(in_tree.exists())
        self.assertEqual(outside.read_text(), "shared inode")

    def test_fifo_inside_tree_is_unlinked_without_following_or_blocking(self):
        root = self.base / "root"
        root.mkdir()
        fifo = root / "pipe"
        os.mkfifo(fifo)

        safe_rmtree.safe_remove(str(root), str(fifo))

        self.assertFalse(fifo.exists())

    def test_filesystem_roots_and_exact_root_targets_are_rejected(self):
        with self.assertRaises(safe_rmtree.Rejected):
            safe_rmtree.safe_remove("/", str(self.base / "some-child"))

        home = Path.home()
        repo = Path(__file__).resolve().parents[1]
        for candidate in (home, repo):
            with self.subTest(candidate=str(candidate)):
                with self.assertRaises(safe_rmtree.Rejected):
                    safe_rmtree.safe_remove(str(candidate), str(candidate))

    def test_parent_traversal_is_rejected_and_target_survives(self):
        root = self.base / "root"
        root.mkdir()
        target = self.base / "sibling"
        target.write_text("keep")

        with self.assertRaises(safe_rmtree.Rejected):
            safe_rmtree.safe_remove(str(root), str(root / ".." / "sibling"))
        self.assertTrue(target.exists())

    def test_permission_error_opening_component_fails_closed(self):
        root = self.base / "root"
        child = root / "child"
        child.mkdir(parents=True)
        sentinel = child / "sentinel"
        sentinel.write_text("keep")
        real_open = os.open

        def deny_child(name, flags, *args, **kwargs):
            if name == "child" and kwargs.get("dir_fd") is not None:
                raise PermissionError("injected unreadable component")
            return real_open(name, flags, *args, **kwargs)

        with mock.patch.object(safe_rmtree.os, "open", side_effect=deny_child) as patched_open:
            supported = set(os.supports_dir_fd)
            supported.add(patched_open)
            with mock.patch.object(safe_rmtree.os, "supports_dir_fd", supported):
                with self.assertRaises(safe_rmtree.Rejected):
                    safe_rmtree.safe_remove(str(root), str(sentinel))
        self.assertTrue(sentinel.exists())

    def test_symlink_inserted_during_tree_removal_cannot_escape(self):
        root = self.base / "root"
        tree = root / "tree"
        tree.mkdir(parents=True)
        (tree / "ordinary").write_text("remove")
        outside = self.base / "outside"
        outside.mkdir()
        sentinel = outside / "sentinel"
        sentinel.write_text("keep")
        real_rmtree = safe_rmtree.shutil.rmtree

        def add_symlink_then_remove(path, *args, **kwargs):
            (tree / "escape").symlink_to(outside, target_is_directory=True)
            return real_rmtree(path, *args, **kwargs)

        with mock.patch.object(safe_rmtree.shutil, "rmtree", side_effect=add_symlink_then_remove):
            safe_rmtree.safe_remove(str(root), str(tree))

        self.assertFalse(tree.exists())
        self.assertTrue(sentinel.exists())


if __name__ == "__main__":
    unittest.main()
