// SE-528 S4, AC-4.1 (con AC-4.2 y AC-4.3 en navegador real): con sesión por
// cookie, ni la sesión ni el token son accesibles para scripts de la página ni
// quedan en el almacenamiento del navegador.
//
// Hermético: levanta el puente y la web reales en un HOME temporal y puertos
// libres. No usa el puente de la máquina y no se salta: si no arranca, falla.
import { test, expect, type Page } from '@playwright/test'
import { spawn, type ChildProcess } from 'child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'fs'
import { request } from 'https'
import { createServer } from 'net'
import { tmpdir } from 'os'
import { delimiter, join, resolve } from 'path'
import { randomBytes } from 'crypto'

const MASTER = randomBytes(32).toString('hex')
const USER = 'e2e-user'
const procs: ChildProcess[] = []
let home = ''
let webUrl = ''
let bridgeUrl = ''

function freePort(): Promise<number> {
  return new Promise((done, fail) => {
    const s = createServer()
    s.once('error', fail)
    s.listen(0, '127.0.0.1', () => {
      const { port } = s.address() as { port: number }
      s.close(() => done(port))
    })
  })
}

/** Solo se fía del certificado que el puente genera en el HOME temporal; hasta que existe, no hay respuesta. */
function answers(url: string): Promise<boolean> {
  const cert = join(home, '.savia/bridge/cert.pem')
  if (!existsSync(cert)) return Promise.resolve(false)
  return new Promise(done => {
    const req = request(url, { ca: readFileSync(cert), timeout: 1000 }, res => {
      res.resume()
      done(res.statusCode === 200)
    })
    req.on('timeout', () => req.destroy())
    req.on('error', () => done(false))
    req.end()
  })
}

/** Arranca un proceso y espera a que `url` responda 200; si muere, da su salida. */
async function start(cmd: string, args: string[], cwd: string, url: string) {
  let output = ''
  const child = spawn(cmd, args, {
    cwd,
    env: { ...process.env, HOME: home, PATH: `${join(home, 'bin')}${delimiter}${process.env.PATH}` },
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  procs.push(child)
  child.stdout?.on('data', d => { output += d })
  child.stderr?.on('data', d => { output += d })
  for (let i = 0; i < 100 && child.exitCode === null; i++) {
    if (await answers(url)) return
    await new Promise(r => setTimeout(r, 200))
  }
  throw new Error(`${cmd} no respondió en ${url}:\n${output.slice(-2000)}`)
}

test.beforeAll(async () => {
  const webDir = resolve(test.info().config.rootDir, '..')
  const bridge = resolve(webDir, '../../scripts/savia-bridge.py')
  home = mkdtempSync(join(tmpdir(), 'se528-e2e-'))

  // Perfil de ejemplo para que el login no pase por el registro de equipo.
  const profile = join(home, 'savia/.claude/profiles/users', USER)
  mkdirSync(profile, { recursive: true })
  writeFileSync(join(profile, 'identity.md'), '---\nname: Persona de prueba\nrole: user\n---\n')
  // El puente exige que exista un CLI al arrancar; aquí no se llama.
  mkdirSync(join(home, 'bin'))
  writeFileSync(join(home, 'bin/claude'), '#!/bin/sh\nexit 0\n')
  chmodSync(join(home, 'bin/claude'), 0o755)

  const [bridgePort, webPort] = [await freePort(), await freePort()]
  bridgeUrl = `https://localhost:${bridgePort}`
  webUrl = `https://localhost:${webPort}`

  // El puente genera el certificado en el HOME temporal; vite lo reutiliza.
  await start('python3', [bridge, '--host', '127.0.0.1', '--port', String(bridgePort),
    '--auth-token', MASTER, '--no-install-server', '--allowed-origin', webUrl],
  home, `https://127.0.0.1:${bridgePort}/health`)
  await start(process.execPath, [join(webDir, 'node_modules/vite/bin/vite.js'),
    '--host', '127.0.0.1', '--port', String(webPort), '--strictPort'],
  webDir, `https://127.0.0.1:${webPort}/`)
})

test.afterAll(() => {
  for (const p of procs) p.kill()
  if (home) rmSync(home, { recursive: true, force: true })
})

/** Entra por el formulario y devuelve el token de usuario que emite el puente. */
async function signIn(page: Page): Promise<string> {
  await page.goto(webUrl)
  await page.locator('input[placeholder*="localhost"]').fill(bridgeUrl)
  await page.locator('input[placeholder="@your-handle"]').fill(`@${USER}`)
  await page.locator('input[placeholder^="Bearer"]').fill(MASTER)
  const register = page.waitForResponse(r => r.url().endsWith('/auth/register') && r.request().method() === 'POST')
  const login = page.waitForResponse(r => r.url().endsWith('/auth/login') && r.request().method() === 'POST')
  await page.locator('.btn-connect').click()
  const userToken: string = (await (await register).json()).user_token
  expect((await (await login).json()).session).toBe('cookie')
  await expect(page.locator('.layout')).toBeVisible()
  return userToken
}

/** Todo lo que un script de la página puede leer: DOM, cookies y almacenamientos. */
function readableByScripts(page: Page): Promise<string> {
  return page.evaluate(async () => {
    const dump: unknown[] = [
      location.href, document.cookie, { ...localStorage }, { ...sessionStorage },
      [...document.querySelectorAll('input')].map(i => i.value), document.documentElement.outerHTML,
    ]
    for (const { name } of await indexedDB.databases()) dump.push(`indexedDB:${name}`)
    for (const name of await caches.keys()) dump.push(`cache:${name}`)
    return JSON.stringify(dump)
  })
}

test('AC-4.1: ni la sesión ni el token son accesibles para la página, tampoco tras recargar', async ({ page }) => {
  const userToken = await signIn(page)
  expect(userToken).toBeTruthy()

  // La sesión existe (si no, lo demás sería vacuo) y es opaca y protegida.
  const sessions = (await page.context().cookies()).filter(c => c.httpOnly)
  expect(sessions).toHaveLength(1)
  const [session] = sessions
  expect(session).toMatchObject({ secure: true, sameSite: 'Strict' })
  const secrets = [MASTER, userToken, session.value]
  expect([MASTER, userToken]).not.toContain(session.value)

  const assertHidden = async () => {
    const seen = await readableByScripts(page)
    expect(seen).toContain('savia_connection') // el volcado sí lee lo que la web guarda
    for (const secret of secrets) expect(seen).not.toContain(secret)
    expect(seen).not.toContain(session.name)
  }
  await assertHidden()

  // AC-4.2: tras recargar se conserva el acceso con solo la cookie.
  const probe = page.waitForResponse(r => r.url().endsWith('/auth/session'))
  await page.reload()
  expect((await probe).status()).toBe(200)
  await expect(page.locator('.layout')).toBeVisible()
  await assertHidden()
})

test('AC-4.3: con la cookie borrada, el puente responde 401 y vuelve el formulario', async ({ page }) => {
  await signIn(page)
  await page.context().clearCookies({ name: /sid/ })
  const probe = page.waitForResponse(r => r.url().endsWith('/auth/session'))
  await page.reload()
  expect((await probe).status()).toBe(401)
  await expect(page.locator('.login-overlay')).toBeVisible()
  await expect(page.locator('.layout')).toHaveCount(0)
})
