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

    def _indice(self, *args, **extra):
        env = dict(os.environ, **extra)
        return subprocess.run(['bash', str(self.repo / 'scripts/propuestas-index-gen.sh'), *args], cwd=self.repo, env=env, capture_output=True, text=True)

    def _spec(self, directorio, **campos):
        directorio.mkdir(parents=True, exist_ok=True)
        frontmatter = ''.join(f'{k}: {v}\n' for k, v in campos.items())
        (directorio / 'SE-001-x.md').write_text(f'---\n{frontmatter}---\n')

    def test_indice_rechaza_docs_enlazado_en_todos_los_modos(self):
        self._spec(self.outside / 'propuestas', spec_id='SE-001', status='DRAFT')
        (self.repo / 'docs').symlink_to(self.outside, target_is_directory=True)
        for args in ((), ('--dry-run',), ('--check',)):
            self.assertEqual(self._indice(*args).returncode, 2, args)
        self.assertFalse((self.outside / 'propuestas/INDEX.md').exists())

    def test_indice_no_sigue_temporal_enlazado(self):
        self._spec(self.repo / 'docs/propuestas', spec_id='SE-001', status='DRAFT')
        victima = self.outside / 'victima'
        victima.write_text('intacto')
        (self.repo / 'docs/propuestas/INDEX.md.tmp').symlink_to(victima)
        self.assertEqual(self._indice().returncode, 0)
        self.assertEqual(victima.read_text(), 'intacto')
        indice = self.repo / 'docs/propuestas/INDEX.md'
        self.assertFalse(indice.is_symlink())
        self.assertIn('SE-001', indice.read_text())

    def test_indice_rechaza_destino_que_es_directorio_enlazado(self):
        self._spec(self.repo / 'docs/propuestas', spec_id='SE-001', status='DRAFT')
        (self.repo / 'docs/propuestas/INDEX.md').symlink_to(self.outside, target_is_directory=True)
        self.assertEqual(self._indice().returncode, 2)
        self.assertEqual(list(self.outside.iterdir()), [])

    def test_indice_respeta_overrides_umask_y_raiz_enlazada(self):
        self._spec(self.outside / 'specs', spec_id='SE-001', status='DRAFT')
        destino = self.base / 'salida.md'
        result = self._indice(PROPUESTAS_DIR_OVERRIDE=str(self.outside / 'specs'), INDEX_FILE_OVERRIDE=str(destino))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('SE-001', destino.read_text())
        self._spec(self.repo / 'docs/propuestas', spec_id='SE-002', status='DRAFT')
        enlace = self.base / 'enlace'
        enlace.symlink_to(self.repo, target_is_directory=True)
        result = subprocess.run(['bash', '-c', 'umask 022; bash "$0"', str(enlace / 'scripts/propuestas-index-gen.sh')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        indice = self.repo / 'docs/propuestas/INDEX.md'
        self.assertEqual(indice.stat().st_mode & 0o777, 0o644)
        self.assertEqual(list(indice.parent.glob('INDEX.md.*')), [])

    def test_indice_neutraliza_frontmatter(self):
        self._spec(self.repo / 'docs/propuestas', spec_id='SE-001|<b>', title='"a\t<!-- oculto --> <4KB"',
                   status='DRAFT', priority='<i>', effort='</td>', era='9|<script>')
        result = self._indice('--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        fila = next(l for l in result.stdout.splitlines() if l.startswith('| SE-001'))
        self.assertEqual(fila, '| SE-001-&lt;b> | a &lt;!-- oculto --> <4KB | &lt;i> | &lt;/td> | 9-&lt;script> | [SE-001-x.md](./SE-001-x.md) |')

    def _filas(self, nombre, **extra):
        directorio = self.repo / 'docs/propuestas'
        directorio.mkdir(parents=True, exist_ok=True)
        (directorio / nombre).write_text('---\nstatus: DRAFT\n---\n')
        result = self._indice('--dry-run', **extra)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('## DRAFT (1)', result.stdout)
        return [l for l in result.stdout.split('\n') if l.startswith('| ') and not l.startswith('| ID ')]

    def test_nombre_con_separador_y_comentario(self):
        self.assertEqual(self._filas('SE-001|<!--x-->.md'), [
            '| SE-001 | — | — | — | — | [SE-001\\|&lt;!--x--&gt;.md](./SE-001%7C%3C!--x--%3E.md) |'])

    def test_nombre_con_corchetes_y_parentesis(self):
        self.assertEqual(self._filas('SE-002](x:y)[z.md'), [
            '| SE-002 | — | — | — | — | [SE-002\\](x:y)\\[z.md](./SE-002%5D%28x:y%29%5Bz.md) |'])

    def test_nombre_con_salto_de_linea_tabulador_y_retorno(self):
        self.assertEqual(self._filas('SE-003\nSE-999\tx\r.md'), [
            '| SE-003 | — | — | — | — | [SE-003%0ASE-999%09x%0D.md](./SE-003%0ASE-999%09x%0D.md) |'])

    def test_nombre_con_acento_grave_espacio_y_porcentaje(self):
        self.assertEqual(self._filas('SE-004 `a` %0A\\.md'), [
            '| SE-004 | — | — | — | — | [SE-004 \\`a\\` %0A\\\\.md](./SE-004%20%60a%60%20%250A%5C.md) |'])

    def test_id_derivado_del_nombre_neutralizado(self):
        fila, = self._filas('[a](b)`|<i>\n\\.md')
        self.assertEqual(fila.split(' | ')[0], '| \\[a\\](b)\\`-&lt;i&gt; \\\\')

    def test_nombre_normal_conserva_su_enlace(self):
        self.assertEqual(self._filas('SE-005_año-v1.2.md'), [
            '| SE-005 | — | — | — | — | [SE-005_año-v1.2.md](./SE-005_año-v1.2.md) |'])

    def test_ruta_de_origen_neutralizada(self):
        directorio = self.base / 'a`<!--b\nc'
        self._spec(directorio, spec_id='SE-001', status='DRAFT')
        result = self._indice('--dry-run', PROPUESTAS_DIR_OVERRIDE=str(directorio))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.split('\n')[-2], f"**Source**: `{self.base}/a'<!--b c`")

    def _repo_agents_md(self):
        for f in ('scripts/agents-md-generate.sh', 'scripts/docs-identity-check.sh', '.claude/profiles/savia.md'):
            (self.repo / f).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / f, self.repo / f)
        shutil.copytree(ROOT / 'scripts/dual-cli', self.repo / 'scripts/dual-cli', ignore=shutil.ignore_patterns('__pycache__'))
        agentes = self.repo / '.opencode/agents'
        agentes.mkdir(parents=True)
        (agentes / '0-sin-nombre.md').write_text('---\ndescription: x\n---\n')
        (agentes / 'ultimo.md').write_text('---\nname: ultimo\nmodel_tier: mid\npermission_level: L1\n---\n')
        return agentes

    def _hook(self, proyecto):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=str(proyecto), SAVIA_HOOK_PROFILE='strict', SAVIA_SESSION_ACTIVE='0')
        env.pop('PROJECT_ROOT', None)
        env.pop('AGENTS_MD', None)
        env.pop('AGENTS_DIR', None)
        return subprocess.run(['bash', str(proyecto / '.claude/hooks/agents-md-auto-regenerate.sh')], input='{}', text=True, env=env, cwd=proyecto, capture_output=True)

    def _assert_agents_md_integro(self):
        texto = (self.repo / 'AGENTS.md').read_text()
        self.assertIn('| ultimo | mid | L1 |', texto)

    def test_agents_md_integro_si_se_rechaza_el_registro(self):
        self._repo_agents_md()
        (self.repo / 'output').mkdir()
        (self.repo / 'output/agent-runs').symlink_to(self.outside, target_is_directory=True)
        self._hook(self.repo)
        self._assert_agents_md_integro()
        self.assertEqual(list(self.outside.iterdir()), [])

    def test_agents_md_integro_si_el_registrador_no_arranca(self):
        self._repo_agents_md()
        (self.repo / 'scripts/agents-md-safe-log.py').unlink()
        self.assertEqual(self._hook(self.repo).returncode, 0)
        self._assert_agents_md_integro()

    def test_agents_md_integro_si_nadie_lee_los_avisos(self):
        self._repo_agents_md()
        lectura, escritura = os.pipe()
        os.close(lectura)
        env = dict(os.environ, PROJECT_ROOT=str(self.repo), SAVIA_SESSION_ACTIVE='0')
        env.pop('AGENTS_DIR', None)
        env.pop('AGENTS_MD', None)
        try:
            subprocess.run(['bash', str(self.repo / 'scripts/agents-md-generate.sh'), '--apply'], env=env,
                           stdout=subprocess.DEVNULL, stderr=escritura, timeout=30)
        finally:
            os.close(escritura)
        self._assert_agents_md_integro()

    def test_id_derivado_del_nombre_no_crea_autoenlaces(self):
        casos = {
            'www.evil.com.md': 'www\u2060.evil.com',
            'WWW.evil.com.md': 'WWW\u2060.evil.com',
            'a@evil.com.md': 'a\u2060@evil.com',
            'mailto:a.md': 'mailto\u2060:a',
            'xmpp:a.md': 'xmpp\u2060:a',
        }
        for i, (nombre, esperado) in enumerate(casos.items()):
            directorio = self.base / f'auto{i}'
            directorio.mkdir()
            (directorio / nombre).write_text('---\nstatus: DRAFT\n---\n')
            result = self._indice('--dry-run', PROPUESTAS_DIR_OVERRIDE=str(directorio))
            self.assertEqual(result.returncode, 0, result.stderr)
            fila = next(l for l in result.stdout.split('\n') if l.endswith(') |'))
            self.assertEqual(fila.split(' | ')[0], f'| {esperado}', nombre)

    def test_raiz_abierta_por_enlace_registra(self):
        self._repo_agents_md()
        enlace = self.base / 'enlace'
        enlace.symlink_to(self.repo, target_is_directory=True)
        self._hook(enlace)
        self._assert_agents_md_integro()
        log = self.repo / 'output/agent-runs/agents-md-regen.log'
        self.assertIn('no name field', log.read_text())

    def test_frontmatter_de_agentes_validado(self):
        agentes = self._repo_agents_md()
        (agentes / 'malo.md').write_text('---\nname: malo | <!-- x -->\n---\n')
        (agentes / 'sucio.md').write_text('---\nname: sucio\nmodel_tier: mid | L4\npermission_level: <b>\ntools:\n  - Read\n  - "<!-- Bash -->|x"\n---\n')
        env = dict(os.environ, PROJECT_ROOT=str(self.repo), SAVIA_SESSION_ACTIVE='0')
        env.pop('AGENTS_DIR', None)
        result = subprocess.run(['bash', str(self.repo / 'scripts/agents-md-generate.sh')], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('malo', result.stdout)
        self.assertIn('| sucio | invalid | invalid | invalid |  |', result.stdout)
        self.assertIn('| ultimo | mid | L1 |', result.stdout)

    def _generar(self, *args, **extra):
        env = dict(os.environ, PROJECT_ROOT=str(self.repo), SAVIA_SESSION_ACTIVE='0', **extra)
        env.pop('AGENTS_DIR', None)
        env.pop('AGENTS_MD', None)
        return subprocess.run(['bash', str(self.repo / 'scripts/agents-md-generate.sh'), *args], env=env, capture_output=True, text=True)

    def test_agents_md_rechaza_destino_que_es_directorio_enlazado(self):
        self._repo_agents_md()
        (self.repo / 'AGENTS.md').symlink_to(self.outside, target_is_directory=True)
        for args, extra in ((('--apply',), {}), (('--apply',), {'SENTINEL_MODE': '1'}), (('--check',), {})):
            result = self._generar(*args, **extra)
            self.assertEqual(result.returncode, 2, (args, extra, result.stderr))
            self.assertIn('is a directory', result.stderr)
        self._hook(self.repo)
        self.assertEqual(list(self.outside.iterdir()), [])
        log = self.repo / 'output/agent-runs/agents-md-regen.log'
        self.assertIn('is a directory', log.read_text())

    def test_agents_md_sentinel_no_crea_el_destino_de_un_enlace_colgante(self):
        self._repo_agents_md()
        shutil.copy(ROOT / 'scripts/sentinel-regen.sh', self.repo / 'scripts/sentinel-regen.sh')
        destino = self.outside / 'no-existe'
        (self.repo / 'AGENTS.md').symlink_to(destino)
        result = self._generar('--apply', SENTINEL_MODE='1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(destino.exists())
        self.assertFalse((self.repo / 'AGENTS.md').is_symlink())
        self._assert_agents_md_integro()

    def test_descripcion_de_agentes_neutralizada(self):
        agentes = self._repo_agents_md()
        (agentes / 'html.md').write_text('---\nname: html\ndescription: "<!-- oculto --> <img src=x> a|b c\\|d <4KB"\n---\n')
        (agentes / 'largo.md').write_text('---\nname: largo\ndescription: >\n  ' + 'x' * 115 + ' <b> fin\n---\n')
        result = self._generar()
        self.assertEqual(result.returncode, 0, result.stderr)
        filas = {l.split('|')[1].strip(): l for l in result.stdout.splitlines() if l.startswith('| ')}
        self.assertEqual(filas['html'], '| html | — | — | — | &lt;!-- oculto --> &lt;img src=x> a\\|b c\\\\\\|d <4KB |')
        self.assertEqual(filas['largo'], '| largo | — | — | — | ' + 'x' * 115 + ' <... |')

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

    def _registrar(self, entrada):
        logger = ['python3', str(self.repo / 'scripts/agents-md-safe-log.py'), str(self.repo)]
        result = subprocess.run(logger, input=entrada, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return (self.repo / 'output/agent-runs/agents-md-regen.log').read_bytes()

    def test_log_quita_controles_c0_y_c1(self):
        c0 = bytes(b for b in range(32) if b not in (9, 10))
        c1 = ''.join(map(chr, range(0x80, 0xA0))).encode()
        self.assertEqual(self._registrar(b'a' + c0 + c1 + b'\t\nz'), b'a\t\nz')

    def test_log_conserva_utf8(self):
        # La primera línea parte una ñ entre dos bloques de lectura de 64 KiB.
        texto = ('a' * 65535 + 'ñ\nRegeneración: añadidas 3 filas — Ñandú, pingüino, €, 🦉\tfin\n').encode()
        self.assertEqual(self._registrar(texto), texto)

    def test_log_con_bytes_que_no_son_utf8(self):
        # Latin-1 (e9, f1) y secuencia cortada se conservan; los C1 sueltos de 8 bits (9b, 9d, 85) no.
        entrada = b'caf\xe9 a\xf1o \xff\xfe \x9b31mrojo \x9d0;t \x85 \xc2\x1b\x9b fin \xc3'
        self.assertEqual(self._registrar(entrada), b'caf\xe9 a\xf1o \xff\xfe 31mrojo 0;t  \xc2 fin \xc3')

if __name__ == '__main__':
    unittest.main()
