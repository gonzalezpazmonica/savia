"""Nombres de los eventos de conversación (SE-537 S1).

main.py registra cada uno en ui_event_bridge y los reparte a la ventana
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
    "session-offline",    # sin sesión: no arranca, se cayó o sin configurar
)
