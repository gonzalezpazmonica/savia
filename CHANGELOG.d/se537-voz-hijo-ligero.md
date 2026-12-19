---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537 S2, Savia Sonora: el proceso hijo de la voz ya no carga faster_whisper, ctranslate2, los atajos ni el portapapeles. `services/__init__.py` importaba todos los servicios por adelantado y el hijo `spawn` los volvía a cargar al importar `tts_worker`: unos 9 s de más en cada arranque con la máquina cargada, y los tests de spawn real fallaban por tiempo. Ahora el paquete exporta sus clases con import perezoso (`__getattr__`) y un test en un intérprete nuevo comprueba que esos módulos no se cargan.
