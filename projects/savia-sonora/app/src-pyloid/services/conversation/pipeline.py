"""ConversationPipeline — lo que pasa al soltar el atajo de conversación.

Transcribe en local con el mismo paso que el dictado
(`DictationPipeline.transcribe_text`) y envía el texto como un turno a la
sesión de Claude. No pega en el cursor ni guarda en el historial del dictado.
Solo sale texto: ni audio ni rutas a ficheros de audio (SE-537 D7).
"""

import numpy as np


class ConversationPipeline:
    def __init__(self, *, dictation, session):
        self._dictation = dictation
        self._session = session

    def run(self, audio: np.ndarray) -> str:
        """Bloqueante. Devuelve el texto enviado, o "" si no se envió nada."""
        text = self._dictation.transcribe_text(audio)
        text = (text or "").strip()
        if not text:
            return ""
        if not self._session.send_turn(text):
            return ""
        return text
