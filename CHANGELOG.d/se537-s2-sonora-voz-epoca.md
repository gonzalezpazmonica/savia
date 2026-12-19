---
version_bump: minor
section: Added
---

### Added

- Savia Sonora (SE-537 S2, núcleo): `services/conversation/tts_worker.py` con el motor de voz cargado una sola vez en un proceso hijo, cola de frases y época. `interrupt_speech` sube la época, vacía la cola y corta el bloque que suena sin cancelar el turno de la sesión. Sin voz en la nube: si el motor falla se emite «no tengo voz» y, con la caché fría, «falta el modelo de voz», sin descargar nada. Kokoro solo se carga desde la caché local.
- Savia Sonora (SE-538 S2): evento `speech-level {epoch, seq, rms, t}` medido sobre el PCM que va al dispositivo tras la ganancia, con suma de energías por canal y nivel 0 ante NaN, Inf o vacío; reductor y hook de la boca que ignoran épocas antiguas y la amplitud del micrófono.
