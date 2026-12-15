import importlib.util
import json
from pathlib import Path
from unittest import TestCase, mock
from tempfile import TemporaryDirectory

spec = importlib.util.spec_from_file_location('teams_check', Path(__file__).resolve().parents[2] / 'scripts/teams-check.py')
teams = importlib.util.module_from_spec(spec)
spec.loader.exec_module(teams)


class StaleResultTest(TestCase):
    def test_unremovable_result_fails_before_dispatch(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = root / 'status' / 'a-teams-result.json'
            result.parent.mkdir()
            result.write_text('{"old": true}')
            with mock.patch.object(teams, 'COMMANDS_DIR', root / 'commands'), mock.patch.object(teams, 'DAEMON_STATUS_DIR', result.parent), mock.patch.object(Path, 'unlink', side_effect=PermissionError('denied')), mock.patch.object(teams.time, 'sleep'):
                got = teams.read_teams_via_daemon('a')
            self.assertEqual(got.get('error'), 'stale_result_cleanup_failed')
            self.assertFalse((root / 'commands' / 'a-cmd.json').exists())

    def test_new_result_is_returned(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            status = root / 'status'
            status.mkdir()
            result = status / 'a-teams-result.json'
            result.write_text('{"old": true}')
            def respond(_):
                result.write_text(json.dumps({'new': True}))
            with mock.patch.object(teams, 'COMMANDS_DIR', root / 'commands'), mock.patch.object(teams, 'DAEMON_STATUS_DIR', status), mock.patch.object(teams.time, 'sleep', side_effect=respond):
                got = teams.read_teams_via_daemon('a')
            self.assertEqual(got, {'new': True, 'account': 'a'})
