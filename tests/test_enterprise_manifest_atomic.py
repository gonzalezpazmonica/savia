import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

PATH = Path(__file__).resolve().parents[1] / 'scripts/lib/enterprise-migrate-helpers.py'
spec = importlib.util.spec_from_file_location('enterprise_helpers', PATH)
helpers = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helpers)


class ManifestWrites(unittest.TestCase):
    def test_enable_writes_valid_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            manifest = Path(directory) / 'manifest.json'
            manifest.write_text('{"modules":{"demo":{"enabled":false}}}')
            helpers.cmd_enable(str(manifest), 'demo')
            self.assertTrue(json.loads(manifest.read_text())['modules']['demo']['enabled'])

    def test_failed_write_preserves_original(self):
        with tempfile.TemporaryDirectory() as directory:
            manifest = Path(directory) / 'manifest.json'
            original = '{"modules":{"demo":{"enabled":false}}}'
            manifest.write_text(original)

            def fail_after_partial(data, stream, **kwargs):
                stream.write('{')
                raise OSError('simulated write failure')

            with patch.object(helpers.json, 'dump', side_effect=fail_after_partial):
                with self.assertRaises(OSError):
                    helpers.cmd_enable(str(manifest), 'demo')
            self.assertEqual(manifest.read_text(), original)

    def test_symlink_manifest_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / 'target.json'
            original = '{"modules":{"demo":{"enabled":false}}}'
            target.write_text(original)
            manifest = Path(directory) / 'manifest.json'
            manifest.symlink_to(target)
            with self.assertRaises(OSError):
                helpers.cmd_enable(str(manifest), 'demo')
            self.assertEqual(target.read_text(), original)
