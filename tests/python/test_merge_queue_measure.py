#!/usr/bin/env python3
"""Tests de scripts/merge-queue-measure.py (SE-556 S0: AC-1 a AC-10).

Solo lee ficheros de entrada sinteticos; nunca toca GitHub ni registros reales.
"""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, "scripts", "merge-queue-measure.py")
CUTOFF = "2026-12-01"
AS_OF = "2026-12-09T00:00:00Z"


def pr(number, ready, merged, runs=None, updates=0, closed=None):
    return {
        "number": number,
        "ready_at": ready,
        "merged_at": merged,
        "closed_at": closed or merged,
        "main_updates": updates,
        "runs": runs if runs is not None else [],
    }


def run_ci(check, sha, ts):
    return {"check": check, "sha": sha, "ts": ts}


def many(start, n, day, wait_h=2):
    out = []
    for i in range(n):
        h = 8 + i % 10
        out.append(pr(start + i, f"{day}T{h:02d}:00:00Z", f"{day}T{h + wait_h:02d}:00:00Z",
                      [run_ci("CI", "a", f"{day}T{h:02d}:05:00Z")]))
    return out


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def write_gh(self, prs, name="gh.json"):
        p = os.path.join(self.dir, name)
        with open(p, "w") as f:
            json.dump({"prs": prs}, f)
        return p

    def report(self, gh, registry=None, fmt="json", extra=()):
        cmd = [sys.executable, "-I", SCRIPT, "report", "--github", gh, "--cutoff-date", CUTOFF,
               "--as-of", AS_OF, "--format", fmt, *extra]
        if registry is not None:
            cmd += ["--registry-dir", registry]
        r = subprocess.run(cmd, capture_output=True, text=True)
        return r

    def data(self, gh, registry=None, extra=()):
        r = self.report(gh, registry, extra=extra)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)


class TestPositive(Base):
    def test_ac1_reproducible(self):
        gh = self.write_gh(many(1, 12, "2026-11-20") + many(100, 12, "2026-12-03"))
        a = self.report(gh).stdout
        b = self.report(gh).stdout
        self.assertTrue(a)
        self.assertEqual(a, b)

    def test_ac2_denominator_exclusions_cutoff_n(self):
        prs = many(1, 3, "2026-11-20")
        prs.append(pr(50, None, "2026-11-21T10:00:00Z"))                      # sin hora de lista
        prs.append(pr(51, "2026-11-22T08:00:00Z", None, closed="2026-11-22T09:00:00Z"))  # cerrada
        prs.append(pr(52, "2026-12-09T08:00:00Z", "2026-12-09T10:00:00Z"))    # posterior al corte
        d = self.data(self.write_gh(prs))
        w = d["windows"]["before"]["wait_hours"]
        self.assertEqual(w["n"], 3)
        self.assertEqual(w["included"], 3)
        self.assertEqual(w["excluded"].get("sin_hora_lista"), 1)
        self.assertEqual(d["windows"]["before"]["closed_unmerged"], 1)
        self.assertEqual(d["as_of"], AS_OF)
        self.assertEqual(d["cutoff_date"], CUTOFF)
        self.assertEqual(d["excluded_after_as_of"], 1)

    def test_ac3_median_p90_and_inconclusive(self):
        small = self.data(self.write_gh(many(1, 5, "2026-11-20") + many(100, 5, "2026-12-03", 4)))
        self.assertEqual(small["comparison"]["wait_hours"]["verdict"], "inconcluyente")
        big = self.data(self.write_gh(many(1, 12, "2026-11-20", 2) + many(100, 12, "2026-12-03", 4)))
        c = big["comparison"]["wait_hours"]
        self.assertEqual(c["verdict"], "comparable")
        self.assertEqual(c["median_diff"], 2.0)
        self.assertEqual((c["n_before"], c["n_after"]), (12, 12))
        b = big["windows"]["before"]["wait_hours"]
        self.assertEqual(b["median"], 2.0)
        self.assertEqual(b["p90"], 2.0)

    def test_p90_nearest_rank(self):
        prs = [pr(i + 1, f"2026-11-20T00:00:00Z", f"2026-11-20T{i:02d}:00:00Z") for i in range(1, 11)]
        d = self.data(self.write_gh(prs))
        self.assertEqual(d["windows"]["before"]["wait_hours"]["p90"], 9.0)
        self.assertEqual(d["windows"]["before"]["wait_hours"]["median"], 5.0)

    def test_ac4_ci_commit_vs_relaunch(self):
        runs = [run_ci("CI", "a", "2026-11-20T08:10:00Z"), run_ci("CI", "a", "2026-11-20T08:50:00Z"),
                run_ci("CI", "b", "2026-11-20T09:10:00Z"), run_ci("CI", "c", "2026-11-20T09:40:00Z"),
                run_ci("CI", "c", "2026-11-20T09:50:00Z"), run_ci("CI", "c", "2026-11-20T09:55:00Z")]
        prs = [pr(1, "2026-11-20T08:00:00Z", "2026-11-20T11:00:00Z", runs)]
        d = self.data(self.write_gh(prs))
        ci = d["windows"]["before"]["ci_repeats"]
        self.assertEqual(ci["by_commit"]["median"], 2.0)   # 3 shas -> 2 commits nuevos
        self.assertEqual(ci["relaunch"]["median"], 3.0)    # 6 runs - 3 shas

    def test_main_updates_metric(self):
        prs = [pr(1, "2026-11-20T08:00:00Z", "2026-11-20T10:00:00Z", updates=3)]
        d = self.data(self.write_gh(prs))
        self.assertEqual(d["windows"]["before"]["main_updates"]["median"], 3.0)


class TestNegative(Base):
    def test_ac5_registry_missing_empty_unreadable(self):
        gh = self.write_gh(many(1, 3, "2026-11-20"))
        empty = os.path.join(self.dir, "empty")
        os.mkdir(empty)
        bad = os.path.join(self.dir, "bad")
        os.mkdir(bad)
        with open(os.path.join(bad, "2026-11-20.jsonl"), "w") as f:
            f.write("{no es json\n")
        for reg in (os.path.join(self.dir, "no-existe"), empty, bad, None):
            d = self.data(gh, reg)
            self.assertEqual(d["registry"]["status"], "sin datos", reg)
            self.assertIsNone(d["registry"]["records"])
            self.assertEqual(d["windows"]["before"]["wait_hours"]["n"], 3)  # GitHub sigue

    def test_ac6_no_ready_is_excluded_not_estimated(self):
        prs = [pr(1, None, "2026-11-20T10:00:00Z")]
        d = self.data(self.write_gh(prs))
        w = d["windows"]["before"]["wait_hours"]
        self.assertEqual(w["n"], 0)
        self.assertIsNone(w["median"])
        self.assertEqual(w["excluded"]["sin_hora_lista"], 1)

    def test_ac6_registry_can_provide_ready(self):
        reg = os.path.join(self.dir, "reg")
        os.mkdir(reg)
        with open(os.path.join(reg, "2026-11-20.jsonl"), "w") as f:
            f.write(json.dumps({"pr": 1, "ready_at": "2026-11-20T08:00:00Z"}) + "\n")
        d = self.data(self.write_gh([pr(1, None, "2026-11-20T10:00:00Z")]), reg)
        self.assertEqual(d["registry"]["status"], "ok")
        self.assertEqual(d["windows"]["before"]["wait_hours"]["median"], 2.0)

    def test_ac7_ac8_public_report_has_no_individual_or_private_data(self):
        reg = os.path.join(self.dir, "registro-privado-xyz")
        os.mkdir(reg)
        with open(os.path.join(reg, "2026-11-20.jsonl"), "w") as f:
            f.write(json.dumps({"pr": 4242, "ready_at": "2026-11-20T08:00:00Z",
                                "operator": "Persona Ejemplo"}) + "\n")
        prs = many(7001, 12, "2026-11-20") + [pr(4242, None, "2026-11-20T10:00:00Z")]
        gh = self.write_gh(prs)
        for fmt in ("json", "md"):
            out = self.report(gh, reg, fmt=fmt).stdout
            for needle in ("7001", "7005", "4242", "Persona Ejemplo", "registro-privado-xyz",
                           self.dir, "/home/"):
                self.assertNotIn(needle, out, (fmt, needle))
        with open(SCRIPT) as f:
            src = f.read()
        self.assertNotIn("/home/", src)

    def test_ac9_inputs_untouched_and_no_writes(self):
        reg = os.path.join(self.dir, "reg")
        os.mkdir(reg)
        with open(os.path.join(reg, "2026-11-20.jsonl"), "w") as f:
            f.write(json.dumps({"pr": 1, "ready_at": "2026-11-20T08:00:00Z"}) + "\n")
        gh = self.write_gh(many(1, 3, "2026-11-20"))

        def snap():
            h = {}
            for base, _, files in os.walk(self.dir):
                for n in files:
                    p = os.path.join(base, n)
                    h[p] = hashlib.sha256(open(p, "rb").read()).hexdigest()
            return h

        before = snap()
        self.report(gh, reg)
        self.report(gh, reg, fmt="md")
        self.assertEqual(before, snap())
        with open(SCRIPT) as f:
            src = f.read()
        for forbidden in ("pr merge", "run rerun", "--method POST", "--method PUT", "--method PATCH",
                          "--method DELETE", "mutation"):
            self.assertNotIn(forbidden, src)

    def test_ac10_association_not_cause(self):
        gh = self.write_gh(many(1, 12, "2026-11-20") + many(100, 12, "2026-12-03", 4))
        md = self.report(gh, fmt="md").stdout
        self.assertIn("asociación", md)
        self.assertIn("no causa", md)
        for var in ("volumen de PR", "tamaño", "delegación"):
            self.assertIn(var, md)
        d = self.data(gh)
        self.assertTrue(d["notes"]["association_only"])
        self.assertEqual(len(d["notes"]["concurrent_changes"]), 3)

    def test_missing_input_fails_closed(self):
        r = self.report(os.path.join(self.dir, "no-existe.json"))
        self.assertNotEqual(r.returncode, 0)
        r = self.report(self.write_gh([]), extra=())
        self.assertEqual(r.returncode, 0)


if __name__ == "__main__":
    unittest.main()
