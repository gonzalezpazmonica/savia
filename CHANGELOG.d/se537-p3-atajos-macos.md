---
version_bump: minor
section: Added
---

### Added

- SE-537 (pregunta abierta 3), Savia Sonora: atajos globales en macOS. `services/hotkey_macos.py` usa pynput y el event tap de Quartz, sin dependencias nuevas. Tiene detrás la misma lógica de atajos que en Linux: dictado y conversación separados, pulsar y soltar distintos, y la autorrepetición no cuenta. Antes, en el Mac se cargaba la librería `keyboard`, que solo existe en Windows. Si falta el permiso de Accesibilidad, el aviso de la ventana explica los pasos (Ajustes del Sistema > Privacidad y seguridad > Accesibilidad) en vez de fallar en silencio. Probado solo con dobles en Linux; lo pendiente en el Mac está en `docs/evidence/se537/p3-atajos-macos.md`.
