---
version_bump: patch
section: Security
---
- Otros ocho controles fallaban igual con textos grandes: órdenes git destructivas, commit en main, referencias a ficheros privados, agentes protegidos, modo de solo lectura, encargos a agentes y los dos revisores de cierre de turno dejaban pasar lo que debían bloquear; el de memoria verificada bloqueaba notas con cita válida. Ahora deciden igual con un texto corto que con uno largo.
- Lo mismo en el contrato de capas y el control de mensajes de commit. Además, la regla que debía parar la ruta del perfil de una persona real no bloqueaba nunca: ahora bloquea, y solo deja pasar la plantilla.
- Pendiente: el juez de atajos todavía puede fallar de la misma forma; su cambio está preparado y sin aplicar.
