---
human_surface: false
---
# SE-559 P1 — Latencia de detección de Pulse (medida)

Fecha de la medición: 2026-12-09. Solo agregados (AC-5): sin identificadores de trabajo, de PR ni de personas, y sin rutas.

## Método

- Herramienta: `scripts/pulse-latencia.py` (solo lectura; tests en `tests/bats/se559-latencia-pulse.bats`). Se ejecutó en local contra el ledger real de Pulse de la instalación y el registro del bucle de latido, sin escucha de red y sin tocar registros ni configuración (AC-10).
- Latido real: `pulse-latido.timer`, cada 10 min (`*:0/10`), que ejecuta `pulse latido` y `pulse deliver`.
- Medida: tiempo entre el `job_finished` de un trabajo y el primer `aviso_respaldo` de su petición, que es la primera acción de Pulse sobre ese fin.
- Percentil por rango más cercano (nearest-rank), en segundos. Con n < 20 la herramienta dice «inconcluyente»; con n < 100 avisa de que el p99 es poco fiable. Con ledger ausente o vacío dice «sin datos», nunca cero (AC-9).
- Exclusiones (AC-1): los fines de clase `cuota` (espera por cuota) quedan fuera. Las esperas por CI no tienen evento propio en el ledger, así que no entran en la medida: lo medido es solo «fin de trabajo -> primera acción de Pulse».

## Datos

Fuente: ledger de Pulse de la instalación (privado; se publica solo este agregado) y registro del bucle de latido, que empieza el 2026-11-25. Rango del ledger: 2026-11-15 a 2026-12-09 (UTC).

| Ventana | n | p50 | p95 | p99 | Excluidos por cuota |
|---|---|---|---|---|---|
| Desde 2026-12-02 (bucle estable) | 850 | 167 s | 587 s | 601 s | 1062 |
| Desde 2026-11-25 (incluye la parada) | 1219 | 256 s | 8625 s | 9399 s | 1785 |

- **Por qué dos ventanas.** Entre 2026-11-29 y 2026-12-01 el temporizador estuvo caído (parada ya conocida; el guardián del relevo se añadió el 2026-12-01). En esos días la mediana diaria llegó a 8624 s y el máximo a 10156 s. Es una avería, no el intervalo; la ventana estable es la que mide el diseño. El corte del 2026-12-02 es el primer día completo con el guardián activo y con todos los días posteriores en torno a 600 s o menos de máximo.
- **Antes del bucle propio** (2026-11-15 a 2026-11-22, reconciliador): mediana 0 s, máximo 2 s. Ese camino está retirado y no se compara: son otro mecanismo.
- **Cota teórica y observada coinciden.** Con un sondeo cada 600 s, el máximo observado en la ventana estable es 601 s. El p95 de 587 s es el intervalo, no un coste añadido.
- **Pasadas sin efecto** (ventana estable): 476 de 1147 pasadas de entrega no avisaron nada (41 %). Desde 2026-11-25: 1194 de 2114 (56 %). Cada una cuesta una ejecución sin modelo.
- Sin avisos pendientes, sin casos incoherentes (aviso anterior al fin) y sin líneas ilegibles en el rango.

## Límites de la medida

- Mide la entrega de avisos por el canal de respaldo (Soul ausente). No mide la ruta con Soul presente.
- No mide CI en verde ni propuesta fusionada: Pulse no registra esos eventos en el ledger. Esos dos tramos del P1 quedan «sin datos» y no se infieren.
- Resolución de 1 s (marcas del ledger).

## Conclusión para P1

En la ventana estable ningún caso espera más del intervalo (601 s) y la mediana es 167 s. La pregunta de la spec, «¿pierde valor algún caso medido por esperar el intervalo actual?», no se puede contestar con estos datos: no hay una medida de valor perdido, solo de espera. Lo que sí está medido: la espera está acotada por el intervalo y la única cola larga observada es una avería del temporizador, que un mecanismo de empuje no habría evitado por sí solo. La decisión de mantener o cambiar el intervalo es de la operadora (enmienda de SE-518, AC-8); esta medida es el insumo.
