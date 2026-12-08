# SE-537 pregunta abierta 3 — Atajos globales en macOS

- Fecha: 2026-11-28. Rama: `agent/feat-20261128-sonora-hotkey-macos` (sale de `agent/feat-20261128-se537-s1`). Hecho y probado solo en Linux.
- **Respuesta a la pregunta 3:** antes, `hotkey.py` no tenía camino en macOS. Fuera de Linux usaba la librería `keyboard`, que solo se instala en `win32` (`pyproject.toml`), así que en el Mac el arranque habría fallado con `ImportError`. Ahora hay un backend propio.

## Qué hay

| Pieza | Fichero |
|---|---|
| Elección del backend por plataforma (`linux` → evdev, `darwin` → macos, resto → keyboard) | `services/hotkey.py` (`select_backend`) |
| Backend macOS: pynput + event tap de Quartz, traducción de teclas, permiso de Accesibilidad | `services/hotkey_macos.py` |
| Tests con oyente y permiso simulados (corren en Linux) | `tests/test_hotkey_macos.py` |

- **Sin dependencias nuevas.** `pynput` ya es dependencia directa. En darwin, `uv.lock` fija como dependencias suyas `pyobjc-framework-quartz` y `pyobjc-framework-applicationservices` (12.1). `AXIsProcessTrusted` sale de esta última.
- **La misma lógica de atajos.** El backend solo traduce teclas a nombres canónicos y llama a `_press_key` y `_release_key`. Dictado, conversación y arbitraje son el mismo código que en Linux. En los nombres, Comando = `win` y Option = `alt`. Los atajos por defecto quedan así: dictado `ctrl+win` = Control+Comando; conversación `alt+win` = Option+Comando.
- **La autorrepetición no cuenta.** macOS repite el evento de pulsación mientras la tecla sigue abajo. Una tecla que ya estaba pulsada no vuelve a disparar nada, porque si no el modo alternar se encendería y apagaría solo. evdev también pasa por `_press_key`.
- **Sin fallos silenciosos.** El estado llega al aviso de la ventana principal (`get_hotkey_status` → `HotkeyStatusBanner`):

| Código | Cuándo | Mensaje |
|---|---|---|
| `no_accessibility` | `AXIsProcessTrusted` dice que no | Ajustes del Sistema > Privacidad y seguridad > Accesibilidad, activar Sonora (o Terminal si se arranca desde ahí) y volver a abrirla |
| `listener_failed` | el oyente muere al arrancar (pynput no da error si macOS niega el event tap) | revisar Accesibilidad y Monitorización de entrada |
| `backend_unavailable` | no se pueden importar pynput o pyobjc | reinstalar con `pnpm run setup` |

Si no se puede consultar el permiso (falta pyobjc), el backend no culpa al permiso. Arranca el oyente, y el fallo de importación da `backend_unavailable`.

## Qué solo se puede comprobar en el Mac

Nada de esto se ha probado en macOS. Lo que sigue necesita el Mac de la operadora (Apple Silicon):

1. **El permiso es de la app que arranca Sonora.** En desarrollo (`pnpm run dev`) el permiso lo pide Terminal o iTerm, no Sonora. En la app empaquetada, el bundle. Hay que mirar qué nombre sale en Accesibilidad y si el mensaje acierta.
2. **El diálogo del sistema.** `AXIsProcessTrustedWithOptions` con `prompt` debería abrir el diálogo de macOS la primera vez. Hay que ver si sale y si vuelve a salir en cada arranque.
3. **¿Hace falta también Monitorización de entrada?** Un event tap de solo escucha suele bastar con Accesibilidad, pero según la versión de macOS puede pedir las dos. Hay que ver qué permisos pide el sistema y si se llega a `listener_failed`.
4. **Hay que reiniciar tras conceder el permiso.** macOS no aplica el permiso a un proceso que ya está en marcha. El aviso pide volver a abrir Sonora: hay que confirmar que hace falta y que basta.
5. **pynput y Qt juntos.** El oyente de pynput corre en su propio hilo con un CFRunLoop, al lado del bucle de Qt de Pyloid. Hay que confirmar que no se bloquea ni se cae. Se conocen caídas de pynput en macOS 14 y posteriores al traducir el carácter fuera del hilo principal (TSM). Si aparecen, la salida es un event tap de Quartz directo con pyobjc, que ya está fijado, y leer solo códigos virtuales.
6. **Pulsar y soltar de verdad.** Control+Comando para dictar y Option+Comando para conversar, con las teclas izquierdas y las derechas. Soltar cualquiera de las teclas tiene que cerrar el turno. También hay que ver que Option+letra se reconoce por su código virtual aunque el carácter cambie.
7. **Choque con atajos del sistema.** Control+Comando+Espacio (emojis), Comando+Espacio (Spotlight) y Option+Comando con otras teclas pueden estar ocupados. Hay que ver si el sistema se los come antes que Sonora.
8. **Teclados que no son QWERTY.** Los códigos virtuales son posiciones físicas (ANSI). Con el teclado español las letras coinciden. Con AZERTY o Dvorak, un atajo con Option+letra se reconocería por la posición, no por la letra impresa.
