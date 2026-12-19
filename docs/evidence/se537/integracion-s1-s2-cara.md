# SE-537 S1+S2 y SE-538 S1+S2 — integración (sesión falsa, voz determinista)

- Fecha: 2026-11-28. Rama: `agent/feat-20261128-se537-integracion`. Solo Linux.
- Integra por cherry-pick `agent/feat-20261128-se537-s1` (sesión y atajo), `agent/feat-20261128-se537-s2` (voz por frases, nivel de voz, boca) y el commit «SE-538 S1» de `agent/feat-20261128-sonora-y-front` (SaviaFace). Lo de SE-539 de esa rama no entra.
- Choque único: `services/conversation/__init__.py` (dos docstrings, fusionados). `app_controller.py` y `hotkey.py` no chocaron: S2 no los tocaba.
- Sin descargas de modelos. Kokoro solo se prueba con una caché vacía (debe decir «falta el modelo de voz» y no descargar).

## Cableado

| Flujo | Dónde |
|---|---|
| `text-delta` de la sesión → `SentenceStream` → `TtsWorkerProcess.say` (época del turno) | `AppController._on_session_event` → `SpeechCoordinator.on_session_event` |
| Voz primero, UI después: la frase está en cola antes de que la UI reciba el evento | `_on_session_event` |
| Atajo de conversación pulsado mientras habla → `interrupt_speech`; la sesión no se toca | `_handle_conversation_start` + `SpeechCoordinator.is_speaking` |
| `speech-*` (incl. `speech-level`) por `ui_event_bridge` a las dos ventanas | `events.SPEECH_EVENTS`, `main.py` registra `UI_EVENTS` |
| `speech-level` → `useSpeechMouth` → `SaviaFace` dentro de `ConversationView` | `src/components/conversation/ConversationFace.tsx`, ruta en `Dashboard.tsx` |
| Indicador de trabajo: solo eventos de la sesión | `conversationState.ts` (UI) y `WorkIndicator` (lee `name`, el campo que emite la sesión) |
| Worker de voz que no arranca → `speech-unavailable` «no tengo voz»; el texto sigue | `_get_speech` |

## Criterios y tests

| Criterio | Test |
|---|---|
| En un turno completo la primera frase se encola antes de `turn-finished` | `test_conversation_integration.py::TestFullTurn::test_first_sentence_is_queued_before_turn_finished` |
| Interrumpir mientras habla: cola vacía y el turno termina (mismo proceso, sin error) | `TestInterruptWhileSpeaking::test_conversation_hotkey_cuts_voice_and_turn_still_finishes`; en silencio no interrumpe: `test_hotkey_when_silent_does_not_interrupt` |
| Kokoro roto: sale el texto y no la voz | `TestBrokenVoice` (caché vacía y síntesis que falla), `TestWorkerDoesNotStart` |
| El dictado nunca envía nada a la sesión | `TestDictationNeverReachesSession` (la sesión ni arranca; tras conversar, un solo mensaje de usuario) |
| La boca solo se mueve con el `speech-level` de la época actual | `TestMouthFollowsCurrentEpoch` (backend) y `ConversationFace.test.tsx` (vista) |
| El indicador de trabajo depende solo de la sesión | `TestWorkIndicatorOnlySession`, `ConversationFace.test.tsx` |

La sesión falsa gana dos disparadores: «FRASES» (dos frases en tres partes) y `FAKE_CLAUDE_GATE` (pausa tras la primera parte, para interrumpir a mitad de turno).

## Pendiente, solo en el Mac

1. Arrancar Sonora en macOS: Pyloid, Qt WebEngine, micrófono, atajos (`keyboard` necesita permiso de Accesibilidad).
2. Sesión real: `claude` en el directorio real de Savia con la cuenta que toque; confirmar que el `text-delta` llega por partes con la CLI real (aquí solo con la falsa).
3. Voz real: `TtsWorkerProcess` con `spawn` + Kokoro desde la caché local + `SoundDeviceSink` en la salida del Mac. Sin probar con hardware. En una build congelada hace falta `multiprocessing.freeze_support()`.
4. Latencia de la primera frase hasta que suena y tiempo del corte (bloque de 40 ms) medidos con audio real.
5. Que la boca no se mueva con el micrófono abierto mientras Savia habla (barge-in con eco del altavoz).
6. Ajustes en la interfaz para el directorio, el atajo de conversación y el motor de voz: hoy el motor es fijo (`kokoro` + `sounddevice`).
