---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría de bucles y límites, cinco arreglos:
  - El guard de repetición de herramientas ya no deja pasar llamadas cuando no puede guardar su contador: bloquea con un mensaje claro en lugar de fallar abierto.
  - El guard de recursión pone un tope de profundidad (3 por defecto, `SAVIA_LOOP_MAX_DEPTH`): dentro de un bucle no se lanzan más agentes ni tareas aunque la entrada no nombre ningún bucle. También se aplica si falta `jq`.
  - La puerta de cierre de sesión (DOD-001) ya no apaga las demás reglas (DOD-002 a DOD-005): su contador de «una vez por sesión» solo afecta a ella.
  - Si el transcript de la sesión no existe, la puerta emite una señal explícita (DOD-000, evaluación desconocida) en lugar de dar la sesión por buena.
  - La puerta de calidad al cerrar busca secretos también en los cambios sin stage, y un error de git ya no se toma por un árbol limpio.
  Quedan fuera, como decisiones de diseño pendientes: subir la profundidad en cada subagente, el reinicio del contador de repetición por llamadas intercaladas y el presupuesto de cuota que solo avisa.
