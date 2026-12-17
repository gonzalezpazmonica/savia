import importlib.util
import json
import os
import pathlib
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

MODULE = pathlib.Path(__file__).resolve().parents[1] / 'host' / 'esp32_wifi.py'
spec = importlib.util.spec_from_file_location('esp32_wifi_deploy', MODULE)
wifi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wifi)


class DeployConfigTests(unittest.TestCase):
    def test_rejects_temporary_directory_inside_repository(self):
        with tempfile.TemporaryDirectory() as repo:
            root = pathlib.Path(repo)
            tmp = root / 'tmp'
            tmp.mkdir()
            (root / 'zeroclaw' / 'firmware').mkdir(parents=True)
            (root / 'zeroclaw' / 'host').mkdir()
            with mock.patch.object(wifi, '__file__', str(root / 'zeroclaw' / 'host' / 'esp32_wifi.py')), mock.patch.object(tempfile, 'TemporaryDirectory') as factory, mock.patch.object(wifi.subprocess, 'run') as run:
                factory.return_value.__enter__.return_value = str(tmp)
                ok, _ = wifi.deploy_config({'wifi_pass': 'secret'})
            self.assertFalse(ok)
            run.assert_not_called()
            self.assertEqual(list(tmp.iterdir()), [])

    def test_private_temporary_file_removed_after_success_and_failure(self):
        for failure in (False, True):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as repo:
                root = pathlib.Path(repo)
                (root / 'zeroclaw' / 'host').mkdir(parents=True)
                firmware = root / 'zeroclaw' / 'firmware'
                firmware.mkdir()
                tracked = firmware / 'config.json'
                tracked.write_text('{}')
                seen = []

                def run(cmd, **kwargs):
                    path = pathlib.Path(cmd[-2])
                    seen.append(path)
                    self.assertFalse(path.resolve().is_relative_to(root.resolve()))
                    self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
                    self.assertEqual(json.loads(path.read_text())['wifi_pass'], 'secret')
                    if failure:
                        raise FileNotFoundError('mpremote unavailable')
                    return subprocess.CompletedProcess(cmd, 0, 'ok', '')

                with mock.patch.object(wifi, '__file__', str(root / 'zeroclaw' / 'host' / 'esp32_wifi.py')), mock.patch.object(wifi.subprocess, 'run', side_effect=run):
                    ok, _ = wifi.deploy_config({'wifi_ssid': 'x', 'wifi_pass': 'secret', 'http_token': 'token'})
                self.assertEqual(ok, not failure)
                self.assertEqual(tracked.read_text(), '{}')
                self.assertEqual(len(seen), 1)
                self.assertFalse(seen[0].exists())


if __name__ == '__main__':
    unittest.main()
