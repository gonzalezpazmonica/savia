---
version_bump: patch
section: Fixed
---

### Fixed

- savia-vaults: los patrones de los esquemas de entidad (YAML de la cúpula) se compilan una vez al cargar. Un patrón inválido, de más de 256 caracteres, con cuantificador anidado (`(a+)+`, `(a|aa)*`, `(a?a)*`) o ambiguo en secuencia (`^a*a*b$`, `^a*(@)?a*(@)?a*b$`, `^a{0,999}a{0,999}b$`: elementos variables solapados sin un literal obligatorio en medio, con alguno sin cota o con más de 256 combinaciones; antes, hasta 171 s con menos de 60 caracteres) rechaza el esquema con error explícito (`loadErrors()`, y `validate` devuelve «Schema rejected») en vez de ignorarse en silencio (L10). Los valores de más de 1024 caracteres no se evalúan contra el patrón (L12). Queda fuera, medido con 1024 caracteres y sin anclar: un cuantificador sin cota (O(n²), 1,1 ms) o una tirada acotada en el límite (`a{0,15}a{0,15}b`, 1,3 ms). El detector es una heurística que falla cerrado: rechaza también patrones benignos como `^(a+)b+$`.
- soul-continuity (web): la coincidencia de URLs contra los patrones de receta usa un autómata lineal en vez de una RegExp. Con varios comodines en un segmento la RegExp retrocedía de forma polinómica (12 comodines y una ruta de 40 caracteres: 3,1 s); ahora tarda menos de 100 ms con rutas de 100 000 caracteres y conserva la semántica del comodín (L12).
