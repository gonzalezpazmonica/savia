---
version_bump: patch
section: Security
---
- Otros ocho controles fallaban igual con textos grandes: órdenes git destructivas, commit en main, referencias a ficheros privados, agentes protegidos, modo de solo lectura, encargos a agentes y los dos revisores de cierre de turno dejaban pasar lo que debían bloquear; el de memoria verificada bloqueaba notas con cita válida. Ahora, si la coincidencia cae dentro de lo que el control inspecciona, deciden igual con un texto corto que con uno largo.
- Lo mismo en el contrato de capas, el juez de atajos, el control de mensajes de commit, el modo court del guard de alcance y el de ramas con PR abierta (estos dos bloqueaban de más). Además, la regla que debía parar la ruta del perfil de una persona real no bloqueaba nunca: ahora bloquea en Claude Code, y solo deja pasar la plantilla y los marcadores. OpenCode no tiene esa regla todavía.
- El modo de solo lectura, el juez de atajos, el contrato de capas y el control de referencias a ficheros privados solo miraban el principio del texto. Ahora lo miran entero. En solo lectura, una línea de consulta ya no exime a las demás; en el juez, un pendiente con ticket ya no exime a otro sin él. Si el análisis no termina en 4 segundos (entradas de varios MB), bloquean y lo dicen.
