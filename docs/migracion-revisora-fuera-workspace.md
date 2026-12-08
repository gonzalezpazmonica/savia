# Dónde se configura ahora la revisora de los trabajos autónomos

> Para: cualquier persona que use Savia con modos autónomos (sprint nocturno,
> mejora de código, investigación). Afecta a quien tuviera la revisora puesta
> en `.claude/rules/pm-config.local.md`.

## Qué ha cambiado

Savia necesita saber quién revisa lo que hacen sus agentes cuando trabajan
solos. Hasta ahora lo leía, entre otros sitios, de
`.claude/rules/pm-config.local.md`, un fichero dentro de la carpeta del
proyecto. Esa carpeta la puede escribir cualquier agente que trabaje en ella,
así que un agente podía ponerse a sí mismo como revisor.

Desde este cambio, la revisora solo se lee de dos sitios que están fuera de la
carpeta del proyecto:

1. La variable de entorno `SAVIA_AUTONOMOUS_REVIEWER`, si la defines tú en tu
   sesión.
2. El fichero `~/.savia/preferences.yaml`, en tu carpeta personal.

Lo que haya en `pm-config.local.md` se ignora, y Savia avisa con un mensaje
que empieza por `savia-env: revisora:`. Tampoco cuenta ya el correo de la
configuración de git del propio repositorio.

Si no configuras nada, Savia responde `@local-user`, que significa «no hay
revisora». El control previo a las decisiones autónomas
(`scripts/pre-tribunal-gates.sh`, puerta G2) lo trata así y se detiene.

## Lo que este cambio no impide

Los agentes trabajan con tu mismo usuario del sistema. Pueden escribir en tu
carpeta personal igual que tú, también en `~/.savia/preferences.yaml`, y las
comprobaciones de Savia (que el fichero sea tuyo, que no sea un enlace, que
nadie más pueda escribirlo) las pasa igual un fichero que haya escrito un
agente. Tampoco lo impide `savia-setup.sh autonomy --answers`, que acepta un
fichero de respuestas preparado por cualquiera.

La variable `SAVIA_AUTONOMOUS_REVIEWER` no autentica a nadie: un agente puede
ponerla delante de una orden. Por eso la puerta G2 de `pre-tribunal-gates.sh`
la ignora y solo lee el handle de `~/.savia/preferences.yaml`. La variable
sigue valiendo para que tú fijes la revisora en tu sesión en el resto de
usos, no como prueba de que la eligió una persona.

Si tu carpeta personal la puede escribir el grupo u otras personas, alguien
podría sustituir `~/.savia` entera. Savia no lo comprueba; deja tu carpeta
personal sin escritura para grupo y otros (lo normal es 750 o 700).

## La autoridad es el permiso de GitHub

Como el agente puede escribir ese fichero, el fichero no concede nada por sí
solo. La puerta G2 trata el handle como una propuesta y la valida contra
GitHub (`scripts/lib/g2_github_reviewer.py`). Lo acepta solo si se cumple todo:

1. `gh api repos/<owner>/<repo>/collaborators/<handle>/permission` devuelve
   `write`, `maintain` o `admin`. Owner y repo salen del remoto `origin`.
2. No es una cuenta bot: `type` distinto de `Bot` y sin sufijo `[bot]`.
3. No es la identidad del agente (ver abajo), salvo la operadora única.
4. El handle no está vacío y solo tiene caracteres de `[A-Za-z0-9-]`, sin
   guion inicial. Cualquier otra cosa se rechaza antes de llamar a nada, y
   `gh` se lanza con argumentos, sin shell.

Falla cerrado y el mensaje dice qué falta: sin red, sin `gh` instalado, sin
sesión de `gh` (`gh auth login`), 404 (no es colaboradora), un permiso
distinto (`read`, `triage`, `none`), sin remoto `origin` de GitHub, o una
respuesta que no se entiende. No hay caché: cada decisión pregunta a GitHub.
Sin red, G2 no deja pasar.

### La identidad del agente

El repositorio no tenía una identidad propia del agente: firma con el
`user.name` y `user.email` de git de la copia de trabajo y empuja con la
sesión de `gh` de la máquina. Para poder rechazarla, G2 la reúne de tres sitios:

- `SAVIA_AGENT_IDENTITY`: handles de GitHub del agente, separados por comas
  (por ejemplo `SAVIA_AGENT_IDENTITY="agente-savia"`). Úsala si el agente
  empuja con una cuenta aparte. Un handle declarado ahí se rechaza siempre.
- La cuenta con la que `gh` está autenticado (`gh api user`), que es la que
  empuja.
- El login de un correo noreply de git (`<id>+<login>` en el dominio noreply de GitHub).

### La operadora única

Regla 8 y autonomous-safety permiten que la operadora única sea a la vez
autora y revisora. Si el handle coincide con la cuenta que empuja o con el
correo noreply de git, G2 lo acepta solo cuando es la única persona (cuenta de
tipo `User`) con permiso de escritura en el repositorio (`gh api
repos/<owner>/<repo>/collaborators`). Si hay más personas con escritura, esa
cuenta se trata como la del agente y se rechaza. Si declaras tu propio handle en
`SAVIA_AGENT_IDENTITY`, también se rechaza: esa variable es para una cuenta del
agente distinta de la tuya.

## Qué impide y qué no

Se ha retirado el guard Bash que bloqueaba las escrituras de ese fichero
(`validate-bash-global.sh`, su port TS y `scripts/lib/prefs_write_guard.py`).
Cada vía de escritura que se cerraba (la herramienta write de OpenCode, la
expansión de llaves en Bash, intérpretes) abría otra: con el mismo usuario del
sistema es una carrera de expresiones regulares que no se gana. Se quedan las
reglas deny de `Edit`, `Write` y `MultiEdit` sobre `~/.savia/preferences.yaml` y
sobre `//**/.savia/preferences.yaml` en `.claude/settings.json` (la forma `**/`
no casa en worktrees fuera del proyecto): son baratas y no estorban.
`savia-setup.sh autonomy` y `savia-preferences.sh` vuelven a funcionar desde un
agente, sin que eso conceda ninguna autoridad.

Límites que quedan:

- Quien escribe el fichero solo consigue proponer un handle que ya tenga
  permiso de escritura en GitHub y no sea el agente. Un agente no se puede
  nombrar a sí mismo.
- Criterio de G2: no acepta del entorno nada que cambie qué se ejecuta o qué se
  cree. `python3`, `gh` y `git` se resuelven solo en `/usr/bin` y
  `/usr/local/bin`, por ruta fija: sin `PATH`, sin variables y sin modo de prueba
  en el código (r3 tenía uno, activable con `G2_TEST_DIR`; se retiró porque el
  agente lo activaba con dos órdenes y G2 pasaba sin consultar a GitHub). Las
  variables `G2_*` ya no existen: si alguien las fija, G2 bloquea y lo dice (r4). Los tests
  copian la puerta y el validador y reescriben en su copia esas rutas fijas
  (`g2_make_gate` en `tests/fixtures/fake-gh.bash`). El nonce de cada ejecución
  prueba que el validador se ejecutó; no es un secreto (sin `/usr/bin/od` sale
  de `$RANDOM`).
- Entorno de git y gh (r4): ambos corren con un entorno construido desde cero
  (`PATH=/usr/bin:/bin`, el HOME real de la cuenta, `LANG`/`LC_ALL`; git además
  con `GIT_CONFIG_NOSYSTEM=1` y `GIT_CONFIG_GLOBAL=/dev/null`). El remoto `origin`
  se lee a pelo (`git config --local`) y debe coincidir con el repositorio ancla
  (`ANCHOR_REPOS` en `g2_github_reviewer.py`, versionado). Si el llamante fija
  `G2_*`, una `GIT_*` con efecto (`GIT_DIR`, `GIT_CONFIG_*`...), `GH_TOKEN`,
  `GITHUB_TOKEN`, `GH_HOST` o un `GH_CONFIG_DIR` que no es el estándar, o si su
  configuración global de git reescribe `origin` (`insteadOf`), G2 bloquea con
  el mensaje «entorno manipulado». Consecuencia: un `GH_TOKEN` en el entorno de
  CI bloquea G2; G2 usa la sesión de `gh auth login` de la cuenta. Un fork con
  otro owner/repo falla cerrado hasta añadirlo a `ANCHOR_REPOS`.
- **Límite que no se cierra aquí**: cualquier proceso con el mismo usuario,
  también el agente dentro de Claude Code, puede modificar cualquier
  comprobación local: copiar la puerta y el validador, editarlos y ejecutarlos,
  cambiar el remoto `origin` o `~/.savia`. G2 es una comprobación de coherencia,
  no contención. La autoridad real es el permiso de GitHub más el grant de la
  operadora; la solución de fondo es la credencial separada de SE-488.
- Si el agente empuja con tu cuenta y hay más personas con escritura en el
  repositorio, G2 rechaza tu handle (es la cuenta del agente). Declara la
  cuenta del agente en `SAVIA_AGENT_IDENTITY` y haz que empuje con ella.

## Qué tienes que hacer

Una sola vez, en tu equipo y desde tu terminal (no se lo pidas a un agente):

1. Abre o crea `~/.savia/preferences.yaml` y añade esta línea con tu usuario,
   por ejemplo:

   ```yaml
   autonomous_reviewer: "@nombre-de-usuario"
   ```

2. Deja el fichero y la carpeta solo para ti:

   ```bash
   chmod 700 ~/.savia
   chmod 600 ~/.savia/preferences.yaml
   ```

3. Borra la línea `AUTONOMOUS_REVIEWER = ...` de
   `.claude/rules/pm-config.local.md`. Ya no hace nada y así desaparece el
   aviso.

4. Comprueba que Savia te ve:

   ```bash
   bash scripts/savia-env.sh reviewer
   ```

   Debe salir tu usuario. Si sale `@local-user` y un aviso, el aviso dice qué
   falta: el fichero es de otra persona, es un enlace, o tienen permiso de
   escritura el grupo u otros.

Si usas el asistente `bash scripts/savia-setup.sh autonomy`, ya escribe la
revisora en `~/.savia/preferences.yaml` con los permisos correctos.

5. Comprueba que GitHub te avala (necesitas `gh auth login` hecho):

   ```bash
   gh api repos/<owner>/<repo>/collaborators/<tu-usuario>/permission --jq .permission
   ```

   Debe salir `write`, `maintain` o `admin`.

## Por qué no lo migra Savia sola

Copiar el valor de `pm-config.local.md` a `~/.savia` lo haría un agente, y ese
valor podría haberlo puesto un agente. La migración tiene que hacerla la
persona.

## Varias personas en el mismo equipo o proyecto

Cada persona tiene su propia carpeta personal, así que cada una configura su
revisora. Una no hereda la de otra aunque trabajen en el mismo proyecto.

## Qué no cambia

- `AUTONOMOUS_RESEARCH_NOTIFY` (a quién se avisa al acabar una investigación)
  sigue en `pm-config.local.md`, porque no da permisos.
- La operadora que firma los permisos de fusión sigue saliendo de la clave
  pública versionada en la rama principal (`config/operator-grant-signers`) y
  de la operadora registrada en `config/control/operator.json`, también leída
  de la rama principal (si falta, `savia-control.py` se niega). Ninguna de las
  dos se lee de la copia de trabajo.
- Los permisos de autonomía (`operator-grant.sh grant --scope autonomy:<modo>`)
  siguen tomando el nombre de quien los concede de
  `.claude/profiles/active-user.md`, dentro del proyecto. Se queda así a
  propósito: ese nombre es una etiqueta, no una firma. Savia emite esos
  permisos cuando se los pides, la orden admite `--grantor` y el registro
  (`~/.savia/grants/`) está en tu carpeta personal, que un agente también puede
  escribir. Mover la etiqueta fuera del proyecto no le quitaría nada a un
  agente. Lo que frena un modo autónomo es el doble consentimiento: además del
  permiso o la variable, hace falta `--confirm-autonomous` en la orden. Para
  que esos permisos tuvieran autoridad de verdad tendrían que ir firmados, como
  los de fusión.
