#!/usr/bin/env python3
"""Tests de `fetch` y de las definiciones de scripts/merge-queue-measure.py (SE-556 S0, ronda de revision r1).

`fetch` se prueba con una funcion `run_gh` sustituida: nunca toca GitHub.
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, "scripts", "merge-queue-measure.py")
spec = importlib.util.spec_from_file_location("mqm", SCRIPT)
mqm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mqm)


def page(nodes, nxt=None):
    return {"nodes": nodes, "pageInfo": {"hasNextPage": nxt is not None, "endCursor": nxt}}


def commit(oid, msg="x", runs=("CI",), suites_more=False, runs_more=False):
    suite = {"checkRuns": {**page([{"name": r, "completedAt": "2026-11-20T09:00:00Z"} for r in runs]),
                           "totalCount": len(runs)}}
    if runs_more:
        suite["checkRuns"]["pageInfo"]["hasNextPage"] = True
    return {"commit": {"oid": oid, "message": msg, "checkSuites": {
        "nodes": [suite], "pageInfo": {"hasNextPage": suites_more, "endCursor": None}}}}


class FakeGh:
    """Responde a la busqueda (lista de PR) y a la consulta por PR; registra las llamadas."""

    def __init__(self, listing, details, fail_on=None):
        self.listing, self.details, self.calls, self.fail_on = listing, details, [], fail_on

    def __call__(self, query, variables):
        self.calls.append((query, dict(variables)))
        if self.fail_on and self.fail_on in query:
            return None
        if "search(" in query:
            pages = self.listing
            idx = int(variables.get("c") or 0)
            nxt = str(idx + 1) if idx + 1 < len(pages) else None
            return {"data": {"search": {**page(pages[idx], nxt)}}}
        return {"data": {"repository": {"pullRequest": self.details[variables["n"]](variables.get("cc"))}}}


def basic(n):
    return {"number": n, "mergedAt": "2026-11-20T10:00:00Z", "closedAt": "2026-11-20T10:00:00Z",
            "createdAt": "2026-11-20T08:00:00Z", "isDraft": False}


def detail(commit_pages, timeline=None, tl_more=False):
    def f(cursor):
        i = int(cursor or 0)
        nxt = str(i + 1) if i + 1 < len(commit_pages) else None
        return {"timelineItems": {**page(timeline or []), "pageInfo": {"hasNextPage": tl_more, "endCursor": None}},
                "commits": page(commit_pages[i], nxt)}
    return f


def run_fetch(gh, tmp):
    out = os.path.join(tmp, "o.json")
    orig = mqm.run_gh
    mqm.run_gh = gh
    try:
        rc = mqm.main(["fetch", "--repo", "o/r", "--since", "2026-11-01", "--out", out])
    finally:
        mqm.run_gh = orig
    data = json.load(open(out)) if os.path.exists(out) else None
    return rc, data


class TestFetch(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.t.cleanup()

    def test_p1_1_small_pages_and_pagination(self):
        # busqueda en dos paginas; commits en dos paginas
        gh = FakeGh([[basic(1)], [basic(2)]],
                    {1: detail([[commit("a")], [commit("b")]]), 2: detail([[commit("c")]])})
        rc, d = run_fetch(gh, self.t.name)
        self.assertEqual(rc, 0)
        self.assertEqual([p["number"] for p in d["prs"]], [1, 2])
        self.assertEqual({r["sha"] for r in d["prs"][0]["runs"]}, {"a", "b"})
        import re
        for q, _ in gh.calls:
            m = re.search(r"search\([^)]*first:(\d+)", q)
            if m:
                self.assertLessEqual(int(m.group(1)), 2)  # first:10 daba HTTP 502 en el repo real
        self.assertTrue(any("pullRequest(" in q for q, _ in gh.calls))  # consulta por PR

    def test_p1_1_failure_midway_fails_closed_without_output(self):
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a")]])}, fail_on="pullRequest(")
        rc, d = run_fetch(gh, self.t.name)
        self.assertEqual(rc, 2)
        self.assertIsNone(d)

    def test_ac6_no_ready_event_is_not_replaced_by_created_at(self):
        # PR no draft sin evento READY_FOR_REVIEW: ready_at queda null (nunca createdAt) y el informe la excluye con motivo
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a")]])})
        rc, d = run_fetch(gh, self.t.name)
        self.assertEqual(rc, 0)
        self.assertIsNone(d["prs"][0]["ready_at"])
        out = mqm.build(d["prs"], "2026-11-15", "2026-12-01T00:00:00Z", ({}, {"status": "sin datos"}))
        w = out["windows"]["after"]["wait_hours"]
        self.assertEqual(w["n"], 0)
        self.assertEqual(w["excluded"].get("sin_hora_lista"), 1)

    def test_empty_search_on_renamed_or_unknown_repo_fails_closed(self):
        # la busqueda con el nombre antiguo de un repo devuelve cero sin error: no es «no hay PR»
        for name in ("o/nuevo", None):
            def gh(query, variables, name=name):
                if "search(" in query:
                    return {"data": {"search": page([])}}
                return {"data": {"repository": {"nameWithOwner": name} if name else None}}
            rc, d = run_fetch(gh, self.t.name)
            self.assertEqual(rc, 2, name)
            self.assertIsNone(d, name)

    def test_empty_search_on_current_name_is_a_valid_empty_result(self):
        def gh(query, variables):
            if "search(" in query:
                return {"data": {"search": page([])}}
            return {"data": {"repository": {"nameWithOwner": "O/R"}}}
        rc, d = run_fetch(gh, self.t.name)
        self.assertEqual((rc, d), (0, {"prs": []}))

    def test_p1_2_truncation_flagged(self):
        for kw in ({"suites_more": True}, {"runs_more": True}):
            gh = FakeGh([[basic(1)]], {1: detail([[commit("a", **kw)]])})
            rc, d = run_fetch(gh, self.t.name)
            self.assertEqual(rc, 0)
            self.assertTrue(d["prs"][0]["truncated"], kw)
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a")]], tl_more=True)})
        rc, d = run_fetch(gh, self.t.name)
        self.assertTrue(d["prs"][0]["truncated"])
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a")]])})
        rc, d = run_fetch(gh, self.t.name)
        self.assertFalse(d["prs"][0]["truncated"])

    def test_p1_2_report_excludes_truncated_with_reason(self):
        prs = [{"number": 1, "ready_at": "2026-11-20T08:00:00Z", "merged_at": "2026-11-20T10:00:00Z",
                "closed_at": "2026-11-20T10:00:00Z", "main_updates": 0, "truncated": True,
                "runs": [{"check": "CI", "sha": "a", "ts": "x"}]}]
        p = os.path.join(self.t.name, "g.json")
        json.dump({"prs": prs}, open(p, "w"))
        r = subprocess.run([sys.executable, "-I", SCRIPT, "report", "--github", p, "--cutoff-date",
                            "2026-12-01", "--as-of", "2026-12-09T00:00:00Z"], capture_output=True, text=True)
        d = json.loads(r.stdout)
        ci = d["windows"]["before"]["ci_repeats"]["by_commit"]
        self.assertEqual(ci["n"], 0)
        self.assertEqual(ci["excluded"].get("truncada"), 1)
        self.assertEqual(d["windows"]["before"]["main_updates"]["excluded"].get("truncada"), 1)
        self.assertEqual(d["windows"]["before"]["wait_hours"]["n"], 1)  # la espera no depende del truncado

    def test_p2_1_checkruns_all_and_unit(self):
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a")]])})
        run_fetch(gh, self.t.name)
        detail_q = [q for q, _ in gh.calls if "pullRequest(" in q][0]
        self.assertIn("checkType:ALL", detail_q.replace(" ", ""))

    def test_p2_1_relaunch_is_per_check_not_summed(self):
        runs = [{"check": c, "sha": "a", "ts": "t"} for c in ("lint", "test", "build", "lint", "test", "build")]
        # un relanzamiento de un workflow con 3 checks = 1 relanzamiento, no 3
        self.assertEqual(mqm.ci_repeats(runs), (0, 1))

    def test_p2_2_force_push_not_counted_as_main_update(self):
        tl = [{"__typename": "HeadRefForcePushedEvent"}] * 3
        gh = FakeGh([[basic(1)]], {1: detail([[commit("a"), commit("b", msg="Merge branch 'main' into x")]],
                                              timeline=tl)})
        rc, d = run_fetch(gh, self.t.name)
        self.assertEqual(d["prs"][0]["main_updates"], 1)

    def test_p2_2_heuristic_declared(self):
        p = os.path.join(self.t.name, "g.json")
        json.dump({"prs": []}, open(p, "w"))
        r = subprocess.run([sys.executable, "-I", SCRIPT, "report", "--github", p, "--cutoff-date",
                            "2026-12-01", "--as-of", "2026-12-09T00:00:00Z", "--format", "md"],
                           capture_output=True, text=True)
        self.assertIn("merge de main en la rama", r.stdout)

    def test_p2_3_no_data_text(self):
        p = os.path.join(self.t.name, "g.json")
        json.dump({"prs": []}, open(p, "w"))
        r = subprocess.run([sys.executable, "-I", SCRIPT, "report", "--github", p, "--cutoff-date",
                            "2026-12-01", "--as-of", "2026-12-09T00:00:00Z", "--format", "md"],
                           capture_output=True, text=True)
        self.assertNotIn("None", r.stdout)
        self.assertIn("sin datos", r.stdout)


if __name__ == "__main__":
    unittest.main()
