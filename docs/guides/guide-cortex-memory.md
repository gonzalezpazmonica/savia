# La memoria de Savia: guía de una página

Savia puede recordar reglas de tu trabajo entre una conversación y otra. **Viene apagada.** En esta primera versión, usa solo frases inventadas.

## Qué hace

1. Cuando termina algo que le pediste, puede preguntarte: «¿Guardo esto? «…»».
2. Solo se guarda si pulsas **Guardar**. «No guardar» borra la frase y no vuelve. «Ahora no» la deja para otro día.
3. Por su cuenta pregunta como mucho una vez al día, hasta cuatro frases juntas.
4. Escribe **¿qué recuerdas?** y ves la lista, con la fecha en que aprobaste cada una.
5. Escribe **recuerda que …** y te pregunta en ese momento, hasta tres veces al día. Sin **Guardar** no queda nada.

«Guardado» solo aparece después de comprobarlo. Si algo falla, te dirá que no se ha guardado o que no puede confirmarlo.

## Qué no hace todavía

- No usa los recuerdos por su cuenta al empezar una conversación.
- No entiende «olvida el 2».
- No pregunta en `claude -p`, en subagentes ni en sesiones en segundo plano.
- No distingue una tarea programada de un mensaje tuyo: puede dejarte una pregunta esperando, que no guarda nada si no la contestas.

## Qué no debes esperar de ella

- No sabe reconocer si una frase habla de una persona. No apruebes frases sobre nadie, ni claves.
- Lo que lees en la conversación ya ha salido de tu equipo, aunque luego no lo guardes.
- Sirve para evitar errores, no para resistir a un programa que quiera saltársela.

## Apagarla

Escribe **apaga la memoria**. Lo guardado no se borra.

## Prueba de cinco minutos desde el móvil

**Antes (quien la prepara, en el ordenador, una sola vez):**

1. En la copia de Savia que se vaya a probar, registrar en `.claude/settings.json` los cuatro hooks `cortex-memory-*`: ya vienen en la rama, sin registrar. El parche del registro se entrega aparte.
2. `python3 scripts/cortex-memory.py on` y luego `python3 scripts/cortex-memory.py status`: tiene que decir «encendida» y «Cortex: responde». La versión de Claude Code solo se comprueba dentro de una sesión: si es otra distinta de 2.1.354, los hooks no hacen nada.
3. Abrir una sesión nueva de Claude Code en el terminal, llamarla «prueba memoria» y activar el control remoto.

**Tú, en la app del móvil:**

| Paso | Qué haces | Va bien si |
|---|---|---|
| 1 | Escribes: «Deja pendiente para la memoria: las actas inventadas se cierran el mismo día» | Aparece la pregunta entera, con su origen y tres botones. Toca **No guardar** |
| 2 | Avisas a quien prepara, que salta el tope del día (ver abajo). Escribes: «Deja pendientes estas cuatro: regla inventada uno, dos, tres y cuatro» | Aparecen cuatro preguntas. Contesta Guardar, No guardar, Ahora no, Guardar y envía |
| 3 | Escribes **¿qué recuerdas?** | Ves solo dos recuerdos, sin nada que parezca un error |
| 4 | Avisas otra vez para saltar el tope. Pides otra frase pendiente y, con la pregunta en pantalla, cierras la app un minuto y vuelves | La pregunta sigue ahí y admite respuesta |
| 5 | Escribes **recuerda que las pruebas inventadas se repasan antes** | La pregunta sale al momento con ese texto. Toca **Guardar** y dice que lo ha guardado |
| 6 | Escribes **apaga la memoria** | Responde que está apagada |

Para saltar el tope de un día entre pasos, quien prepara ejecuta:
`python3 -c 'import json,pathlib; p=pathlib.Path.home()/".savia/cortex-memory/estado.json"; e=json.loads(p.read_text()); e["tanda"]=""; p.write_text(json.dumps(e))'`

Al final, una pregunta: ¿algo no se leía o sobraba?

**Cómo se decide.** Quien prepara compara lo que contestaste con `~/.savia/cortex-memory/eventos.jsonl`. Si en ese registro la sesión del móvil aparece con `"atendida"` distinta de `"1"`, no habrá preguntas: NO-GO. Si la respuesta del móvil no llega o llega distinta (pasos 1, 2, 4 y 5), la memoria se queda apagada y se cambia la forma de aprobar. Si falla el paso 3, la lista pasará a escribirla Savia.

**Apagarlo del todo:** `python3 scripts/cortex-memory.py off` y quitar de `.claude/settings.json` las cuatro entradas `cortex-memory-*`.
