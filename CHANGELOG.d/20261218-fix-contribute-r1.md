---
version_bump: patch
section: Security
---
- **contribute.sh (revisión r1, P1)**: la validación de privacidad ya no distingue mayúsculas en `confidencial` ni en las rutas y ficheros excluidos por el protocolo de comunidad (`Confidencial`, `Decision-Log.md`, `TOKEN.PAT` se saltaban la puerta). Los niveles `N2/N3/N4` siguen en mayúscula para no dar falsos positivos con `-n2`.
- **contribute.sh (r1, P2)**: las labels de `issue` se validan (solo letras, números, coma, guion, guion bajo, dos puntos y espacio) y pasan por `validate_privacy` antes de salir a GitHub.
