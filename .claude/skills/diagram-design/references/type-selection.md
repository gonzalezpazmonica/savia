# Selección de tipo visual y presupuestos

Elegir por el eje dominante de lo que el lector debe aprender. Si dos tipos
encajan, gana el del eje principal; el otro aporta, como mucho, una
primitiva. Si una tabla de tres columnas comunica lo mismo, va la tabla.

Columna «Mermaid»: sintaxis nativa disponible en Mermaid (sí) o mejor en
Draw.io / SVG a mano (—). Los gráficos cuantitativos (barras, líneas,
dispersión, mapas de calor, cascada, treemap) no están aquí: van a `dataviz`.

## Software y sistemas

| Si se muestra… | Tipo | Mermaid | Presupuesto propio |
|---|---|---|---|
| Componentes y conexiones en una foto | Arquitectura | sí (flowchart) | 9 nodos, hasta 3 zonas |
| Cambio de topología antes / después, con lista de cambios | Delta de arquitectura | — | 8 componentes, 10 relaciones, 8 cambios |
| Paisaje heredado por fase o departamento | Estado actual de TI | — | 9 nodos |
| Dónde corre el software: zonas, hosts, réplicas, puertos | Despliegue | — | 3 zonas, 6 nodos, 8 rutas |
| Qué depende de qué, con convergencias y ciclos | Grafo de dependencias | sí (flowchart) | 9 nodos, 14 aristas, 4 rangos, 1 ciclo |
| Capas de abstracción apiladas | Pila de capas | — | 6 capas |
| Jerarquía por contención o ámbito | Anidado | — | 6 niveles |
| Mensajes entre actores ordenados en el tiempo | Secuencia | sí | 5 actores, 1 fragmento, 2 ramas `alt` |
| Estados, transiciones y guardas | Máquina de estados | sí | 9 estados, 12 transiciones |
| Lógica de decisión con ramas | Diagrama de flujo | sí | 9 nodos, 12 flechas |
| Entidades, campos y relaciones | Entidad-relación | sí | 8 entidades |
| Tablas físicas: tipos, índices, claves foráneas | Esquema de BD | sí (erDiagram) | 5 tablas, 8 columnas visibles, 6 FK |
| Clases con operaciones, herencia, composición | Clases UML | sí | 7 clases, 8 relaciones, 5 miembros |
| Ramas, releases, hotfix, rebase frente a merge | Grafo git | sí | 5 ramas, 16 commits |
| Fuentes → núcleo → consumidores de una plataforma de datos | Integración de datos | — | 9 nodos |
| Almacenamiento por niveles de calidad (bronce/plata/oro) | Medallón | — | 9 nodos |
| Quién hace qué en cada paso de una tubería | Flujo de datos por rol | — | 9 nodos |
| Permisos por rol y componente | Matriz de permisos | — (tabla) | 8 × 8 celdas |
| Órdenes, eventos y vistas de lectura por etapas | Event modeling | — | 6 etapas, 1 orden / evento / vista por etapa |

## Proceso, producto y organización

| Si se muestra… | Tipo | Mermaid | Presupuesto propio |
|---|---|---|---|
| Proceso transversal con traspasos entre responsables | Carriles (swimlane) | — | 5 carriles |
| Proceso secuencial multiactor con datos que pasan | Proceso | sí (flowchart) | 9 nodos |
| Método corto con etapas numeradas | Pasos | — | 7 etapas, 1 focal |
| Hechos situados en el tiempo | Línea de tiempo | sí | 9 hitos |
| Tareas y fases en calendario | Gantt | sí | 12 tareas |
| Precedencias, camino crítico y holgura | Red de planificación | — | 8 tareas, 12 enlaces, 5 rangos |
| Trabajo en curso por estado, con límites WIP | Kanban | sí | 5 columnas, 12 tarjetas, 4 por columna |
| Narrativa de usuario cortada en releases | Story map | — | 5 actividades, 3 cortes, 12 tarjetas |
| Lo que hace y siente una persona por etapas | Viaje de usuario | sí (journey) | 6 etapas, 3 filas, 2 puntos de dolor |
| Lo visible y lo oculto de un servicio por etapas | Service blueprint | — | 6 etapas, 1 celda focal |
| Requisitos → diseño → pruebas con huecos explícitos | Trazabilidad de requisitos | — | 6 filas, 1 enlace de diseño y 1 de prueba por fila |
| Causas de un efecto agrupadas por categoría | Espina de pez | — | 6 espinas, 3 subcausas |
| Cadena de valor frente a evolución | Mapa Wardley | — | 9 componentes, 12 enlaces, 2 movimientos |
| Posicionamiento o priorización en dos ejes | Cuadrante | sí | 12 elementos |
| Ciclo que se refuerza, el último paso alimenta al primero | Bucle | — | 9 nodos |
| Padres e hijos | Árbol | sí (flowchart) | 4 niveles |
| Propiedad, reporte, escalado entre personas o agentes | Organigrama | sí (flowchart) | 4 niveles, 12 nodos |
| Solapamiento entre conjuntos | Venn | — | 3 círculos |
| Jerarquía por rangos o caída por conversión | Pirámide / embudo | — | 6 niveles |

## Antipatrones universales

- Modo oscuro con brillos cian o violeta para parecer «técnico».
- Todas las cajas idénticas: borra la jerarquía.
- Leyenda flotando dentro del área del diagrama.
- Sombras y radios grandes; se separa con bordes finos, no con relieve.
- Acento en todo lo «importante»: si hay más de 2, aún no se ha decidido
  qué es focal.
- Tres tarjetas resumen iguales por defecto: variar anchos o no ponerlas.
- Información solo visible al pasar el ratón: la exportación a PNG, la
  impresión y los embebidos solo capturan la vista por defecto.
- Reproducir la disposición automática de Mermaid al redibujar: hereda
  espaciados y rutas sin decisión editorial.
- Monoespaciada como fuente general «de desarrollo»: solo para contenido
  técnico (puertos, órdenes, URLs).
