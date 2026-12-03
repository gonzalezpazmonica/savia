---
version_bump: patch
section: Fixed
---

### Fixed

- `tests/test-overnight-loop-uint-env.bats` ejecuta el bucle nocturno en un repo temporal con su propio plano de control (banco `fixtures/savia-control/setup`). Antes usaba el script del repo y consultaba el plano de control real de `~/.savia`: con el plano parado, el caso positivo fallaba y el test dependía del estado de la máquina.
