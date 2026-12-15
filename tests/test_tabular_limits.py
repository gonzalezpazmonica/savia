"""Regression tests for bounded tabular inputs."""
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('tabular_profile', ROOT / 'scripts/tabular-profile.py')
profile = importlib.util.module_from_spec(spec)
spec.loader.exec_module(profile)


class LimitsTest(unittest.TestCase):
    def test_csv_stops_reading_at_sample(self):
        class Guarded(io.StringIO):
            def readline(self, *args):
                line = super().readline(*args)
                if 'forbidden' in line:
                    raise AssertionError('read beyond sample')
                return line
        with mock.patch('builtins.open', return_value=Guarded('v\n1\nforbidden\n')):
            self.assertEqual(len(profile.read_tables(['sample.csv'], 1)[0]['rows']), 1)

    def test_oversized_json_file_and_stdin_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'large.json'
            path.write_text('[{"v":"' + 'x' * (8 * 1024 * 1024) + '"}]')
            for source in (str(path), '-'):
                with self.subTest(source=source):
                    with path.open('rb') as data:
                        result = subprocess.run([sys.executable, str(ROOT / 'scripts/tabular-profile.py'), source], stdin=data, capture_output=True)
                    self.assertNotEqual(result.returncode, 0, source)

    def test_too_many_columns_and_invalid_sample_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'wide.csv'
            path.write_text(','.join('c' + str(i) for i in range(257)) + '\n' + ','.join('1' for _ in range(257)) + '\n')
            for args in ([str(path)], ['--sample', '0', str(path)]):
                with self.subTest(args=args):
                    result = subprocess.run([sys.executable, str(ROOT / 'scripts/tabular-profile.py'), *args], capture_output=True)
                    self.assertNotEqual(result.returncode, 0, args)

    def test_byte_limit_boundary(self):
        with mock.patch.object(profile, 'MAX_BYTES', 4):
            self.assertEqual(profile.bounded_text(io.StringIO('abcd')), 'abcd')
            with self.assertRaises(ValueError):
                profile.bounded_text(io.StringIO('abcde'))
            with self.assertRaises(ValueError):
                list(profile.bounded_lines(io.StringIO('abcde')))

    def test_expanded_xlsx_and_wide_json_rejected(self):
        import zipfile
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'wide.json'
            path.write_text(json.dumps([{str(i): i for i in range(257)}]))
            result = subprocess.run([sys.executable, str(ROOT / 'scripts/tabular-profile.py'), str(path)], capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            workbook = Path(d) / 'huge.xlsx'
            with zipfile.ZipFile(workbook, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr('large', b'x' * (32 * 1024 * 1024 + 1))
            with mock.patch.dict(sys.modules, {'openpyxl': mock.Mock()}):
                with self.assertRaisesRegex(ValueError, 'expanded workbook'):
                    profile.read_xlsx(str(workbook), 1)

    def test_summarizer_rejects_oversized_input(self):
        data = b'a,b\n1,2\n3,4\n5,6\n7,8\n9,10\n' + b'x' * (8 * 1024 * 1024)
        result = subprocess.run(['bash', str(ROOT / 'scripts/tabular-summarize.sh'), '-'], input=data, capture_output=True)
        self.assertNotEqual(result.returncode, 0)


if __name__ == '__main__':
    unittest.main()
