---
version_bump: patch
section: Security
---
- Otros ocho controles fallaban igual con textos grandes: órdenes git destructivas, commit en main, referencias a ficheros privados, agentes protegidos, modo de solo lectura, encargos a agentes y los dos revisores de cierre de turno dejaban pasar lo que debían bloquear; el de memoria verificada bloqueaba notas con cita válida. Ahora deciden igual con un texto corto que con uno largo.
