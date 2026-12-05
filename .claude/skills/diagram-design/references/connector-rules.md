# Conectores, etiquetas, retícula y SVG accesible

Aplica a cualquier salida que se maquete a mano (SVG, HTML, Draw.io). En
Mermaid el motor decide la geometría: ahí se aplican las reglas de
contenido (etiquetas cortas, sin flechas redundantes, presupuesto) y, si el
resultado incumple las de geometría, se redibuja en Draw.io o SVG.

## Reglas de conectores (cada una es un fallo si se incumple)

1. **Solo ortogonal.** Entre nodos que no comparten eje, codos en ángulo
   recto con esquina redondeada (radio ~8). Línea recta solo si ambos
   extremos comparten x o y. Las diagonales no se aceptan. El conector sale
   y entra perpendicular al borde, lejos de la esquina.
2. **Etiqueta separada de su línea.** Cada etiqueta de flecha (corta, hasta
   unos 14 caracteres) lleva fondo opaco y queda a 6-10 px del trazo, al
   lado en los tramos verticales. Nunca encima de la línea ni en vertical.
3. **Sin solapes.** Dos conectores nunca comparten trazo; los paralelos van
   separados 12 px o más en todo su recorrido. Un cruce puntual lleva
   «puente». Si se apilan, la disposición o el presupuesto han fallado.
4. **Puntos de anclaje repartidos.** Varios conectores en el mismo borde
   tienen cada uno su punto, repartidos a lo largo del borde (posición
   `L·k/(N+1)`) y a 12 px o más entre sí.
5. **No pasar por detrás de una caja ajena.** Se rodea. Solo si es
   geométricamente inevitable: trazo discontinuo, etiqueta en el extremo
   visible y ninguna punta de flecha sobre la caja intermedia.
6. **Fondo de etiqueta antes que nodo.** El fondo de una etiqueta no puede
   quedar tapado a medias por un nodo dibujado después; colocarla en un
   tramo que cruce lienzo libre.

## Roles de flecha

| Rol | Uso |
|---|---|
| Neutro (gris medio) | Relación interna genérica |
| Acento | El camino titular, 1-2 como mucho |
| Enlace | Llamadas HTTP/API o sistemas externos |
| Discontinuo | Opcional, pasivo, retorno o asíncrono |

Dibujar las flechas antes que las cajas para que queden debajo.

## Colores por rol, no por valor

Nombrar colores por rol (`fondo`, `fondo-2`, `tinta`, `apagado`, `regla`,
`acento`, `enlace`) y resolverlos con el tema activo de la persona (claro,
oscuro o sistema, con su acento). No fijar paleta ni tipografías de marca.

## Retícula y página

- Geometría estructural en múltiplos de 4 px: origen, ancho, alto,
  separación y relleno de nodos. Separaciones típicas 20-48 px; relleno
  interno 8-16 px; radio de borde 4-8 px.
- Leyenda como franja horizontal inferior, con espacio extra en el
  `viewBox`; cubre cada tipo usado y nada más.
- En HTML, el SVG va en un contenedor propio con desplazamiento horizontal
  y `min-width` igual al ancho del `viewBox`, para que un móvil desplace el
  diagrama y no toda la página.

## Contrato de SVG accesible

1. El `<svg>` lleva `role="img"` y `aria-labelledby` con los ids de su
   `<title>` y su `<desc>`.
2. `<title>` es el primer hijo, antes de `<defs>`.
3. Los ids llevan prefijo del fichero (`despliegue-title`,
   `despliegue-desc`), nunca `title` o `desc` a secas.
4. `<title>` es el nombre corto del asunto, 60 caracteres o menos.
5. `<desc>` es una frase sobre el contenido, no sobre la geometría.
6. El SVG puramente decorativo lleva `aria-hidden="true"`.

## Salida autocontenida

Un único fichero: CSS embebido, SVG en línea, sin imágenes externas y sin
JavaScript salvo petición expresa. La vista estática por defecto contiene
toda la información.

## Revisión visual (si hay renderizador)

Renderizar a escala 1 en un directorio temporal (no es una exportación) y
buscar: texto cortado o solapado, etiqueta lejos de su conector, conector
que cruza una caja ajena o acaba en el vacío, conectores apilados, huecos
desiguales entre pares, zona densa junto a una vacía, contenido cortado en
el borde, texto ilegible al 100 %. Nombrar al menos un defecto o justificar
por qué no aplica cada punto. Corregir reestructurando (dirección del
flujo, reagrupar, acortar etiquetas) antes que moviendo coordenadas; dos
rondas como mucho. Sin renderizador: decirlo en el informe.
