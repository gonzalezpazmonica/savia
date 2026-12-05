# Patrones semánticos

Un patrón describe lo que el sistema hace; el tipo visual describe cómo se
coloca. Elegir patrón primero cuando el comportamiento, el estado, el
control o el riesgo son lo que el lector tiene que entender. Uno solo por
figura; un segundo patrón aporta como mucho una primitiva. Si los dos
necesitan desarrollo completo, partir en vista general + detalle.

Reglas comunes: el presupuesto efectivo es el más estricto entre el del
patrón y el del tipo; estados y resultados siempre con texto (color y
posición refuerzan, nunca cargan solos); la imagen estática debe contar la
historia completa sin interacción.

## 1. Cuello de botella con cola

- **Cuándo**: varias fuentes convergen en un recurso con capacidad finita
  (revisora, servicio, puerta); importan llegada, espera y contrapresión.
- **Obligatorio**: fuentes distintas, entradas separadas, cola con huecos y
  recuento visibles, capacidad con unidades (`8/h`, `3 huecos`), un único
  punto de servicio, salida admitida y salida diferida o rechazada.
- **Presupuesto**: hasta 5 fuentes y 5 huecos, 2 salidas, 9 nodos; las
  fuentes sobrantes se agrupan en una cohorte con nombre.
- **Evitar**: tubería de cajas iguales que oculta la contención; capacidad
  sugerida solo por tamaño; rojo como única señal de saturación.
- **Tipo**: flujo de datos; proceso si dominan las etapas de servicio.

## 2. Marco de etapas con casillas fijas

- **Cuándo**: un ciclo repite las mismas preguntas por etapa (pregunta,
  entrada, control, salida) y comparar etapas importa más que el tiempo.
- **Obligatorio**: cabeceras de etapa ordenadas, rejilla de casillas igual en
  todas, casillas vacías marcadas como «no aplica», traspaso entre etapas.
- **Presupuesto**: 3-6 etapas, 3-4 tipos de casilla, hasta 20 casillas
  llenas, 2 líneas por casilla.
- **Evitar**: que cada etapa invente su propio formato; significado solo por
  posición sin etiqueta; encoger el texto para que quepa.
- **Tipo**: proceso; carriles solo si las filas son responsables.

## 3. De conversación a artefacto estructurado

- **Cuándo**: notas, diálogo o una petición difusa se convierten en un
  registro duradero (ficha, PBI, spec, esquema).
- **Obligatorio**: frase de origen, preguntas de aclaración, pares
  campo-valor extraídos, transformación con nombre, frontera del artefacto,
  al menos un enlace de procedencia y los campos desconocidos visibles.
- **Presupuesto**: hasta 4 intercambios, 6 campos, 3 enlaces de procedencia.
- **Evitar**: «magia IA» entre dos cajas; campos sin origen; inventar
  certeza donde falta dato.
- **Tipo**: flujo de datos; proceso si la elicitación tiene varias puertas.

## 4. Trazas de política emparejadas

- **Cuándo**: dos peticiones parecidas acaban distinto y hay que ver regla a
  regla dónde divergen.
- **Obligatorio**: las mismas reglas en el mismo orden en ambas trazas,
  estado con texto y forma (`PASA`, `FALLA`, `OMITIDA`, `NO ALCANZADA`),
  entradas que difieren, marca de primera divergencia, resultado final.
  `OMITIDA` (se saltó a propósito) no es `NO ALCANZADA` (la evaluación paró).
- **Presupuesto**: exactamente 2 trazas, 3-6 reglas, 12 celdas de estado.
- **Evitar**: puntos verdes y rojos sin palabras; seguir una traza denegada
  como si las reglas posteriores hubieran corrido.
- **Tipo**: diagrama de flujo; secuencia si importan actores y tiempos.

## 5. Camino seguro pavimentado

- **Cuándo**: la historia son fronteras de confianza, entradas permitidas y
  prohibidas, y despliegues aprobados frente a bloqueados.
- **Obligatorio**: zonas de confianza con nombre, identidades, entrada
  permitida etiquetada, entrada prohibida que termina en la frontera, ruta
  de despliegue aprobada, desvío bloqueado, puerta privilegiada, destino de
  auditoría. Diferenciar con estilo de línea y símbolo de parada, no solo
  con color.
- **Presupuesto**: hasta 3 zonas, 8 componentes, 10 rutas, 2 prohibidas.
- **Evitar**: caja punteada llamada «seguridad» sin rutas; flecha prohibida
  que entra en la zona protegida; desvío que vuelve a unirse a la ruta buena.
- **Tipo**: arquitectura.

## 6. Catálogo de controles por punto de aplicación

- **Cuándo**: un inventario de controles se entiende por dónde se aplican
  (escritura, espacio de trabajo, fusión/CI, despliegue, ejecución).
- **Obligatorio**: grupos por superficie, controles con nombre, quién lo
  aplica (código, plataforma, persona), cuándo, vía de excepción y huecos.
- **Presupuesto**: 3-5 superficies, 3-7 controles por superficie, 24 total.
- **Evitar**: decenas de pastillas diminutas; agrupar por temas vagos;
  mezclar aspiraciones con controles que de verdad se aplican.
- **Tipo**: pila de capas; matriz de permisos si dominan los roles.

## 7. Capas de defensa que se compensan

- **Cuándo**: ninguna capa es perfecta y el riesgo residual tiene que verse
  pasar, estrecharse o quedarse a lo largo de la pila.
- **Obligatorio**: amenaza de entrada, capas con su mitigación, lo que se les
  escapa, portador del riesgo entre capas, riesgo final y respuesta.
- **Presupuesto**: 3-5 capas, un hilo de riesgo, 2 mitigaciones por capa.
- **Evitar**: insinuar riesgo cero al final; tratar la auditoría como
  prevención; formas que encogen sin número ni palabra que lo explique.
- **Tipo**: pila de capas; anidado si lo que manda es la contención.

## 8. Descomposición trazable por bloques

- **Cuándo**: un sistema se descompone en bloques citables con identificador
  estable (`PAY-001-02`) que hay que rastrear hasta su código o spec.
- **Obligatorio**: identificador visible en una etiqueta del nodo, nombre de
  bloque como sustantivo (lo que es, no lo que hace); entradas, salidas,
  restricciones y ruta de implementación como metadatos o registro aparte,
  no como texto extra en el dibujo.
- **Presupuesto**: el del árbol (4 niveles, 9 nodos); si no cabe, un diagrama
  por subsistema enlazados por identificador.
- **Evitar**: flechas entre hermanos (eso es un grafo de dependencias);
  nombres con verbo (eso es un flujo); identificador sin registro detrás.
- **Tipo**: árbol.

## 9. Mapa de ciclo de vida

- **Cuándo**: un sujeto avanza por fases y las esperas, reintentos,
  cancelación y finales importan tanto como el camino feliz.
- **Obligatorio**: carril principal de 4-5 fases, banda aparte para esperas
  y recuperación, banda aparte para finales, transiciones etiquetadas,
  cancelación y fallo como estados distintos.
- **Presupuesto**: hasta 9 estados y 10 transiciones, 2 finales.
- **Evitar**: mensajes entre actores disfrazados de fases (eso es secuencia);
  reintento sin punto de reentrada etiquetado; finales distinguidos solo
  por color.
- **Tipo**: máquina de estados.
