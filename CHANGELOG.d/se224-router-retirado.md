---
version_bump: patch
section: Removed
---

### Removed

- Se retira (#1792) el hook `output-effort-router.sh` (SE-224, Slice 2): nunca tuvo efecto, porque un hook no puede cambiar el esfuerzo de la llamada ni su salida llega al modelo. Se quitan su registro en Claude Code y en los demás runtimes, su fila de enrutado y sus tests; el sentinel de la Slice 1 se conserva.

