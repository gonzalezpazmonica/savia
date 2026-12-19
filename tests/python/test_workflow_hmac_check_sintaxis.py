"""El detector de la cabeza de la PR reconoce todas las sintaxis equivalentes de contexto.

Hallazgo de Codex (contra-evaluación de #1783): solo se reconocía `github.event.pull_request.head.sha`
con puntos; `github['event']['pull_request']['head']['sha']` llegaba a `with.ref` sin avisar.
Se normaliza la expresión a forma canónica; lo no normalizable falla cerrado.
"""
import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "workflow-hmac-check.py"
SPEC = importlib.util.spec_from_file_location("workflow_hmac_check_sintaxis", SCRIPT)
CHECKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKER)

HEAD_FORMS = [
    "github.event.pull_request.head.sha",
    "github['event']['pull_request']['head']['sha']",
    'github["event"]["pull_request"]["head"]["sha"]',
    "github.event['pull_request'].head['sha']",
    "github['event'].pull_request['head'].sha",
    "github[ 'event' ][ 'pull_request' ][ 'head' ][ 'sha' ]",
    "github . event . pull_request . head . sha",
    "GitHub.Event.Pull_Request.Head.SHA",
    "GITHUB['EVENT']['PULL_REQUEST']['HEAD']['REF']",
    "github.event.pull_request.head.ref",
    "github['head_ref']",
    "github[\"head_ref\"]",
    "github.HEAD_REF",
    "github.event.pull_request['head'][format('{0}', 'sha')]",
    "github.event.pull_request.head[needs.x.outputs.k]",
    "github[needs.x.outputs.k].pull_request.head.sha",
    "github.event.pull_request.*.sha",
    "github.event.pull_request",
    "toJSON(github.event.pull_request)",
]
SAFE_FORMS = [
    "github.event.pull_request.number",
    "github['event']['pull_request']['number']",
    "github.event.pull_request.base.sha",
    "github['event']['pull_request']['base']['ref']",
    "github.repository",
    "github['sha']",
    "github.event.pull_request.head.repo.full_name",
]


def wf(expr, bare=False):
    ref = expr if bare else "${{ %s }}" % expr
    return {"jobs": {"j": {"steps": [{"uses": "actions/checkout@" + "a" * 40, "with": {"ref": ref}}]}}}


class SintaxisTests(unittest.TestCase):
    def test_formas_equivalentes_de_la_cabeza_se_detectan(self):
        for expr in HEAD_FORMS:
            with self.subTest(expr=expr):
                self.assertTrue(CHECKER.checks_out_pr_head(wf(expr)))

    def test_forma_sin_llaves_en_if_se_detecta(self):
        self.assertTrue(CHECKER.checks_out_pr_head({"jobs": {"j": {"if": "github['head_ref'] == 'x'"}}}))

    def test_ref_distinta_de_la_cabeza_no_se_marca(self):
        for expr in SAFE_FORMS:
            with self.subTest(expr=expr):
                self.assertFalse(CHECKER.checks_out_pr_head(wf(expr)))

    def test_paso_de_datos_acepta_sintaxis_equivalente_en_env(self):
        run = ('git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
               'test "$(git rev-parse refs/remotes/pr-head)" = "$H"')
        for expr in ("github.event.pull_request.head.sha",
                     "github['event']['pull_request']['head']['sha']"):
            with self.subTest(expr=expr):
                st = {"name": "d", "env": {"H": "${{ %s }}" % expr}, "run": run}
                self.assertTrue(CHECKER._data_only_step(st))
                self.assertFalse(CHECKER.checks_out_pr_head({"jobs": {"j": {"steps": [st]}}}))

    def test_paso_de_datos_rechaza_env_con_otra_ref(self):
        run = ('git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
               'test "$(git rev-parse refs/remotes/pr-head)" = "$H"')
        st = {"name": "d", "env": {"H": "${{ github['event']['pull_request']['base']['sha'] }}"}, "run": run}
        self.assertFalse(CHECKER._data_only_step(st))

    def test_paso_de_datos_rechaza_env_dinamico(self):
        run = ('git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
               'test "$(git rev-parse refs/remotes/pr-head)" = "$H"')
        st = {"name": "d", "env": {"H": "${{ github.event.pull_request.head[needs.x.outputs.k] }}"}, "run": run}
        self.assertFalse(CHECKER._data_only_step(st))


if __name__ == "__main__":
    unittest.main()
