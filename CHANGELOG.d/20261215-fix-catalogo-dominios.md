### Fixed

- Catálogo de activos de datos: la guarda de niveles iba al revés. Ahora rechaza que un activo más sensible (N3) alimente a uno menos sensible (N1) y permite el sentido contrario. Volver a registrar un activo conserva su identidad y su lineage, y se rechaza un nivel nuevo que rompa la guarda con sus relaciones existentes.
- Generador de cúpulas de dominios: carga el frontmatter del catálogo como YAML (con error ante claves duplicadas) y solo genera cúpulas N1 si la raíz declara `confidentiality` como la cadena `N1`. Ausente, anidada, dentro de un bloque literal, duplicada (con comillas, escapes o clave explícita), de otro tipo o valor, o con YAML inválido: exit 2 sin escribir nada.
- Doctor del sandbox: la Capa B ausente es error (exit 1), no advertencia.
- Doctor del sandbox: un aislamiento de bwrap que no funciona también es error (exit 1), y el resumen ya no llama opcional a la Capa B.
