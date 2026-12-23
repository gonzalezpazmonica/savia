---
version_bump: patch
section: Security
---
- Otros ocho controles fallaban igual con textos grandes: órdenes git destructivas, commit en main, referencias a ficheros privados, agentes protegidos, modo de solo lectura, encargos a agentes y los dos revisores de cierre de turno dejaban pasar lo que debían bloquear; el de memoria verificada bloqueaba notas con cita válida. Ahora, si la coincidencia cae dentro de lo que el control inspecciona, deciden igual con un texto corto que con uno largo.
- Lo mismo en el contrato de capas, el juez de atajos, el control de mensajes de commit, el modo court del guard de alcance y el de ramas con PR abierta (estos dos bloqueaban de más). Además, la regla que debía parar la ruta del perfil de una persona real no bloqueaba nunca: ahora bloquea en Claude Code, y solo deja pasar la plantilla y los marcadores. OpenCode no tiene esa regla todavía.
- Pendiente: cuatro controles solo miran el principio del texto y dejan pasar lo que va detrás del corte: modo de solo lectura (600 caracteres), juez de atajos (3000 caracteres), contrato de capas (8000 caracteres) y referencias a ficheros privados (30000 caracteres).
