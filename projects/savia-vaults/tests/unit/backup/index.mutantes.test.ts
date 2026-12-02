// Auditoría de mutación de la PR #1683 (2026-11-29): BackupManager sin shell.
// Cada test mata al menos un mutante de docs/evidence/mutacion/20261129-pr1683-ts.md:
// volver a execSync con plantilla, shell:true con el array, quitar el «--» de tar,
// credencial en argv, URL sin encodeURIComponent, cabecera sin 0600 o sin borrar.
// Las órdenes inyectadas usan rutas relativas y el test fija cwd en su directorio temporal.
import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { execFileSync } from 'node:child_process';
import { BackupManager } from '../../../src/backup/index.js';

const SAVED = ['PATH', 'TMPDIR', 'NEXTCLOUD_URL', 'NEXTCLOUD_USER', 'NEXTCLOUD_PASS', 'SAVIA_BACKUP_NEXTCLOUD_DIR', 'FAKE_CURL_LOG'];

describe('BackupManager — mutantes de #1683', () => {
  let root: string;
  let prevCwd: string;
  let env: Record<string, string | undefined>;

  beforeEach(() => {
    env = Object.fromEntries(SAVED.map((k) => [k, process.env[k]]));
    for (const k of SAVED.slice(2)) delete process.env[k];
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'bk-mut-'));
    prevCwd = process.cwd();
    process.chdir(root);
  });

  afterEach(() => {
    process.chdir(prevCwd);
    for (const [k, v] of Object.entries(env)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
    fs.rmSync(root, { recursive: true, force: true });
  });

  const sentinel = () => path.join(root, 'centinela');
  const bm = () => new BackupManager(path.join(root, 'bk'));

  function makeVault(name: string): string {
    const v = path.join(root, 'v', name);
    fs.mkdirSync(v, { recursive: true });
    fs.writeFileSync(path.join(v, 'nota.md'), 'hola\n');
    return v;
  }

  function members(tarFile: string): string[] {
    return execFileSync('tar', ['-tzf', tarFile], { encoding: 'utf8' }).split('\n').filter(Boolean);
  }

  it.each(['x$(touch centinela)', 'x; touch centinela'])(
    'create: nombre de cúpula «%s» no ejecuta órdenes y archiva la carpeta',
    (name) => {
      const e = bm().create(makeVault(name), 'a');
      expect(fs.existsSync(sentinel())).toBe(false);
      expect(members(e.file)).toContain(`${name}/nota.md`);
    },
  );

  it('create: un nombre de cúpula que empieza por «--» es un nombre, no una opción de tar', () => {
    const name = '--checkpoint-action=exec=touch centinela';
    const e = bm().create(makeVault(name), 'c');
    expect(fs.existsSync(sentinel())).toBe(false);
    expect(members(e.file)).toContain(`${name}/nota.md`);
  });

  it.each(['out$(touch centinela)', 'out; touch centinela'])(
    'restore: destino «%s» no ejecuta órdenes y restaura el contenido',
    (targetName) => {
      const m = bm();
      const e = m.create(makeVault('dome'), 'd');
      const target = path.join(root, targetName);
      m.restore(e.id, target);
      expect(fs.existsSync(sentinel())).toBe(false);
      expect(fs.readFileSync(path.join(target, 'dome', 'nota.md'), 'utf8')).toBe('hola\n');
    },
  );

  describe('subida WebDAV con curl falso', () => {
    let log: string;
    let tmp: string;

    beforeEach(() => {
      const bin = path.join(root, 'bin');
      fs.mkdirSync(bin);
      log = path.join(root, 'curl');
      tmp = path.join(root, 'tmp');
      fs.mkdirSync(tmp);
      // curl falso: apunta cada argumento, y el modo y contenido del fichero de cabecera (@/ruta).
      fs.writeFileSync(
        path.join(bin, 'curl'),
        [
          '#!/bin/sh',
          'for a in "$@"; do printf "%s\\n" "$a" >> "$FAKE_CURL_LOG.args"; done',
          'for a in "$@"; do case "$a" in @/*) h="${a#@}"; stat -c %a "$h" > "$FAKE_CURL_LOG.mode"; cat "$h" > "$FAKE_CURL_LOG.hdr";; esac; done',
          'cat > /dev/null',
          'exit 0',
          '',
        ].join('\n'),
        { mode: 0o755 },
      );
      process.env.PATH = `${bin}:${env.PATH ?? ''}`;
      process.env.FAKE_CURL_LOG = log;
      process.env.TMPDIR = tmp;
      process.env.NEXTCLOUD_URL = 'https://nc.example';
    });

    function upload(user: string, pass: string): string[] {
      process.env.NEXTCLOUD_USER = user;
      process.env.NEXTCLOUD_PASS = pass;
      bm().create(makeVault('dome'), 'w');
      return fs.existsSync(`${log}.args`) ? fs.readFileSync(`${log}.args`, 'utf8').split('\n') : [];
    }

    it('usuario y contraseña con $(…) y «;» no ejecutan órdenes; curl sí se llama', () => {
      const args = upload('u$(touch centinela)', 'p; touch centinela');
      expect(fs.existsSync(sentinel())).toBe(false);
      expect(args).toContain('PUT');
    });

    it('la credencial no viaja en argv: ni la contraseña ni su base64', () => {
      const pass = 'S3cr3t-pass';
      const args = upload('ana', pass).join('\n');
      const b64 = Buffer.from(`ana:${pass}`).toString('base64');
      expect(args).toContain('PUT');
      expect(args).not.toContain(pass);
      expect(args).not.toContain(b64);
      expect(fs.readFileSync(`${log}.hdr`, 'utf8')).toBe(`Authorization: Basic ${b64}\n`);
    });

    it('el fichero de cabecera es 0600 durante la llamada y se borra después', () => {
      upload('ana', 'x');
      expect(fs.readFileSync(`${log}.mode`, 'utf8').trim()).toBe('600');
      expect(fs.readdirSync(tmp).filter((f) => f.startsWith('savia-bk-'))).toEqual([]);
    });

    it('el usuario va codificado en la URL (no puede cambiar la ruta WebDAV)', () => {
      const args = upload('a/../b?x', 'x');
      const url = args.find((a) => a.startsWith('https://nc.example/')) ?? '';
      expect(url).toMatch(/^https:\/\/nc\.example\/remote\.php\/dav\/files\/a%2F\.\.%2Fb%3Fx\/SaviaVaults\/w-[^/]+\.tar\.gz$/);
    });
  });
});
