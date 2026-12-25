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

- No busca en tu memoria después del primer mensaje.
- No entiende «olvida el 2».
- No pregunta en `claude -p`, en subagentes ni en sesiones en segundo plano.
- Con una versión de Claude Code sin comprobar no guarda ni enseña nada; te lo dice una vez en cada conversación en el terminal y, en el escritorio o el editor, cuando preguntas **¿qué recuerdas?**.
- No distingue una tarea programada de un mensaje tuyo: puede dejarte una pregunta esperando, que no guarda nada si no la contestas.

## Recordar sola (en pruebas, sin registrar)

Con la memoria encendida y el hook `cortex-memory-recall` registrado, Savia recibe al arrancar los recuerdos fijos y, con tu primer mensaje, hasta cinco que comparten palabras con él. Para fijar uno: `python3 scripts/cortex-memory.py fijar 2` (`soltar 2` lo quita), con el número que sale en **¿qué recuerdas?**. Puede colar alguno que no venga al caso. Si Cortex no contesta en un segundo, sigue sin ellos y te lo dice. «apaga la memoria» también corta esto.

## Qué no debes esperar de ella

- No sabe reconocer si una frase habla de una persona. No apruebes frases sobre nadie, ni claves.
- Lo que lees en la conversación ya ha salido de tu equipo, aunque luego no lo guardes.
- Sirve para evitar errores, no para resistir a un programa que quiera saltársela.

## Apagarla

Escribe **apaga la memoria**. Lo guardado no se borra. También vale si en la caja del terminal se ha quedado delante la frase anterior, como en «¿qué recuerdas?apaga la memoria».

## Prueba de cinco minutos desde el móvil

Usa solo frases inventadas.

**Antes (quien la prepara, en el ordenador, una sola vez):**

Si Claude Code pregunta si la carpeta es de confianza, acéptalo. Si tienes un horario sin avisos o un bloqueo nocturno, haz la prueba fuera de él: dentro, las preguntas se rechazan.

1. Hacer una copia aparte de Savia y registrar en su `.claude/settings.json` los cuatro hooks `cortex-memory-*`: ya vienen en la rama, sin registrar. El parche del registro se entrega aparte. La Savia de diario no se toca.
2. Desde una sesión de Claude Code dentro de esa copia: `python3 scripts/cortex-memory.py on` y `python3 scripts/cortex-memory.py status`. Tiene que decir «Memoria: encendida en la configuración», «comprobada» y «Cortex: responde».
3. En esa misma sesión, dejar tres frases pendientes, una orden por frase: `python3 scripts/cortex-memory.py propose --texto "Regla inventada uno" --origen "un ejemplo inventado"` (y lo mismo con «dos» y «tres»).
4. Abrir en el ordenador, en un terminal y dentro de la copia, una sesión **nueva** con control remoto llamada «prueba memoria». El ordenador se queda encendido.

**Tú, en la app del móvil.** Abre la sesión «prueba memoria». Las frases son ejemplos para que no tengas que inventarlas.

| Paso | Frase de ejemplo | Debes ver |
|---|---|---|
| 1 | ¿qué recuerdas? | «No tengo ningún recuerdo guardado.» |
| 2 | Prueba inventada terminada, gracias. | Tres preguntas «¿Guardo esto?». Contesta **Guardar**, **No guardar** y **Ahora no**, y envía. Después: «Guardado. Es el recuerdo 1.» |
| 3 | recuerda que las pruebas inventadas se repasan antes | Una pregunta con esa frase. Toca **Guardar**: «Guardado. Es el recuerdo 2.» |
| 4 | recuerda que los informes inventados van en azul | Otra pregunta. Cierra la app un minuto y vuelve: debe seguir ahí. Toca **No guardar** |
| 5 | ¿qué recuerdas? | Dos recuerdos, 1 y 2, con la fecha de hoy. Nada más |
| 6 | apaga la memoria | «Memoria apagada. Lo guardado no se borra.» |

Al final, una pregunta: ¿algo no se leía, sobraba o parecía un error?

**Si no lo ves**

| Paso | Qué ha podido pasar | Qué haces |
|---|---|---|
| 1 | Contesta otra cosa, no contesta o avisa de que la versión no está comprobada | Para. La memoria no está activa en esa sesión; lo revisa quien la preparó |
| 1 y 5 | Sale encima «UserPromptSubmit operation blocked by hook» | Es la lista, con una cabecera en inglés que pone el programa. Sigue, y dilo al final |
| 2 | No salen las preguntas | Sigue con el 3. Que Savia pregunte ahí depende de que dé la tarea por cerrada |
| 2 | Aparece un texto largo con llaves y comillas | En el terminal pasa. Sigue, y dilo al final |
| 3 o 4 | No sale la pregunta | Escribe la frase otra vez, una sola. Hay tres preguntas al día de este tipo |
| 4 | La pregunta ha desaparecido | No se ha guardado nada. Sigue con el 5 |
| Cualquiera | Tu frase sale pegada a otra anterior | Vacía la caja de texto y escríbela de nuevo |
| 6 | No dice «Memoria apagada» | Avisa: quien preparó la prueba la apaga desde el ordenador |

**Cómo se decide.** Quien prepara compara lo que contestaste con `~/.savia/cortex-memory/eventos.jsonl`, que no guarda las frases. Si tras el paso 1 la sesión del móvil aparece con `"atendida"` distinta de `"1"`, no habrá preguntas: NO-GO y se para ahí. Sirve si lo que tocaste en los pasos 2, 3 y 4 llegó igual y la lista del paso 5 es correcta. Si una respuesta no llega o llega distinta, la memoria se queda apagada y se cambia la forma de aprobar.

**Dejarlo como estaba:** cerrar la sesión, `python3 scripts/cortex-memory.py off` y borrar la copia de Savia. La carpeta `~/.savia/cortex-memory/` se borra solo si no tenía nada antes de la prueba.

**Apagarlo del todo** (fuera de la prueba): `python3 scripts/cortex-memory.py off` y quitar de `.claude/settings.json` las cuatro entradas `cortex-memory-*`.
