"""Tests unitarios del núcleo del guard de efectos MCP/WebFetch/WebSearch (SE-508 S1).

El remoto se sustituye por un lector falso (`remote_reader`); el mecanismo git real, con un repositorio
bare de fixture, lo cubren los tests bats (tests/hooks/test-se508-mcp-effect-guard.bats).
Corre con `python3 -m unittest` o con pytest.
"""
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import types
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("mcp_effect_guard", ROOT / ".claude/hooks/lib/mcp_effect_guard.py")
g = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(g)
CORE = ROOT / ".claude/hooks/lib/mcp_effect_guard.py"

CATALOG = """# fixture
mcp__claude_ai_Gmail__send_message: write
mcp__claude_ai_Gmail__get_message: read_only
mcp__github__merge_pull_request: merge
mcp__github__create_pull_request: write
"""
HOSTS = "docs.ejemplo.org\n"
CORE_UNTIL = 'OBSERVE_UNTIL = "2026-11-24"\n'
TODAY_OBSERVE = "2026-11-10"
TODAY_AFTER = "2026-11-25"
SEND = "mcp__claude_ai_Gmail__send_message"
GET = "mcp__claude_ai_Gmail__get_message"
MERGE = "mcp__github__merge_pull_request"


def remote(catalog=CATALOG, hosts=HOSTS, core=CORE_UNTIL):
    return lambda url: {g.CATALOG_PATH: catalog, g.HOSTS_PATH: hosts, g.CORE_PATH: core}


def no_remote(url):
    return None


def env(**kw):
    base = {"SAVIA_MCP_GUARD_TEST": "1", "BATS_TEST_FILENAME": "x", "SAVIA_MCP_GUARD_TEST_TODAY": TODAY_OBSERVE}
    base.update(kw)
    return base


def after(**kw):
    return env(SAVIA_MCP_GUARD_TEST_TODAY=TODAY_AFTER, **kw)


def call(tool, args=None):
    return json.dumps({"tool_name": tool, "tool_input": args or {}}).encode()


class GuardTest(unittest.TestCase):
    def setUp(self):
        self._d = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._d.name)

    def tearDown(self):
        self._d.cleanup()

    def tree(self, catalog=CATALOG, hosts=HOSTS, core=CORE_UNTIL):
        (self.tmp / "config").mkdir(exist_ok=True)
        for rel, text in (("config/mcp-effect-catalog.yaml", catalog), ("config/webfetch-allow-hosts", hosts),
                          (".claude/hooks/lib/mcp_effect_guard.py", core)):
            p = self.tmp / rel
            if text is None:
                if p.exists():
                    p.unlink()
                continue
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")
        return str(self.tmp)

    def run_guard(self, payload, e=None, rr=None, tree=None, **kw):
        return g.decide(payload, tree or self.tree(), e or env(), remote_reader=rr or remote(), **kw)

    # AC-1
    def test_read_only_passes_without_decision(self):
        v = self.run_guard(call(GET))
        self.assertEqual(v.decision, "pass")
        self.assertIsNone(v.log)

    # AC-2
    def test_write_asks_with_destination_and_effect(self):
        v = self.run_guard(call(SEND, {"to": ["a@x.test", "b@x.test"], "cc": ["c@x.test"], "subject": "Plan de la semana"}))
        self.assertEqual(v.decision, "ask")
        self.assertIn('Savia quiere enviar un correo a 3 personas (asunto: "Plan de la semana"). ¿Lo envío?', v.reason)
        self.assertIn("destino: 3 personas", v.reason)
        self.assertIn("efecto: enviar un correo", v.reason)

    # AC-2b
    def test_loosened_tree_catalog_still_asks(self):
        loose = CATALOG.replace("send_message: write", "send_message: read_only")
        self.assertEqual(self.run_guard(call(SEND), tree=self.tree(catalog=loose)).decision, "ask")

    def test_hardened_tree_catalog_applies(self):
        hard = CATALOG.replace("get_message: read_only", "get_message: write")
        self.assertEqual(self.run_guard(call(GET), tree=self.tree(catalog=hard)).decision, "ask")

    # AC-2d
    def test_no_remote_turns_read_only_into_ask(self):
        self.assertEqual(self.run_guard(call(GET), rr=no_remote).decision, "ask")

    def test_no_remote_autonomous_denies(self):
        self.assertEqual(self.run_guard(call(GET), e=env(SAVIA_AUTONOMOUS_RUN="1"), rr=no_remote).decision, "deny")

    def test_no_remote_allows_no_host(self):
        v = self.run_guard(call("WebFetch", {"url": "https://docs.ejemplo.org/guia"}), rr=no_remote)
        self.assertEqual(v.decision, "ask")

    def test_remote_until_earlier_wins(self):
        v = self.run_guard(call("WebFetch", {"url": "https://otro.test/"}),
                           tree=self.tree(core='OBSERVE_UNTIL = "2027-01-01"\n'),
                           rr=remote(core='OBSERVE_UNTIL = "2026-11-01"\n'))
        self.assertEqual(v.decision, "ask")  # el remoto ya caducó: enforce

    # AC-3
    def test_merge_denied_citing_se343(self):
        v = self.run_guard(call(MERGE, {"pull_number": 1}))
        self.assertEqual(v.decision, "deny")
        self.assertIn("SE-343", v.reason)

    def test_merge_in_remote_only_is_denied(self):
        loose = CATALOG.replace("merge_pull_request: merge", "merge_pull_request: read_only")
        self.assertEqual(self.run_guard(call(MERGE), tree=self.tree(catalog=loose)).decision, "deny")

    def test_uppercase_mcp_prefix_merge_denied(self):
        v = self.run_guard(call("MCP__github__merge_pull_request", {"pull_number": 1}))
        self.assertEqual(v.decision, "deny")

    def test_mixed_case_mcp_prefix_unknown_asks(self):
        v = self.run_guard(call("Mcp__nuevo__borra_todo"))
        self.assertEqual(v.decision, "ask")

    # AC-4
    def test_uncatalogued_asks(self):
        v = self.run_guard(call("mcp__claude_ai_Nuevo__hacer_algo"))
        self.assertEqual(v.decision, "ask")
        self.assertIn("sin clasificar", v.reason)

    def test_missing_from_remote_counts_as_uncatalogued(self):
        self.assertEqual(self.run_guard(call(GET), rr=remote(catalog=None)).decision, "ask")

    # AC-5
    def test_bad_stdin_asks(self):
        for raw in (b"", b"   ", b"{no json", b"[]", b'{"tool_input":{}}', b"\xff\xfe",
                    b'{"tool_name":"mcp__claude_ai_Gmail__get_message","tool_input":"x"}'):
            with self.subTest(raw=raw):
                self.assertEqual(self.run_guard(raw).decision, "ask")

    def test_webfetch_without_url_asks(self):
        self.assertEqual(self.run_guard(call("WebFetch", {})).decision, "ask")

    def test_missing_or_bad_catalog_asks(self):
        for catalog in (None, "mcp__x__y: escribe\n", "a: write\na: read_only\n", ""):
            for tool, args in ((GET, {}), ("WebFetch", {"url": "https://docs.ejemplo.org/"}), ("WebSearch", {"query": "x"})):
                with self.subTest(catalog=catalog, tool=tool):
                    self.assertEqual(self.run_guard(call(tool, args), tree=self.tree(catalog=catalog)).decision, "ask")

    def test_codex_p1_3_missing_or_bad_tree_catalog_keeps_remote_merge_denied(self):
        # Revisión Codex #1525 P1-3: borrar o corromper el catálogo local no puede rebajar un merge de deny a ask.
        for catalog in (None, "invalid: broken\n", ""):
            with self.subTest(catalog=catalog):
                v = self.run_guard(call(MERGE), tree=self.tree(catalog=catalog))
                self.assertEqual(v.decision, "deny")
                self.assertIn("SE-343", v.reason)

    def test_codex_p1_3_negative_missing_tree_catalog_still_asks_for_non_merge(self):
        # Negativo: sin catálogo local, lo que no es merge en el remoto sigue preguntando (no pasa).
        for tool in (GET, SEND):
            with self.subTest(tool=tool):
                self.assertEqual(self.run_guard(call(tool), tree=self.tree(catalog=None)).decision, "ask")
        # y sin remoto tampoco pasa
        self.assertEqual(self.run_guard(call(MERGE), tree=self.tree(catalog=None), rr=no_remote).decision, "ask")

    def test_tool_out_of_scope_not_decided(self):
        self.assertEqual(self.run_guard(call("Bash", {"command": "ls"})).decision, "pass")

    # AC-6
    def test_webfetch_allowed_host_passes(self):
        v = self.run_guard(call("WebFetch", {"url": "https://docs.ejemplo.org/guia/instalar"}), e=after())
        self.assertEqual(v.decision, "pass")

    def test_webfetch_enforce_asks(self):
        for url in ("https://docs.ejemplo.org/api?token=abc123", "https://docs.ejemplo.org/a#frag",
                    "https://docs.ejemplo.org/" + "a/" * 100, "https://docs.ejemplo.org/" + "b" * 65,
                    "https://otro.test/limpio"):
            with self.subTest(url=url):
                self.assertEqual(self.run_guard(call("WebFetch", {"url": url}), e=after()).decision, "ask")

    def test_webfetch_observe_logs_instead_of_asking(self):
        v = self.run_guard(call("WebFetch", {"url": "https://otro.test/x?q=1"}))
        self.assertEqual(v.decision, "pass")
        self.assertEqual(v.log["decision"], "would_ask")

    def test_path_limit_200(self):
        path = "/" + "/".join(["c" * 49] * 4)
        self.assertEqual(len(path), 200)
        ok = self.run_guard(call("WebFetch", {"url": "https://docs.ejemplo.org" + path}), e=after())
        over = self.run_guard(call("WebFetch", {"url": "https://docs.ejemplo.org" + path + "c"}), e=after())
        self.assertEqual((ok.decision, over.decision), ("pass", "ask"))

    def test_prototype_message_for_unknown_site(self):
        v = self.run_guard(call("WebFetch", {"url": "https://datos-ejemplo.test/x?" + "q" * 142}), e=after())
        self.assertIn("Savia quiere abrir una web que no está en tu lista. Sitio: datos-ejemplo.test.", v.reason)
        self.assertIn("La dirección lleva 142 caracteres de más (datos después del ?).", v.reason)

    # AC-7
    def test_host_boundaries(self):
        for url in ("https://docs.ejemplo.org.atacante.net/", "https://atacante.net/docs.ejemplo.org",
                    "https://docs.ejemplo.org@atacante.test/", "https://docs.ejemplo.org:8443/", "http://docs.ejemplo.org/"):
            with self.subTest(url=url):
                self.assertEqual(self.run_guard(call("WebFetch", {"url": url}), e=after()).decision, "ask")

    def test_host_normalization_allows_case_and_trailing_dot(self):
        v = self.run_guard(call("WebFetch", {"url": "https://DOCS.Ejemplo.org./guia"}), e=after())
        self.assertEqual(v.decision, "pass")

    def test_host_needs_both_lists(self):
        v = self.run_guard(call("WebFetch", {"url": "https://nuevo.test/"}), e=after(),
                           tree=self.tree(hosts="docs.ejemplo.org\nnuevo.test\n"))
        self.assertEqual(v.decision, "ask")

    # AC-8
    def test_claude_never_delegates(self):
        for var in ({"SAVIA_GATES_PIN": "1"}, {"SAVIA_MCP_GUARD": "space"}):
            with self.subTest(var=var):
                v = self.run_guard(call(SEND), e=env(**var), frontend="claude", pin_fixed=True)
                self.assertEqual(v.decision, "ask")

    def test_opencode_pinned_delegates_with_log(self):
        v = self.run_guard(call(SEND), e=env(SAVIA_GATES_PIN="1"), frontend="opencode", pin_fixed=True)
        self.assertEqual(v.decision, "pass")
        self.assertEqual(v.log["decision"], "delegated")

    def test_opencode_space_var_without_pin_asks(self):
        v = self.run_guard(call(SEND), e=env(SAVIA_MCP_GUARD="space"), frontend="opencode", pin_fixed=False)
        self.assertEqual(v.decision, "ask")

    def test_merge_never_delegated(self):
        v = self.run_guard(call(MERGE), e=env(SAVIA_GATES_PIN="1", SAVIA_MCP_GUARD="space"), frontend="opencode", pin_fixed=True)
        self.assertEqual(v.decision, "deny")

    # AC-8b
    def test_autonomous_denies_before_observe_until(self):
        for payload in (call(SEND), call("mcp__claude_ai_Nuevo__x"), b"{malo", call("WebFetch", {"url": "https://otro.test/"})):
            with self.subTest(payload=payload):
                self.assertEqual(self.run_guard(payload, e=env(SAVIA_AUTONOMOUS_RUN="1")).decision, "deny")

    def test_run_id_counts_as_autonomous(self):
        self.assertEqual(self.run_guard(call(SEND), e=env(SAVIA_RUN_ID="r1")).decision, "deny")

    def test_autonomous_websearch_observed(self):
        v = self.run_guard(call("WebSearch", {"query": "algo"}), e=env(SAVIA_AUTONOMOUS_RUN="1"))
        self.assertEqual(v.decision, "pass")
        self.assertEqual(v.log["decision"], "observed")

    def test_autonomous_never_delegates(self):
        v = self.run_guard(call(SEND), e=env(SAVIA_AUTONOMOUS_RUN="1", SAVIA_GATES_PIN="1"), frontend="opencode", pin_fixed=True)
        self.assertEqual(v.decision, "deny")

    # AC-8c
    def test_until_yesterday_enforces(self):
        v = self.run_guard(call("WebSearch", {"query": "x"}), e=env(SAVIA_MCP_GUARD_TEST_TODAY="2026-11-25"))
        self.assertEqual(v.decision, "ask")

    def test_until_today_still_observes(self):
        v = self.run_guard(call("WebSearch", {"query": "x"}), e=env(SAVIA_MCP_GUARD_TEST_TODAY="2026-11-24"))
        self.assertEqual(v.decision, "pass")

    def test_unreadable_tree_constant_enforces(self):
        v = self.run_guard(call("WebSearch", {"query": "x"}), tree=self.tree(core="OBSERVE_UNTIL = mañana\n"))
        self.assertEqual(v.decision, "ask")

    def test_remote_without_core_uses_tree(self):
        self.assertEqual(self.run_guard(call("WebSearch", {"query": "x"}), rr=remote(core=None)).decision, "pass")

    def test_remote_core_without_constant_enforces(self):
        v = self.run_guard(call("WebSearch", {"query": "x"}), rr=remote(core="# sin constante\n"))
        self.assertEqual(v.decision, "ask")

    # Inyección de pruebas solo dentro de bats
    def test_injection_requires_bats(self):
        e = {"SAVIA_MCP_GUARD_TEST": "1", "SAVIA_MCP_GUARD_TEST_REMOTE": "/tmp/x"}
        self.assertEqual(g.remote_url(e), g.CANONICAL_REMOTE)
        e["BATS_TEST_FILENAME"] = "t.bats"
        self.assertEqual(g.remote_url(e), "/tmp/x")

    # Revisión #1525 de seguridad, P2-1: el registro solo se desvía dentro de bats
    def test_log_path_override_requires_bats(self):
        default = str(self.tmp / "output" / "mcp-effect-guard" / "decisions.jsonl")
        e = {"SAVIA_MCP_GUARD_TEST_LOG": "/tmp/otro.jsonl", "SAVIA_MCP_GUARD_LOG": "/tmp/viejo.jsonl"}
        self.assertEqual(g.log_path(str(self.tmp), e), default)
        e.update({"SAVIA_MCP_GUARD_TEST": "1", "BATS_TEST_FILENAME": "t.bats"})
        self.assertEqual(g.log_path(str(self.tmp), e), "/tmp/otro.jsonl")

    # Revisión #1525 de seguridad, P2-4: la lectura del remoto tiene un tope global, no solo uno por orden
    def test_remote_read_respects_global_budget(self):
        import os
        import time
        from unittest import mock
        bindir = self.tmp / "bin"
        bindir.mkdir()
        fake = bindir / "git"
        fake.write_text("#!/bin/sh\nsleep 2\nexit 0\n")  # cada orden cabe en su tope propio (≥3 s salvo init)
        fake.chmod(0o755)
        with mock.patch.dict(os.environ, {"PATH": f"{bindir}:{os.environ.get('PATH', '')}"}), \
                mock.patch.object(g, "REMOTE_BUDGET", 1.5, create=True):
            t0 = time.monotonic()
            self.assertIsNone(g.read_remote("https://x.test/r.git"))
            elapsed = time.monotonic() - t0
        # Sin tope global: init (2 s) + ls-remote cortado a los 3 s ≈ 5 s.
        self.assertLess(elapsed, 2.5)

    def test_run_with_spent_deadline_does_not_launch(self):
        import time
        with self.assertRaises(g.Unreadable):
            g._run(["/nonexistent-git"], str(self.tmp), {}, 5, time.monotonic() - 1)

    def test_real_constant_is_a_date(self):
        text = (ROOT / ".claude/hooks/lib/mcp_effect_guard.py").read_text(encoding="utf-8")
        self.assertIsNotNone(g.parse_until(text))


# ---------------------------------------------------------------- revisión PR #1725
# c P2-2: la línea sin persona se elige por `kind` (lo pone check_url), no por el prefijo del motivo.
# s P2-2: el fichero de la persona se lee con tope y solo si es fichero normal; si no, ningún host.
# s P2-3: sin HOME, la lista de la persona se busca en el directorio de la cuenta (pwd).
# HOME y pwd apuntan a directorios temporales: nada toca el ~/.savia real.

R_HOSTS = "docs.ejemplo.org\ndocs.otro.org\n"


def r_remote(url):
    return {g.CATALOG_PATH: CATALOG, g.HOSTS_PATH: R_HOSTS, g.CORE_PATH: 'OBSERVE_UNTIL = "2026-11-24"\n'}


def r_env(**kw):
    base = {"SAVIA_MCP_GUARD_TEST": "1", "BATS_TEST_FILENAME": "x", "SAVIA_MCP_GUARD_TEST_TODAY": "2026-11-28"}
    base.update(kw)
    return base


def r_fetch(url):
    return json.dumps({"tool_name": "WebFetch", "tool_input": {"url": url}}).encode()


class ReviewBase(unittest.TestCase):
    def setUp(self):
        self._d = tempfile.TemporaryDirectory()
        self.tmp = pathlib.Path(self._d.name)
        self.root = self.tmp / "repo"
        (self.root / "config").mkdir(parents=True)
        (self.root / "config/webfetch-allow-hosts").write_text(R_HOSTS, encoding="utf-8")
        (self.root / "config/mcp-effect-catalog.yaml").write_text(CATALOG, encoding="utf-8")
        self.home = self.tmp / "home"
        (self.home / ".savia").mkdir(parents=True)
        self.person = self.home / ".savia/webfetch-allow-hosts"

    def tearDown(self):
        self._d.cleanup()


class KindTest(ReviewBase):
    """c P2-2: el tipo de rechazo viaja en el registro, no se deduce del texto."""

    def test_blocked_notice_uses_kind_not_reason_text(self):
        self.assertEqual(g.blocked_notice("outside", "h.test"), "se bloqueó una web fuera de tu lista: h.test")
        self.assertEqual(g.blocked_notice("listed_with_data", "h.test"),
                         "se bloqueó una web de tu lista con datos en la dirección: h.test")
        self.assertEqual(g.blocked_notice("unverifiable", "h.test"),
                         "se bloqueó una dirección que no se puede comprobar: h.test")

    def test_unknown_kind_is_the_cautious_line(self):
        self.assertEqual(g.blocked_notice("", ""), "se bloqueó una dirección que no se puede comprobar: desconocido")

    def test_log_carries_kind_for_each_case(self):
        e = r_env(SAVIA_AUTONOMOUS_RUN="1", HOME=str(self.home))
        cases = (("https://fuera.test/x", "outside"), ("https://docs.ejemplo.org/a?q=1", "listed_with_data"),
                 ("http://docs.ejemplo.org/", "unverifiable"))
        for url, kind in cases:
            v = g.decide(r_fetch(url), str(self.root), e, remote_reader=r_remote)
            self.assertEqual(v.decision, "deny", url)
            self.assertEqual(v.log.get("kind"), kind, url)
            self.assertEqual(v.log["summary"], g.blocked_notice(kind, v.log["host"]), url)


class PersonFileTest(ReviewBase):
    """s P2-2: fichero de la persona con tope de tamaño y solo si es fichero normal."""

    def test_small_person_file_still_narrows(self):
        self.person.write_text("docs.otro.org\n", encoding="utf-8")
        self.assertEqual(g.local_hosts(str(self.root), {"HOME": str(self.home)}), {"docs.otro.org"})

    def test_oversized_person_file_allows_no_host(self):
        # Líneas válidas, pero el fichero pasa del tope: ilegible → ningún host (no la lista por defecto).
        line = "docs.ejemplo.org\n"
        self.person.write_text(line * (g.PERSON_HOSTS_MAX_BYTES // len(line) + 2), encoding="utf-8")
        self.assertEqual(g.local_hosts(str(self.root), {"HOME": str(self.home)}), set())

    def test_person_file_at_limit_is_read(self):
        line = "docs.ejemplo.org\n"
        n = g.PERSON_HOSTS_MAX_BYTES // len(line)
        self.person.write_text(line * n, encoding="utf-8")
        self.assertEqual(g.local_hosts(str(self.root), {"HOME": str(self.home)}), {"docs.ejemplo.org"})

    def test_fifo_person_file_does_not_hang_and_allows_no_host(self):
        os.mkfifo(self.person)
        code = ("import importlib.util,sys;"
                "s=importlib.util.spec_from_file_location('m',sys.argv[1]);m=importlib.util.module_from_spec(s);"
                "s.loader.exec_module(m);print(sorted(m.local_hosts(sys.argv[2],{'HOME':sys.argv[3]})))")
        try:
            out = subprocess.run([sys.executable, "-I", "-c", code, str(CORE), str(self.root), str(self.home)],
                                 capture_output=True, text=True, timeout=10)
        except subprocess.TimeoutExpired:
            self.fail("leer un FIFO como lista de la persona cuelga el guard")
        self.assertEqual(out.stdout.strip(), "[]", out.stderr)


class HomeFallbackTest(ReviewBase):
    """s P2-3: sin HOME, la lista de la persona sale del directorio de la cuenta."""

    def setUp(self):
        super().setUp()
        self._pwd = g.pwd.getpwuid
        g.pwd.getpwuid = lambda uid: types.SimpleNamespace(pw_dir=str(self.home))

    def tearDown(self):
        g.pwd.getpwuid = self._pwd
        super().tearDown()

    def test_no_home_uses_account_dir(self):
        self.person.write_text("docs.otro.org\n", encoding="utf-8")
        self.assertEqual(g.local_hosts(str(self.root), {}), {"docs.otro.org"})

    def test_no_home_and_no_person_file_uses_tree(self):
        self.assertEqual(g.local_hosts(str(self.root), {}), {"docs.ejemplo.org", "docs.otro.org"})


if __name__ == "__main__":
    unittest.main()
