"""Nombres de los eventos de conversación (SE-537 S1).

app_main.py registra cada uno en ui_event_bridge y los reparte a la ventana
principal y al popup como CustomEvent de `document`. La vista
(`src/lib/conversation/`) y la cara (SE-538) escuchan estos mismos nombres.
"""

CONVERSATION_EVENTS = (
    "listen-start",       # atajo de conversación pulsado: escucha
    "listen-end",         # atajo soltado: transcribe y envía
    "turn-started",       # turno enviado a la sesión
    "text-delta",         # parte del texto de la respuesta
    "tool-running",       # la sesión usa una herramienta (evento real)
    "turn-finished",      # fin del turno (is_error si falló)
    "permission-needed",  # «Necesito tu permiso en la terminal.»
    "session-offline",    # sin sesión: no arranca, se cayó o sin red (frase fija D5)
    "execution-cancel-requested",  # «Parar trabajo» confirmado: interrupt enviado
    "execution-cancelled",         # la sesión cerró el turno interrumpido; sigue viva
    "model-missing",      # Whisper sin caché: «falta el modelo de voz», se descarga en Ajustes
    "model-ready",        # Whisper cargado tras descargarlo desde Ajustes
)

# Voz (SE-537 S2, tts_worker) y nivel de la boca (SE-538 S2). Van por el
# mismo puente; useSpeechMouth y la cara los escuchan.
SPEECH_EVENTS = (
    "speech-ready",        # motor cargado una vez
    "speech-unavailable",  # «no tengo voz» / «falta el modelo de voz»
    "speech-started",      # empieza a sonar una frase {epoch, seq, text}
    "speech-level",        # nivel del PCM que suena {epoch, seq, rms, t}
    "speech-finished",     # terminó una frase {epoch, seq}
    "speech-interrupted",  # interrupt_speech: época nueva, cola vacía
)

UI_EVENTS = CONVERSATION_EVENTS + SPEECH_EVENTS
