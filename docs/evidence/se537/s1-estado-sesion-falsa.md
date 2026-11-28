# SE-537 S1 — Estado: hablar y leer la respuesta (sesión falsa)

- Fecha: 2026-11-28. Rama: `agent/feat-20261128-se537-s1`. Solo Linux.
- **El arranque en el Mac sigue pendiente.** Nada de esto se ha probado contra la CLI real de Claude ni en macOS. Todo el comportamiento de la sesión se prueba con una sesión FALSA: `projects/savia-sonora/app/src-pyloid/tests/fixtures/fake_claude_stream.py`, un ejecutable que habla stream-json con la forma medida en `s0-medicion-stream-json.md` (Claude Code 2.1.330, Linux; rama `agent/docs-20261128-se537-medicion`).
- Sin descargas: ningún test usa Whisper ni Kokoro reales. La transcripción es un doble de prueba.

## Qué hay

| Pieza | Fichero |
|---|---|
| Sesión persistente stream-json | `src-pyloid/services/conversation/claude_session.py` |
| Soltar el atajo → transcribir → turno | `src-pyloid/services/conversation/pipeline.py` |
| Nombres de eventos (un solo sitio) | `src-pyloid/services/conversation/events.py` |
| Atajo de conversación y arbitraje | `src-pyloid/services/hotkey.py` |
| Paso común de transcripción | `src-pyloid/services/dictation.py` (`transcribe_text`) |
| Cableado y reparto a ventanas | `src-pyloid/app_controller.py`, `src-pyloid/main.py` |
| Vista mínima | `src/components/conversation/ConversationView.tsx`, `src/lib/conversation/conversationState.ts`, ruta `/dashboard/conversation` |

Orden lanzada: `claude -p --input-format stream-json --output-format stream-json --include-partial-messages --verbose --permission-mode manual --permission-prompts none`, en `conversation_workspace_dir`. Tras una caída, `--resume <session_id>`.

## Criterios de S1

| Criterio | Test |
|---|---|
| Atajo pulsado y soltado → transcripción local → turno a la sesión persistente | `test_conversation_arbitration.py::TestControllerArbitration::test_conversation_sends_turn_and_does_not_paste`, `TestConversationPipeline` |
| La respuesta aparece por partes | `test_claude_session.py::TestTurns::test_turn_streams_text_in_parts_before_finishing`; `ConversationView.test.tsx` «el texto aparece por partes» |
| El dictado sigue pegando y nunca envía nada a la sesión | `TestControllerArbitration::test_dictation_pastes_and_never_sends_to_session`, `test_dictation_after_conversation_still_sends_nothing`, `TestHotkeyArbitration` |
| Dos turnos, mismo proceso | `TestTurns::test_two_turns_use_the_same_process` |
| Permiso mostrado como texto, nunca aprobado (negativo) | `TestPermissions` (denegación y `can_use_tool` → `deny`); `ConversationView.test.tsx` «sin botón de aprobar»; `TestCommand::test_default_command_never_skips_permissions` |

Además: directorio sin configurar o inexistente → no hay sesión (`TestWorkspaceIsConfigured`); reinicio acotado sin bucle (`TestRestart`); `system/api_retry` avisa de sin red al primer reintento y un `result` con `is_error` no se presenta como respuesta (`TestOffline`); todos los eventos pasan por `ui_event_bridge` (`test_events.py`).

## Decisiones tomadas aquí

- **Modo de permisos `manual` + `--permission-prompts none`** (conclusión 3 de la medición). Rechaza al instante y no puede colgarse esperando una respuesta. Si llega un `can_use_tool` (por ejemplo con `--permission-prompt-tool stdio`), Sonora contesta `deny` al momento.
- **El binario de `claude` no se expone por RPC.** `conversation_claude_bin` es un ajuste local; la vista nunca elige qué ejecutable se lanza. Por RPC solo van `conversationHotkey`, `conversationHotkeyEnabled` y `conversationWorkspaceDir`.
- **Atajo de conversación apagado por defecto** (`alt+win`) hasta que la persona configure el directorio. Si coincide con un atajo de dictado activo, se desactiva.
- **La cara (SE-538) no se importa**: no está en main. `ConversationView` tiene la prop `face` para recibir `<SaviaFace …/>`; la cara escucha los mismos nombres de evento (`listen-start`, `turn-started`, `turn-finished`, `session-offline`…).

## Pendiente

1. **Arrancar Sonora en el Mac** (riesgo «Mac sin probar»): Pyloid, Qt WebEngine, micrófono y atajos. Los atajos en macOS tienen backend propio con comprobación de Accesibilidad (pregunta abierta 3, `p3-atajos-macos.md`), probado solo con dobles.
2. Repetir en el Mac, con la cuenta que toque y el directorio real de Savia, lo que la medición dejó para allí (su sección 8).
3. Ajustes en la interfaz para el directorio y el atajo de conversación: hoy solo por RPC `update_settings`.
4. De S3, no de S1: `interrupt` por stdin para cortar el turno sin red (la CLI reintenta ~3 min), frase fija de D5, egreso y caché fría.
