"""Pruebas cruzadas para la lista blanca de pasos de datos de workflow-hmac-check."""
import importlib.util
from pathlib import Path
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "workflow-hmac-check.py"
SPEC = importlib.util.spec_from_file_location("workflow_hmac_check_codex_target", SCRIPT)
CHECKER = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(CHECKER)


SHA_ENV = "${{ github.event.pull_request.head.sha }}"
NUMBER_ENV = "${{ github.event.pull_request.number }}"


def data_step(run, *, number_key="PR_NUMBER", sha_key="H", extra=None):
    env = {sha_key: SHA_ENV}
    if "${" + number_key + "}" in run:
        env[number_key] = NUMBER_ENV
    step = {"name": "Traer SHA de PR", "env": env, "run": run}
    if extra:
        step.update(extra)
    return step


class DataOnlyStepTests(unittest.TestCase):
    def test_accepts_literal_number_without_git_c(self):
        step = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertTrue(CHECKER._data_only_step(step))

    def test_accepts_literal_number_with_git_c(self):
        step = data_step(
            'git -C repo fetch --no-tags origin '
            '"+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git -C repo rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertTrue(CHECKER._data_only_step(step))

    def test_accepts_variable_number_without_git_c(self):
        step = data_step(
            'git fetch origin '
            '"+refs/pull/${PR_NUMBER}/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertTrue(CHECKER._data_only_step(step))

    def test_accepts_variable_number_with_git_c(self):
        step = data_step(
            'git -C repo fetch --no-tags origin '
            '"+refs/pull/${PR_NUMBER}/head:refs/remotes/pr-head" && '
            'test "$(git -C repo rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertTrue(CHECKER._data_only_step(step))

    def test_rejects_each_unapproved_step_key(self):
        valid = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        extras = {
            "with": {"persist-credentials": True},
            "uses": "actions/checkout@v4",
            "shell": "bash",
            "working-directory": "repo",
            "if": "${{ always() }}",
        }
        for key, value in extras.items():
            with self.subTest(key=key):
                step = {**valid, key: value}
                self.assertFalse(CHECKER._data_only_step(step))

    def test_rejects_second_commands_and_extra_command_substitution(self):
        valid_run = (
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        suffixes = (
            "; echo extra",
            " && echo extra",
            " || echo extra",
            "\necho extra",
            ' && test "$(id)" = x',
        )
        for suffix in suffixes:
            with self.subTest(suffix=suffix):
                self.assertFalse(CHECKER._data_only_step(data_step(valid_run + suffix)))

    def test_rejects_other_refspecs_and_remotes(self):
        accepted = (
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        rejected = (
            accepted.replace("refs/pull/42/head", "refs/heads/main"),
            accepted.replace("refs/pull/42/head", "refs/pull/42/merge"),
            accepted.replace("fetch origin", "fetch upstream"),
        )
        for run in rejected:
            with self.subTest(run=run):
                self.assertFalse(CHECKER._data_only_step(data_step(run)))

    def test_rejects_unbalanced_quotes_and_unicode_whitespace(self):
        valid = (
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertFalse(CHECKER._data_only_step(data_step(valid.replace('"+', '+', 1))))
        self.assertFalse(CHECKER._data_only_step(data_step(valid.replace("git fetch", "git\u00a0fetch", 1))))

    def test_rejects_uppercase_git(self):
        valid = (
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertFalse(CHECKER._data_only_step(data_step(valid.replace("git", "GIT", 1))))

    def test_rejects_env_overrides_for_path_and_git_configuration(self):
        valid = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        for key, value in (("PATH", "/tmp/bin"), ("GIT_CONFIG_COUNT", "1")):
            with self.subTest(key=key):
                step = {**valid, "env": {**valid["env"], key: value}}
                self.assertFalse(CHECKER._data_only_step(step))

    def test_fetch_and_rev_parse_must_use_same_repo_path(self):
        # La versión original de Codex documentaba el hueco; la orquestadora decidió la inversión el 2026-12-03.
        run = (
            'git -C fetched-repo fetch origin '
            '"+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git -C checked-repo rev-parse refs/remotes/pr-head)" = "$H"'
        )
        self.assertFalse(CHECKER._data_only_step(data_step(run)))

    def test_only_validated_data_step_suppresses_head_reference(self):
        valid = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
            'test "$(git rev-parse refs/remotes/pr-head)" = "$H"'
        )
        document = {"jobs": {"audit": {"steps": [valid]}}}
        self.assertFalse(CHECKER.checks_out_pr_head(document))

        invalid = {**valid, "shell": "bash"}
        document["jobs"]["audit"]["steps"] = [invalid]
        self.assertTrue(CHECKER.checks_out_pr_head(document))

    def test_rejects_later_step_that_consumes_downloaded_ref(self):
        # Codex r2 P1: tras el paso de datos, un paso posterior no puede ejecutar la cabeza de la PR
        # sin nombrar el contexto github (git checkout/switch/archive/merge sobre la ref descargada).
        valid = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr/head" && '
            'test "$(git rev-parse refs/remotes/pr/head)" = "$H"'
        )
        later = (
            "git checkout refs/remotes/pr/head",
            "git checkout FETCH_HEAD",
            "git switch --detach refs/remotes/pr/head",
            "git -C base checkout refs/remotes/pr/head && bash scripts/x.sh",
            "git archive refs/remotes/pr/head | tar -x",
        )
        for run in later:
            with self.subTest(run=run):
                document = {"jobs": {"audit": {"steps": [valid, {"run": run}]}}}
                self.assertTrue(CHECKER.checks_out_pr_head(document))

    def test_rejects_ref_consumed_through_env_in_unapproved_step(self):
        valid = data_step(
            'git fetch origin "+refs/pull/42/head:refs/remotes/pr/head" && '
            'test "$(git rev-parse refs/remotes/pr/head)" = "$H"'
        )
        step = {"env": {"CONTROL_EPOCH_HEAD": "refs/remotes/pr/head"},
                "run": "git checkout \"$CONTROL_EPOCH_HEAD\""}
        document = {"jobs": {"audit": {"steps": [valid, step]}}}
        self.assertTrue(CHECKER.checks_out_pr_head(document))


if __name__ == "__main__":
    unittest.main()
