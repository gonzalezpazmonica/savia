---
version_bump: patch
section: Fixed
---

### Fixed

- Aislamiento entre proyectos y guard de rutas de credenciales: ahora resuelven el destino real (ruta relativa, componentes `..` y enlaces simbólicos) antes de decidir, deniegan entradas que no se pueden analizar (JSON inválido, o una escritura sin ruta evaluable), y una excepción autorizada ya no pasa si falla su registro de auditoría. El aislamiento solo protege directorios de proyecto existentes, comparados por su ruta real (un proyecto enlazado fuera de `projects/` también cuenta), así que leer `projects/README.md` o crear un proyecto nuevo no se bloquea. Las excepciones `tests/` y `docs/` del guard de credenciales se miden desde la raíz del repo del destino, no desde cualquier carpeta ancestro. Una variable `SAVIA_PAT_BLOCK` con un valor inesperado ya no apaga la protección; solo `off` lo hace. Los tests quedan en `tests/test-aislamiento-rutas-aud3.bats`. Pendiente de decisión de la operadora: el aislamiento no cubre aún el acceso por Bash.
