---
version_bump: patch
section: Fixed
---

### Fixed

- `grounding-verify.sh` (auditoría verificación de hechos, revisión r1): un `grounded_on` o `groundings[].id` con salto de línea (`"a\nb"`) se troceaba y cada trozo se comparaba por separado, dando PASS con un id que no existe en el trace. Ahora la comparación entera se hace dentro de jq, sin trocear. Además se rechazan los registros del trace que no son objetos (`[1,2]`, `"x"`).
- `verification-middleware.sh` (mismo informe, P1-3): un fichero de test que solo mencionaba el nombre de la fuente (por ejemplo `// UserController`) contaba como test aprobado. Ahora exige además al menos un marcador de caso o aserción (`it(`, `test(`, `@test`, `[Fact]`, `def test_`, `assert`…). No ejecuta la suite real: eso es una decisión de diseño por lenguaje, sin cerrar.
