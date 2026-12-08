---
version_bump: patch
section: Security
---

### Security

- G2 cierra el entorno (HOLD #1796 r3): fuera del modo de prueba ignora y rechaza `G2_PYTHON`, `G2_GH` y `G2_GIT` (error que falla cerrado, sin ejecutar el falso). El modo de prueba solo existe con `G2_TEST_DIR`, un directorio propio y sin escritura ajena bajo `TMPDIR`, y las rutas deben resolver dentro de él. `python3`, `gh` y `git` se resuelven solo en `/usr/bin` y `/usr/local/bin`. Se documenta el límite: un proceso con el mismo usuario puede modificar cualquier comprobación local; la autoridad real es el permiso de GitHub más el grant de la operadora, y la credencial separada de SE-488 es la solución de fondo.
