---
id: SE-557
title: "SE-557 — Coste por cadena con procedencia: recibo mínimo y experimento prerregistrado de modelos"
status: APPROVED
priority: P1
developer_type: agent-single
created: 2026-12-07
author: Savia
phase: A
risk: L1
human_surface: false
related_specs: [SE-511, SE-405]
origin: "Propuesta externa de la operadora, 2026-12-07, analizada el mismo día. Decisión de la operadora por pregunta interactiva el 2026-12-07: recibo de coste mínimo sobre el registro existente y experimento prerregistrado en Labs, con decisión hacia el 2026-12-16. Solo spec, sin implementar."
timeline:
  - from: "2026-12-07"
    learned: "2026-12-07"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-07"
  - from: "2026-12-09"
    learned: "2026-12-09"
    value: "APPROVED"
    source: "operadora, decisión por pregunta interactiva a la orquestadora, 2026-12-09"
---
# SE-557 — Coste por cadena con procedencia

> **Estado: APPROVED (2026-12-09, decisión de la operadora por pregunta interactiva). Implementación por slices.** Dos piezas pequeñas sobre lo que ya existe: un recibo de coste mínimo y un experimento prerregistrado. No crea servicio, API ni formato de firma.

## Problema

El guion `scripts/csc-cadenas.py` (PR #1776) ya calcula el coste por cadena satisfecha a partir de las trazas de los trabajadores. Quedan dos huecos que impiden usar la cifra para decidir:

1. **El coste desconocido se confunde con cero.** Las trazas traen un coste autodeclarado por el cliente de línea de órdenes, y hay ejecuciones con error de API cuyo coste figura como 0 sin que se hubiera medido nada. Sumar un desconocido como cero abarata la cadena en falso. Además, ninguna cifra dice de dónde viene: una estimación del cliente y un contador contrastado se presentan igual, y las transcripciones han divergido del contador de la suscripción de forma apreciable.
2. **La decisión de qué modelo usa cada tipo de tarea no tiene experimento.** La regla vigente (autora y arreglo en el modelo medio, revisora en el pesado) se fijó sin cohortes comparables. Una cascada barata→cara solo ahorra si la probabilidad de que la ruta barata se acepte a la primera supera el cociente entre su coste y el coste extra de escalar; sin esa medida por tipo de tarea, la regla puede estar costando más. Hay 22 cadenas limpias, todas satisfechas, así que la cifra actual es optimista y el tamaño es pequeño.

Una propuesta externa de la operadora (2026-12-07) formaliza ambos puntos (coste desconocido ≠ cero, procedencia por cifra, umbral de la cascada). Esta spec toma las ideas, redactadas de nuevo, y descarta el resto (servicio de economía, reservas, router adaptativo).

## Alcance S0

### P1. Recibo de coste mínimo sobre el registro existente

Extiende `scripts/csc-cadenas.py` y su salida; no crea registro nuevo.

- Cada cifra de coste lleva un campo de **procedencia** con un conjunto cerrado: `estimado` (autodeclarado por el cliente), `contrastado` (cotejado con un contador o factura) o `desconocido`.
- Un coste que no se pudo medir se escribe como **nulo / «sin dato»**, nunca como 0. Las ejecuciones con error de API por cuota se marcan «no medido».
- Las sumas por cadena y por semana propagan la procedencia: una suma con algún `desconocido` se informa como «mínimo conocido» con el número de elementos sin medir, no como total.
- Una corrección referencia el elemento original y no lo modifica; no se suma padre e hijo.
- Un fichero malformado se cuenta y no aborta (comportamiento actual).
- Las trazas se leen por parámetro; nada del contenido de las trazas ni rutas de instalación entra en el repositorio público.

### P2. Experimento prerregistrado en Labs

Análisis de solo lectura sobre las 22 cadenas limpias, sin cambiar ningún enrutado:

- **Prerregistro fechado antes de calcular:** hipótesis, comparador, margen de no inferioridad, reglas de exclusión y tamaño mínimo.
- Por tipo de tarea y modelo: coste de la ruta barata, coste del escalado, probabilidad observada de aprobación en la primera ronda y comparación con el umbral de la cascada, con intervalo por remuestreo de cadenas y n visible.
- Segmentación por dificultad (tamaño de la PR o rondas); cadenas abiertas, censuradas o no admitidas se informan aparte.
- Declaración: «coste teórico del cliente, no facturado», con la cohorte y su censura.
- **Decisión de la operadora hacia el 2026-12-16** sobre qué modelo usa cada tipo de tarea. Si n no alcanza el mínimo prerregistrado, el informe concluye «inconcluyente» y no recomienda cambio; se repite cuando haya más cadenas.

## Consumidor

- El informe semanal de coste y la decisión de modelos por tipo de tarea del 2026-12-16.
- Encaja en la sesión de coste por turno (S26); no es una línea nueva ni abre hueco WIP de construcción.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Cada cifra de coste del informe lleva su procedencia (`estimado`, `contrastado` o `desconocido`).
- **AC-2.** Una suma con elementos desconocidos se rotula «mínimo conocido (k sin medir)» y no como total.
- **AC-3.** Una corrección referencia el elemento original; la suma por cadena no duplica padre e hijo.
- **AC-4.** El prerregistro está fusionado (o fechado en Labs) antes de que exista el resultado; el informe lo cita.
- **AC-5.** El informe del experimento da probabilidad, coste barato, coste de escalado y el coste esperado de la cascada por tipo de tarea y modelo, con intervalo y n.

Casos negativos:

- **AC-6.** Un coste desconocido nunca se escribe ni se suma como 0: test que falla si aparece un 0 sin procedencia medida.
- **AC-7.** Un error de API por cuota queda «no medido», no 0.
- **AC-8.** Con una cohorte en la que escalar siempre fue necesario, el experimento no recomienda la cascada.
- **AC-9.** Con n por debajo del mínimo prerregistrado, el informe dice «inconcluyente» y no recomienda cambio.
- **AC-10.** Un fichero de traza malformado se cuenta y no aborta ni altera las demás cifras.
- **AC-11.** Ningún fichero versionado contiene rutas de instalación, contenido de trazas ni identificadores de persona.
- **AC-12.** El experimento no cambia ningún enrutado ni umbral de gate; ninguna cifra de este análisis se usa para activar o retirar capacidades de forma automática.

## Implementación (2026-12-09)

- **P1 hecho** en `scripts/csc-cadenas.py` y `tests/test-csc-cadenas.bats` (AC-1, 2, 3, 6, 7, 10, 11, 12). `contrastado` queda reservado: sin contador contra el que cotejar solo se emiten `estimado` y `desconocido`.
- **Añadido por decisión de la operadora (2026-12-09):** tope de gasto por trabajo en **modo aviso** (inspirado en `budget_reached` de Managed Agents). `--umbral-trabajo USD` o `SAVIA_COSTE_AVISO_USD`: mide el coste de cada trabajo (cadena) y avisa por encima del umbral; no corta, no cambia el enrutado ni el código de salida. Un mínimo conocido ya por encima del umbral avisa con su rotulo. Lo que lo conecta al relevo vive fuera del repo.
- **P2 ejecutado (2026-12-23)** con `scripts/csc-cascada.py` y `tests/test-csc-cascada.bats`; prerregistro e informe en Labs (`labs/research/20261223-se557-cascada/`, privado).
  - **Resultado: inconcluyente, no cambiar nada.** En la cohorte posterior al 2026-12-07 ningún escalado pasó a un modelo más pesado y quedó sin cohorte comparadora (no inferioridad no evaluable). La dificultad se repartió solo por número de veredictos, descriptivo; el tamaño de la PR no está en las trazas. No hay base para decidir un cambio de modelo. Única decisión que no fue inconcluyente: otro·sonnet-5-5 sale «no recomienda cascada», que no vale como prueba porque su escalado es un cambio de versión (5-5 a 5-6), no de nivel.
  - Para el siguiente prerregistro: regla para el trabajo posterior a un APPROVE inicial (hoy se cuenta aparte, fuera de a y b) y para dos versiones del mismo nivel (hoy cuentan como modelos distintos).
  - Evidencia por criterio:
  - AC-4: prerregistro en el commit `06aac47` de Labs (07:53:55), anterior al informe; el orden lo prueba git, no el campo `fecha` del fichero (07:55:00, posterior a su propio commit). Huella sha256 de `prerregistro.json`, válida aunque la rama se fusione aplastando: `cf2e4a2340f357a72f19bac97fb37db55d5cec4efd8dc1c492ce443429491211`. El informe cita su fecha y huella, y el programa no calcula sin él ni con fecha futura.
  - AC-5: por tipo y modelo autor, p, a, b, coste esperado de la cascada, intervalo y n (test «SE-557 AC-5»).
  - AC-8: test «si siempre hubo que escalar no se recomienda la cascada».
  - AC-9: test «n por debajo del mínimo prerregistrado es inconcluyente».
  - AC-10, 11, 12: tests de exclusiones, de solo lectura y sin rutas de instalación.
  - Límite: las trazas se conservan 14 días, así que la cohorte del 2026-12-07 ya no se puede reconstruir y se declara vacía. La decisión de modelos sigue siendo de la operadora.

## Esfuerzo

S para el experimento; S-M para el recibo (cambio acotado a un guion y su suite BATS).

## Riesgos

- **Precisión aparente.** Una cifra con decimales parece medida cuando es una estimación. Mitigación: la procedencia es obligatoria y visible (AC-1, AC-2).
- **Cohorte sesgada.** Las 22 cadenas limpias son todas satisfechas: el coste por cadena satisfecha es optimista. Mitigación: segmentación y declaración de censura; resultado «inconcluyente» si no alcanza.
- **Optimizar el número.** Bajar el coste rechazando trabajo difícil. Mitigación: se informan las cadenas no admitidas y abiertas.
- **Coste no facturado.** El coste del cliente es teórico en una suscripción. Mitigación: se rotula así y se contrasta con el contador cuando la operadora lo capture.
- **Proveedor.** Una ruta más barata no puede cruzar la frontera de datos ni dejar sin camino de vuelta.

## Fuera de alcance

- Servicio de economía, API de reservas o liquidaciones, o nuevo libro de eventos.
- Router adaptativo en producción, reutilización de resultados, energía.
- Presupuesto de dinero o tokens en la delegación (SE-533): queda como idea sin consumidor.
- Cambiar el enrutado vigente antes de la decisión de la operadora.

## Dependencias y relación

- Depende de `scripts/csc-cadenas.py` (en main) y de más cadenas medidas hacia el 2026-12-16.
- Complementa SE-511 (contexto fijo), que mide tokens fijos, no coste por cadena.
- No toca a una persona: no necesita escenas ni prototipo (SE-505).
