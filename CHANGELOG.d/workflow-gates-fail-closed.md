---
version_bump: patch
section: Fixed
---

### Fixed

- SE-468 AC5: el detector de vacuidad de gates de workflow falla cerrado: un registro `workflow-gates.tsv` ausente o sin entradas es un hallazgo W0 (salida 3) y `validate-ci-local.sh` ya no omite el gate ni da PASS sin ningún gate cubierto
