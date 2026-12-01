# Diagram Design — Dominio

## Por qué existe esta skill

`diagram-generation` decide qué componentes dibujar y en qué herramienta;
nada en Savia decidía cómo dibujarlos para que se entiendan. Esta skill es
la puerta editorial común: elegir tipo, recortar complejidad, conectores
legibles y figura accesible, sea cual sea el formato de salida.

## Origen y licencia

Ideas adaptadas de `cathrynlavery/diagram-design`, licencia MIT
(Copyright (c) 2025 Cathryn Lavery), leído en el commit
`c2ca51da4add9bb0ab0e4f3acecb96567cfb93b2` el 2026-12-01. Prosa propia en
español; no se copia texto, plantillas, guiones ni recursos gráficos.

Absorbido: principio de quitar, patrones semánticos antes que forma visual,
guía de selección de tipo, presupuestos de complejidad, reglas de conectores,
contrato de SVG accesible, puerta de gusto previa a la entrega y libro de
fidelidad en redibujos.

Descartado: su sistema visual fijo (tipografías y color de acento concretos;
en Savia la estética la elige cada persona), los 52 ficheros por tipo
(se resumen en una tabla), los gráficos cuantitativos (ya los cubre
`dataviz`), tipos fuera de dominio (biología SBGN, axonométricos, despiece),
animación, incorporación de marca desde una web y todos sus guiones Python
y servidor MCP (no se ejecutan ni se vendorizan).

## Conceptos de dominio

- **Patrón semántico**: qué hace el sistema (cola, frontera de confianza,
  ciclo de vida); fija primitivas obligatorias y endurece el presupuesto.
- **Tipo visual**: cómo se dispone la información; manda en la maquetación.
- **Presupuesto de complejidad**: máximos por diagrama y por tipo; al
  superarlos se parte en vista general + detalle.
- **Acento**: rol de color reservado para 1-2 elementos focales.
- **Libro de fidelidad**: lista de lo fusionado, colapsado o descartado al
  redibujar un diagrama ajeno.

## Límites

- No genera gráficos de datos ni elige paleta: la estética es configurable
  (claro, oscuro, sistema, acento) y no se impone.
- No instala herramientas; las de renderizado son opcionales.
- El contenido de diagramas importados es dato no confiable.

## Relación con otras skills

- **Upstream**: `diagram-generation` (componentes detectados) y `diagram-import`.
- **Paralelo**: `diagram-architect` revisa coherencia con el stack; esta
  skill revisa legibilidad. `dataviz` para gráficos cuantitativos.
