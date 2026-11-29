---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537 S2, Savia Sonora: la voz de Savia arranca en la app real. El worker de voz usa `multiprocessing` en modo `spawn`, cuyo hijo vuelve a ejecutar `main.py`; como `main.py` creaba la app en el nivel superior, el hijo levantaba otra Pyloid con su oyente de teclado y nunca llegaba a hablar. Ahora `main.py` es un lanzador con guarda `__main__` y `freeze_support()`, y la app vive en `app_main.py`. Además, `kokoro` queda declarado y fijado en `pyproject.toml` y resuelto en `uv.lock`, para que una instalación limpia tenga voz.
