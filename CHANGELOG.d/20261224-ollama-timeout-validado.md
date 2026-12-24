---
version_bump: patch
section: Security
---
- El clasificador de datos sensibles ejecutaba órdenes escritas dentro del ajuste del tiempo máximo del modelo local (`OLLAMA_TIMEOUT`). Ahora solo acepta un número entero mayor que cero; cualquier otro valor, también con decimales, usa los 15 segundos por defecto.
