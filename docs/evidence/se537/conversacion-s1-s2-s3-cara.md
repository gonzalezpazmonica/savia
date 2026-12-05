# SE-537 S1+S2+S3 y SE-538 S1+S2: conversación completa (sesión falsa, voz determinista)

- Fecha: 2026-11-28. Rama: `agent/feat-20261128-se537-conversacion`, derivada de `agent/feat-20261128-se537-integracion` (ver `integracion-s1-s2-cara.md`). Solo Linux, Python 3.12.
- S3 entra por cherry-pick de `agent/feat-20261128-se537-s1..agent/feat-20261128-se537-s3` (4 commits). Hubo dos choques: la cabecera de `fake_claude_stream.py`, donde se juntan los disparadores «FRASES» y «LARGO», y el `__init__` de `app_controller.py`, que ahora tiene la voz de S2 y el gancho de S3.

## Cableado nuevo

| Flujo | Dónde |
|---|---|
| «Parar trabajo» confirmado: primero `SpeechCoordinator.interrupt_speech` (sube la época y vacía la cola), luego el gancho opcional y después el `interrupt` por stdin. El proceso sigue vivo | `AppController.request_cancel_execution` → `_silence_voice` |
| `session-offline` con la frase fija → época nueva y la frase a la cola de voz. Si el motor falla o no arranca, sale `speech-unavailable` y el texto se muestra igual | `SpeechCoordinator.on_session_event`. `_on_session_event` crea la voz también con `session-offline` |
| «Sin sesión» del controlador (el directorio no está configurado) pasa por el mismo camino, así que también suena | `_handle_conversation_end` → `_on_session_event` |
| La cara sale de «sin red» con un turno nuevo, como el aviso de la vista. Ningún backend emite `session-online` | `faceState.ts` |

## Criterios y tests

| AC | Test |
|---|---|
| S1: turno con el atajo, transcripción local | `test_conversation_e2e.py::TestEndToEnd`, `test_conversation_arbitration.py` |
| S1: respuesta por partes | `TestEndToEnd` (≥ 3 `text-delta`), `TestFullTurn::test_session_text_still_reaches_the_ui`, `ConversationView.test.tsx` |
| S1: el dictado nunca envía nada | `TestDictationNeverReachesSession`, `test_conversation_arbitration.py` |
| S1: dos turnos, mismo proceso | `test_claude_session.py`, `TestEndToEnd` (el mismo pid en tres turnos) |
| S1: el permiso se muestra y no se aprueba solo | `test_claude_session.py` (PERMISO/CONTROL) |
| S2: la primera frase se encola antes de `turn-finished` | `TestFullTurn::test_first_sentence_is_queued_before_turn_finished`, `TestEndToEnd` paso 2 |
| S2: `interrupt_speech` vacía la cola y sube la época | `test_tts_worker.py`, `TestInterruptWhileSpeaking` |
| S2: callar la voz no mata el turno | `TestInterruptWhileSpeaking`, `TestEndToEnd` paso 3 |
| S2: con Kokoro roto, hay texto y no hay voz ni red | `TestBrokenVoice`, `TestWorkerDoesNotStart`, `test_speech_engine.py` |
| S3: «Parar trabajo» pide confirmación, corta el turno y calla la voz | `test_conversation_e2e.py::TestStopWorkSilencesVoice` (3 tests), `test_conversation_s3.py::TestCancelExecution`, `ConversationView.s3.test.tsx` |
| S3: una orden hablada no cancela nada | `test_conversation_s3.py::test_spoken_cancel_words_are_just_a_turn` |
| S3: sin red, el dictado funciona y suena la frase fija | `test_conversation_s3.py::TestOfflineController`, `test_conversation_e2e.py::TestOfflinePhraseSpoken` (4 tests: con voz, con motor roto, con worker que no arranca y sin sesión) |
| S3: egreso, solo texto hacia la sesión y ningún socket | `test_conversation_s3.py::test_only_turn_text_reaches_the_session_and_no_socket_is_used`, `TestEndToEnd` (a la sesión llegan 3 `user` y 1 `interrupt`, nada más) |
| S3: aviso de envío solo con el atajo de conversación | `ConversationView.s3.test.tsx`, `TestEndToEnd` paso 1 |
| S3: el aviso convive con SaviaFace | `ConversationFace.test.tsx::los avisos de S3 conviven con la cara fuera de su hueco` |
| SE-538 S1: sin cara, mismo texto; movimiento reducido; sin red al montar; activo externo rechazado | `SaviaFace.test.tsx`, `ConversationView.test.tsx` |
| Caché fría de Whisper: con la caché vacía y la red bloqueada no se carga ni se baja nada, la vista y el modal dicen «falta el modelo de voz», el atajo no graba ni envía, y la descarga solo la pide la persona; cambiar el dispositivo o el modelo en Ajustes tampoco descarga nada; elegir en Ajustes un modelo en caché desbloquea la conversación sin reiniciar, y pulsar el modelo activo que falta abre su descarga; con caché, carga igual que antes | `test_whisper_cold_cache.py` (9 tests), `ConversationView.model.test.tsx`, `ModelRecoveryModal.test.tsx`, `SettingsTab.model.test.tsx` |
| Caché fría, mismo patrón en Whisper y Kokoro: los dos comprueban que los ficheros estén en la caché (Kokoro: config, pesos y voz; Whisper: `config.json`, `model.bin` y `tokenizer.json`; un snapshot a medias no cuenta) y cargan sin red (Kokoro con `HF_HUB_OFFLINE=1`; Whisper de la conversación con `local_files_only=True`, también en el paso a CPU y al recargar desde Ajustes). Los dos dicen «falta el modelo de voz» en la vista: Whisper bloquea la conversación (`model-missing`), Kokoro no (`speech-unavailable`, el texto sigue). Antes el aviso de Kokoro solo lo leía la cara | `test_whisper_cold_cache.py::TestCacheCheckLikeKokoro`, `::TestLoadWithoutNetwork`, `test_speech_engine.py::test_cold_cache_does_not_download_and_reports_missing_model`, `test_conversation_integration.py::TestBrokenVoice` (Kokoro con la caché vacía), `ConversationView.model.test.tsx` («sin modelo de Kokoro») |
| Guardar la conversación en `~/.savia/transcriptor/conversaciones/` (criterio transversal y D7): una carpeta por arranque `AAAA-MM-DD-HH-MM/` con `conversacion.md` (lo que dice la persona y lo que responde Savia, en orden; trabajo parado y sin conexión marcados) y `meta.json` (`turns`, `audio_saved`, `digested: false`, como las reuniones). Carpetas 0700 y ficheros 0600. El audio, `turno-NNN.wav`, solo si la persona activa «Guardar el audio de las conversaciones» en Ajustes (apagado por defecto). Nada guardado llega a la sesión; el dictado no guarda nada aquí; un fallo de disco no bloquea el turno | `test_conversation_store.py` (15 tests: almacén, permisos, ajuste por defecto, punta a punta con la sesión falsa, egreso y dictado), `SettingsTab.test.tsx` |
| SE-538 S2: época vieja, corte en ≤ 1 fotograma, micrófono, PCM en contrafase/NaN | `useSpeechMouth.test.ts`, `speechMouth.test.ts`, `test_speech_level.py`, `TestMouthFollowsCurrentEpoch`, `ConversationFace.test.tsx` |

Punta a punta (`TestEndToEnd`) con la sesión falsa: se pulsa el atajo y sale el aviso; el texto simulado de Whisper va a la sesión; la respuesta llega en 3 partes; la primera frase suena antes del final; al volver a pulsar se calla la voz y el turno termina sin error; al soltar sale un turno largo; «Parar trabajo» calla la voz y corta ese turno con el mismo pid; un tercer turno sin red da la frase fija como texto y con voz.

## Sin cubrir aquí

- Tests en el CI raíz: dependen de `agent/ci-20261128-sonora-tests`, que no está en esta rama.
- Descargar Kokoro desde Ajustes: no existe. Sin pesos de Kokoro la vista dice «falta el modelo de voz» y no se descarga nada, pero la app no ofrece la descarga como acción; hoy hay que bajar el modelo fuera de Sonora. Para Whisper sí está en Ajustes.
- `turbo` (`mobiuslabsgmbh/faster-whisper-large-v3-turbo`): se da por hecho que trae `tokenizer.json` como los de Systran; no se ha comprobado sin red.
- Transcribir una reunión con la caché fría: `services/recording/controller.py` (trabajo `transcribe`) llama a `load_model` sin mirar la caché, así que con red baja el modelo sin pedirlo. Viene de antes de esta rama y el AC habla de la conversación; queda pendiente.

## Riesgos aceptados por diseño (revisión de seguridad de la #1682)

- Nivel de lo dicho: todo lo que Whisper transcribe va a la sesión de Claude en la nube, sin filtro de nivel antes de `send_turn`. Equivale a escribirlo, con el aviso «esto se envía a tu sesión de Claude», pero hablando es más fácil decir un dato N3+ que no se teclearía. Mejora propuesta: pasar el texto por el detector local de PII/N3 antes de enviar.
- Herramientas ya permitidas: las reglas `allow` del espacio de trabajo valen también en esta sesión, así que un turno mal transcrito puede usarlas sin que la persona lo vea antes. Sonora nunca concede permisos nuevos (`can_use_tool` siempre `deny`). Mejora propuesta: `--disallowedTools` o una lista más corta para el modo voz.
- Directorio de trabajo: `conversationWorkspaceDir` se cambia por RPC; desde la revisión r1 de la #1682 (P2-3) el backend exige una ruta absoluta a una carpeta existente con `.claude/`, pero no confirma con la persona; `claude -p` carga el `.claude/settings.json` de ese directorio, con sus hooks. Con el renderer local y empaquetado, el riesgo es bajo. Mejora propuesta: confirmar el cambio en una ventana nativa.

## Cómo se enciende la conversación

Viene apagada. En Ajustes → Behavior → «Conversación con Savia»:

1. Escribe en «Directorio de Savia» la ruta absoluta de la carpeta donde abres Claude Code con Savia y pulsa «Guardar directorio». Si no existe o no tiene `.claude/`, Ajustes la rechaza y dice por qué. Sin directorio, el interruptor no se puede encender.
2. Enciende «Conversar con Savia».
3. El atajo por defecto es Alt+Win (Option+Cmd en el Mac). Para cambiarlo, pulsa sobre él y marca el nuevo; si choca con un atajo de dictado, Ajustes lo rechaza. También rechaza encender la conversación, o un atajo de dictado, si el atajo guardado choca con otro encendido, y muestra el motivo.

Tests: `SettingsTab.conversation.test.tsx`, `tests/test_conversation_hotkey_validation.py` y `tests/test_conversation_settings_guard.py`.

## Dependencias del lock (revisión de la #1682)

- Al declarar `kokoro==0.9.4`, uv re-resolvió el lock: `pyobjc-core` y `pyobjc-framework-{applicationservices,cocoa,coretext,quartz}` suben de 12.1 a 13.1 (versión mayor), `huggingface-hub` de 1.12.0 a 1.33.0 (acotado a `<2`), `hf-xet` de 1.4.3 a 1.8.0 y `click` de 8.3.3 a 8.5.1. El permiso de Accesibilidad (`hotkey_macos.py`, `AXIsProcessTrustedWithOptions`) depende de pyobjc y solo se ha probado con dobles: queda en la lista del Mac (punto 7).
- En Linux, kokoro trae torch con CUDA 13 (`nvidia-*-cu13`, `triton`) junto a las bibliotecas cu12 de faster-whisper: varios GB más por `uv sync` y dos generaciones de CUDA en el mismo venv. No rompe nada (pytest pasa). Mejora propuesta: torch de solo CPU para la voz.
- La superficie crece (torch, transformers, spaCy, phonemizer). Todo viene de PyPI con `sha256`. Escaneo de `uv.lock` a 2026-12-05 (Trivy no está instalado; se usó `pip-audit` efímero contra la base OSV/PyPI, sobre `uv export --frozen`): antes, 72 avisos en 9 paquetes (aiohttp 31 ids, filelock 9, cryptography 4, anyio 2, setuptools 2, certifi, fsspec, idna, multidict 1 cada uno); después de `uv lock -P` sobre esos nueve, 0 avisos. Suben de versión mayor `cryptography` (48→50), `filelock` (3→4) y `multidict` (6→7). La subida no se ha probado en el Mac.
- Trivy 0.77.0 (`trivy fs --scanners vuln uv.lock`, base a 2026-12-05) sí pasó, y encontró lo que `pip-audit` no veía: 60 avisos que quedaban en la rama Python 3.10 del lock (`pillow` 12.3.0, 43 ids con críticos, arreglo en 13.0.0; `filelock` 4.1.0, 17 ids, arreglo en 4.2.1). Ambos arreglos exigen Python ≥3.11, así que la causa era `requires-python = ">=3.10"` (3.10 ya es fin de vida). Se sube a `>=3.11` y se re-resuelve (`uv lock -P filelock -P pillow`: `pillow` 13.0.0, `filelock` 4.3.3, sin rama 3.10). Trivy tras el cambio, con y sin dependencias de desarrollo: 0 avisos. Test: `test_lock_sin_vulnerables.py`. `pytest` completo con el lock nuevo: 614 pasan, 6 saltados. Ya no queda Trivy pendiente.
- Python: `requires-python = ">=3.11"` y `kokoro==0.9.4; python_version < '3.13'`. Con 3.13 o posterior la instalación sale sin kokoro y sin aviso en `uv sync`; en uso, la voz dice «no tengo voz» desde el primer turno y ya no pide descargar el modelo de voz (`kokoro_installed()`, `tests/test_speech_engine.py`). Acotar `requires-python` a `<3.13` re-resolvería el lock entero: decisión pendiente de la operadora.

## Pendiente, solo en el Mac

1. Arrancar Sonora en macOS: Pyloid, Qt WebEngine y micrófono. Los atajos van por `services/hotkey_macos.py` (pynput y Quartz); lo que falta probar de ellos está en `p3-atajos-macos.md`.
2. Sesión real con `claude`: comprobar que el `text-delta` llega por partes, que el `interrupt` por stdin corta el turno real en ~10 ms (medido solo en Linux, 2.1.330) y que sin red llega `api_retry`.
3. Voz real con Kokoro y `SoundDeviceSink`: la frase sin red se oye; «Parar trabajo» corta el audio en un bloque (40 ms). `main.py` ya es un lanzador con guarda `__main__` y `freeze_support()` (`tests/test_entrypoint.py`, con spawn real); falta verlo en la build congelada. `kokoro==0.9.4` va declarado y en `uv.lock`: falta un `uv sync` limpio en el Mac.
4. Latencia de la primera frase y desfase de la boca, medidos con audio real.
5. Barge-in con el eco del altavoz: la boca no debe moverse con el micrófono.
6. Caché fría de verdad: con `~/.cache/huggingface/hub` sin el modelo de Whisper, abrir Sonora no descarga nada y sale «Falta el modelo de voz»; al pulsar Descargar (o en Ajustes) se baja y, al terminar, la conversación funciona sin reiniciar.
7. pyobjc 13.1: el aviso de Accesibilidad y los atajos con Quartz funcionan con la versión que trae el lock (antes 12.1). Si falla, fijar `pyobjc<13` hasta arreglarlo.
8. Encender la conversación desde Ajustes como arriba, sin tocar el JSON, y que Option+Cmd abra un turno.
9. Guardar: tras una conversación real, `~/.savia/transcriptor/conversaciones/<fecha>/conversacion.md` tiene los turnos y, con el ajuste activado, los `turno-NNN.wav` se oyen bien (frecuencia y canales del micrófono del Mac).
