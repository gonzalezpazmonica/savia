import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

class SeguridadRegeneradores(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = pathlib.Path(self.tmp.name)
        self.repo = self.base / 'repo'
        self.repo.mkdir()
        (self.repo / 'scripts').mkdir()
        (self.repo / '.claude/hooks').mkdir(parents=True)
        for f in ('scripts/savia-env.sh', 'scripts/propuestas-index-gen.sh', 'scripts/agents-md-safe-log.py', '.claude/hooks/agents-md-auto-regenerate.sh'):
            shutil.copy(ROOT / f, self.repo / f)
        subprocess.run(['git', 'init', '-q', str(self.repo)], check=True)
        self.outside = self.base / 'outside'
        self.outside.mkdir()

    def test_log_rechaza_directorio_enlazado(self):
        (self.repo / 'output').mkdir()
        (self.repo / 'output/agent-runs').symlink_to(self.outside, target_is_directory=True)
        (self.repo / '.opencode/agents').mkdir(parents=True)
        (self.repo / '.opencode/agents/test.md').write_text('cambio')
        env = dict(os.environ, CLAUDE_PROJECT_DIR=str(self.repo), SAVIA_HOOK_PROFILE='strict')
        subprocess.run(['bash', str(self.repo / '.claude/hooks/agents-md-auto-regenerate.sh')], input='{}', text=True, env=env, cwd=self.repo, capture_output=True)
        self.assertFalse((self.outside / 'agents-md-regen.log').exists())

    def test_indice_rechaza_directorio_enlazado(self):
        (self.repo / 'docs').mkdir()
        (self.repo / 'docs/propuestas').symlink_to(self.outside, target_is_directory=True)
        result = subprocess.run(['bash', str(self.repo / 'scripts/propuestas-index-gen.sh')], cwd=self.repo, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.outside / 'INDEX.md').exists())

    def test_log_normal_y_archivo_enlazado(self):
        (self.repo / 'output/agent-runs').mkdir(parents=True)
        logger = ['python3', str(self.repo / 'scripts/agents-md-safe-log.py'), str(self.repo)]
        result = subprocess.run(logger, input='registro', text=True, capture_output=True)
        self.assertEqual(result.returncode, 0)
        log = self.repo / 'output/agent-runs/agents-md-regen.log'
        self.assertEqual(log.read_text(), 'registro')
        log.unlink()
        target = self.outside / 'log'
        target.write_text('intacto')
        log.symlink_to(target)
        result = subprocess.run(logger, input='ataque', text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(target.read_text(), 'intacto')

if __name__ == '__main__':
    unittest.main()
