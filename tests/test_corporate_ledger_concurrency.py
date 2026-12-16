import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LedgerConcurrency(unittest.TestCase):
    def test_concurrent_entries_form_a_chain(self):
        source = (ROOT / 'scripts/corporate-adopt.sh').read_text()
        function = source[source.index('write_ledger_entry() '):source.index('\ndetect_conflicts() {')]
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, LEDGER_DIR=directory, LEDGER=str(Path(directory) / 'ledger'))
            script = '''source "$1/scripts/lib/corporate-ledger.sh"
eval "$(declare -f cl_prev_hash | sed '1s/cl_prev_hash/cl_prev_original/')"
cl_prev_hash() { local result; result=$(cl_prev_original "$@"); sleep 0.5; echo "$result"; }
''' + function + '\nwrite_ledger_entry id adopted reason signature body 1\n'
            processes = [subprocess.Popen(['bash', '-c', script, 'test', str(ROOT)], env=env,
                                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) for _ in range(2)]
            for process in processes:
                stdout, stderr = process.communicate(timeout=10)
                self.assertEqual(process.returncode, 0, (stdout, stderr))
            lines = (Path(directory) / 'ledger').read_bytes().splitlines(keepends=True)
            self.assertEqual(len(lines), 2)
            self.assertEqual(json.loads(lines[0])['prev_ledger_hash'], 'genesis')
            self.assertEqual(json.loads(lines[1])['prev_ledger_hash'], hashlib.sha256(lines[0]).hexdigest())

    def test_lock_failure_does_not_append(self):
        source = (ROOT / 'scripts/corporate-adopt.sh').read_text()
        function = source[source.index('write_ledger_entry() '):source.index('\ndetect_conflicts() {')]
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, LEDGER_DIR=directory, LEDGER=str(Path(directory) / 'ledger'))
            script = 'source "$1/scripts/lib/corporate-ledger.sh"\nflock() { return 1; }\n' + function + '\nwrite_ledger_entry id adopted reason signature body 1\n'
            result = subprocess.run(['bash', '-c', script, 'test', str(ROOT)], env=env)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((Path(directory) / 'ledger').exists())
