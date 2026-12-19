---
version_bump: patch
section: Fixed
---

### Fixed

- SE-537 (conversación), Savia Sonora: la conversación con Savia se enciende desde Ajustes. Antes solo había ajustes por RPC que la ventana no usaba, así que pulsar el atajo no hacía nada sin editar el JSON a mano. Ahora Ajustes tiene el directorio de Savia (sin él no se puede encender), el interruptor y el atajo, con el aviso de que lo dicho se envía a la sesión de Claude. Al validar un atajo de dictado se comprueba también el choque con el de conversación cuando está encendido. El test de descarga del modelo activo ya no falla con la máquina cargada.
