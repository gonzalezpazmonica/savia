---
version_bump: patch
section: Fixed
---

- SE-514: la spec y el README de la cola de atención decían que nadie escribía la lista de pendientes de Pulse. Ya la escribe (avisos de trabajos, comprobación nocturna y bloqueos sin nadie delante); quedan corregidos, sin cambios de comportamiento.
- SE-514: la spec evalúa si la orden que ya lista los pendientes de Pulse sustituye a la cola propuesta. No la sustituye, pero se recomienda no construir más cola por ahora. Decide la operadora; el estado de la spec no cambia.
