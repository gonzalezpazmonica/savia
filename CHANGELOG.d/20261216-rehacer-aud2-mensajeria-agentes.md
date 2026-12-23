---
version_bump: patch
section: Fixed
---

- Mensajería entre agentes: `list` muestra el remitente como «no verificado» porque el bus no autentica a quien escribe, y el validador de mensajes rechaza roles fuera de la lista y campos desconocidos.
