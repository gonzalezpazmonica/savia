---
version_bump: patch
section: Fixed
---

### Fixed

- savia-vaults: los patrones de los esquemas de entidad (YAML de la cúpula) se compilan una vez al cargar. Un patrón inválido, de más de 256 caracteres o con cuantificador anidado (`(a+)+`, `(a|aa)*`) rechaza el esquema con error explícito (`loadErrors()`, y `validate` devuelve «Schema rejected») en vez de ignorarse en silencio (L10). Los valores de más de 1024 caracteres no se evalúan contra el patrón (L12).
- soul-continuity (web): la coincidencia de URLs contra los patrones de receta usa un autómata lineal en vez de una RegExp. Con varios comodines en un segmento la RegExp retrocedía de forma polinómica (12 comodines y una ruta de 40 caracteres: 3,1 s); ahora tarda menos de 100 ms con rutas de 100 000 caracteres y conserva la semántica del comodín (L12).
