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

La variable `SAVIA_AUTONOMOUS_REVIEWER` tiene el mismo límite, y es aún más
fácil de usar: un agente puede ponerla delante de una orden
(`SAVIA_AUTONOMOUS_REVIEWER=@alguien bash scripts/pre-tribunal-gates.sh …`) y la
puerta G2 la acepta, porque no distingue quién definió la variable. Sirve para
que tú fijes la revisora en tu sesión, no como prueba de que la eligió una
persona.

Si tu carpeta personal la puede escribir el grupo u otras personas, alguien
podría sustituir `~/.savia` entera. Savia no lo comprueba; deja tu carpeta
personal sin escritura para grupo y otros (lo normal es 750 o 700).

Lo que cierra este cambio es el camino fácil: la carpeta del proyecto, donde
los agentes escriben todo el día. Para cerrar también la carpeta personal hace
falta que el propio Claude Code o OpenCode impida a los agentes escribir en
`~/.savia/preferences.yaml` (una regla de denegación o un guard). Eso lo decide
la persona que administra la instalación.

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
