### Arreglos de la auditoría externa de Pulse (comprobación nocturna)

- Un verde con más de 26 h ya no aparece como «bien» en `pulse status` entre dos pasadas.
- Cambiar de rama, repositorio o flujo ya no hereda el verde ni la racha de la configuración anterior (cada una lleva un identificador local opaco, sin nombres).
- Una escritura interrumpida del registro ya no deja vigente un verde anterior: se completa, la cola rota se cierra antes de añadir y `status` dice que no sabe.
- `pulse deliver` y `pulse status` avisan si no pueden leer las peticiones, en vez de anunciar cero avisos; `deliver` sale con 1.
- `deliver` repite la comprobación de las peticiones dentro del cerrojo: si se rompen entre la primera lectura y el aviso, falla con 1 en vez de anunciar cero avisos.
- `pulse status` solo muestra el cierre de racha de su propia configuración, no el de otra del mismo día.
- Una salida de `gh` que no se puede decodificar cuenta como respuesta ilegible y queda registrada.
- Un fallo de consulta seguido de un fallo confirmado el mismo día genera un aviso nuevo.
- El primer éxito ya no anuncia el fin de una racha que no existía; un cierre de racha interrumpido se recupera al reintentar.
