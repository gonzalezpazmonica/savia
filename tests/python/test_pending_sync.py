"""Tests de scripts/pending_sync.py y sync-github-metadata.sh (auditoría aud14)."""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "pending_sync.py"
META = ROOT / "scripts" / "sync-github-metadata.sh"


def run_sync(radar, pending, extra=()):
    env = dict(os.environ, PYTHONHASHSEED="random")
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--radar-report", str(radar), "--pending", str(pending), *extra],
        capture_output=True, text=True, env=env, timeout=60,
    )


class PendingSyncTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.pending = self.dir / "PENDING.md"
        self.pending.write_text("# Pending\n", encoding="utf-8")

    def tearDown(self):
        self.tmp.cleanup()

    def radar(self, name, items):
        p = self.dir / name
        p.write_text(json.dumps({"items": items}), encoding="utf-8")
        return p

    def test_ids_estables_entre_procesos(self):
        r = self.radar("r.json", [{"source": "gh", "id": "radar123", "score": 90, "title": "uno"}])
        run_sync(r, self.pending)
        first = self.pending.read_text(encoding="utf-8")
        # Mismo elemento, otro proceso (otra semilla de hash): no debe duplicarse
        # aunque cambie la descripción.
        r2 = self.radar("r2.json", [{"source": "gh", "id": "radar123", "score": 90, "title": "uno cambiado"}])
        for _ in range(3):
            run_sync(r2, self.pending)
        self.assertEqual(self.pending.read_text(encoding="utf-8"), first)
        self.assertEqual(first.count("### ["), 1)

    def test_id_determinista(self):
        sys.path.insert(0, str(ROOT / "scripts"))
        import importlib
        mod = importlib.import_module("pending_sync")
        ids = set()
        for _ in range(3):
            out = subprocess.run(
                [sys.executable, "-c",
                 "import sys; sys.path.insert(0, %r); import pending_sync as p; "
                 "print(p.radar_id_to_pending({'source':'gh','id':'radar123'}))" % str(ROOT / "scripts")],
                capture_output=True, text=True, env=dict(os.environ, PYTHONHASHSEED="random"),
            )
            ids.add(out.stdout.strip())
        self.assertEqual(len(ids), 1, ids)
        self.assertEqual(ids.pop(), mod.radar_id_to_pending({"source": "gh", "id": "radar123"}))

    def test_concurrencia_no_pierde_pendientes(self):
        n = 8
        procs = []
        for i in range(n):
            r = self.radar("r%d.json" % i, [{"source": "s%d" % i, "id": "x%d" % i, "score": 90, "title": "item %d" % i}])
            env = dict(os.environ)
            procs.append(subprocess.Popen(
                [sys.executable, str(SCRIPT), "--radar-report", str(r), "--pending", str(self.pending)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env))
        for p in procs:
            self.assertEqual(p.wait(timeout=60), 0)
        content = self.pending.read_text(encoding="utf-8")
        for i in range(n):
            self.assertIn("item %d" % i, content)


class SyncMetadataTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = Path(self.tmp.name)
        self.log = d / "calls.log"
        gh = d / "gh"
        gh.write_text(
            '#!/usr/bin/env bash\n'
            'if [ "$1 $2" = "repo view" ]; then echo o/r; exit 0; fi\n'
            'echo "$@" >> "%s"\n'
            '[ -n "${GH_FAIL:-}" ] && exit 1\nexit 0\n' % self.log)
        gh.chmod(0o755)
        self.env = dict(os.environ, PATH=str(d) + os.pathsep + os.environ["PATH"])

    def tearDown(self):
        self.tmp.cleanup()

    def run_meta(self, *args, **env):
        return subprocess.run(["bash", str(META), *args], capture_output=True, text=True,
                              env=dict(self.env, **env), timeout=60)

    def test_sin_confirm_no_escribe(self):
        r = self.run_meta()
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(self.log.exists())

    def test_con_confirm_escribe(self):
        r = self.run_meta("--confirm")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("--add-topic", self.log.read_text())

    def test_fallo_remoto_devuelve_error(self):
        r = self.run_meta("--confirm", GH_FAIL="1")
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn("Done.", r.stdout)


if __name__ == "__main__":
    unittest.main()
