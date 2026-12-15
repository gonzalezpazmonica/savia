### Fixed

- Catálogo de activos de datos: la guarda de niveles iba al revés. Ahora rechaza que un activo más sensible (N3) alimente a uno menos sensible (N1) y permite el sentido contrario. Volver a registrar un activo conserva su identidad y su lineage, y se rechaza un nivel nuevo que rompa la guarda con sus relaciones existentes.
- Generador de cúpulas de dominios: solo genera cúpulas N1 si el catálogo de entrada declara `confidentiality: N1`; si declara otra cosa o nada, falla sin escribir nada.
- Doctor del sandbox: la Capa B ausente es error (exit 1), no advertencia. El generador de cúpulas rechaza `confidentiality` duplicada en el catálogo, sea cual sea el orden o el valor, también cuando la clave va entre comillas.
- Doctor del sandbox: un aislamiento de bwrap que no funciona también es error (exit 1), y el resumen ya no llama opcional a la Capa B.
