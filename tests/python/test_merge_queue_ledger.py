#!/usr/bin/env python3
"""Tests del registro real del merge-sprint (SE-433) en scripts/merge-queue-measure.py (SE-556 S0).

El registro es un ledger.jsonl con eventos (MERGED, RESYNC, PARK...) y el numero de PR como texto.
Entradas sinteticas; nunca toca registros reales.
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, "scripts", "merge-queue-measure.py")


def gh_pr(n, day="2026-11-20"):
    return {"number": n, "ready_at": f"{day}T08:00:00Z", "merged_at": f"{day}T10:00:00Z",
            "closed_at": f"{day}T10:00:00Z", "main_updates": 0, "runs": []}


def ev(event, pr, ts="2026-11-20T09:00:00Z"):
    return {"event": event, "pr": str(pr), "ts": ts, "prev": "x"}


class TestLedger(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.reg = os.path.join(self.t.name, "reg")
        os.mkdir(self.reg)

    def tearDown(self):
        self.t.cleanup()

    def ledger(self, events, extra="", name="ledger.jsonl"):
        with open(os.path.join(self.reg, name), "w") as f:
            f.write("".join(json.dumps(e) + "\n" for e in events) + extra)

    def run_report(self, prs, registry=True, fmt="json"):
        gh = os.path.join(self.t.name, "gh.json")
        with open(gh, "w") as f:
            json.dump({"prs": prs}, f)
        cmd = [sys.executable, "-I", SCRIPT, "report", "--github", gh, "--cutoff-date", "2026-12-01",
               "--as-of", "2026-12-09T00:00:00Z", "--format", fmt]
        if registry:
            cmd += ["--registry-dir", self.reg]
        r = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def metric(self, prs, registry=True):
        d = json.loads(self.run_report(prs, registry))
        return d, d["windows"]["before"]["sprint_resyncs"]

    def test_resyncs_per_merged_pr_and_outside_registry_excluded(self):
        self.ledger([ev("RESYNC", 1), ev("RESYNC", 1), ev("MERGED", 1),
                     ev("RESYNC", 2), ev("RESYNC", 2), ev("RESYNC", 2), ev("MERGED", 2),
                     ev("MERGED", 3), {"event": "GRANT", "ts": "2026-11-20T07:00:00Z"}])
        d, m = self.metric([gh_pr(1), gh_pr(2), gh_pr(3), gh_pr(4)])
        self.assertEqual(d["registry"]["status"], "ok")
        self.assertEqual(d["registry"]["records"], 3)
        self.assertEqual(d["registry"]["unreadable"], 0)  # GRANT y campos sin uso no son basura
        self.assertEqual((m["n"], m["median"], m["p90"]), (3, 2.0, 3.0))  # la PR 3 es un cero observado
        self.assertEqual(m["excluded"], {"fuera_del_registro": 1})        # la PR 4 nunca cuenta como cero
        self.assertEqual(d["windows"]["before"]["main_updates"]["n"], 4)  # la serie de GitHub no se mezcla

    def test_events_after_as_of_are_ignored(self):
        self.ledger([ev("RESYNC", 1), ev("MERGED", 1)])
        a = self.run_report([gh_pr(1)])
        self.ledger([ev("RESYNC", 1), ev("MERGED", 1),
                     ev("RESYNC", 1, "2026-12-09T00:00:01Z"), ev("MERGED", 99, "2026-12-10T00:00:00Z")])
        self.assertEqual(a, self.run_report([gh_pr(1)]))  # AC-1: el registro crece, el corte no cambia

    def test_no_registry_is_no_data_never_zero(self):
        for registry in (False, True):  # ausente y vacio
            d, m = self.metric([gh_pr(1)], registry)
            self.assertEqual(d["registry"]["status"], "sin datos")
            self.assertEqual((m["n"], m["median"]), (0, None))
            self.assertEqual(m["excluded"], {"sin_registro": 1})

    def test_corrupt_line_makes_the_count_no_data(self):
        self.ledger([ev("MERGED", 1)], extra="{roto\n")  # la linea perdida podia ser un RESYNC
        d, m = self.metric([gh_pr(1)])
        self.assertEqual((m["n"], m["median"]), (0, None))
        self.assertEqual(m["excluded"], {"registro_incompleto": 1})

    def test_report_has_no_pr_numbers_and_declares_the_source(self):
        self.ledger([ev("RESYNC", 7351), ev("MERGED", 7351)])
        md = self.run_report([gh_pr(7351)], fmt="md")
        self.assertNotIn("7351", md)
        self.assertIn("puestas al día del sprint", md)
        self.assertIn("RESYNC", md)


if __name__ == "__main__":
    unittest.main()
