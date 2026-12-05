"""Conversación de Sonora con la sesión de Claude de Savia (SE-537).

S1: `claude_session` (sesión persistente), `events` y `pipeline`.
S2: `tts_worker` (cola de frases con época, proceso hijo con el motor cargado
una vez), `speech_engine` (interfaz, Kokoro solo de caché local, doble
determinista), `speech_level` (evento `speech-level` de SE-538) y
`sentences` (separador en streaming).
"""
