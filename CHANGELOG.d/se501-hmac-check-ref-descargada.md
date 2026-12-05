### Fixed

- `scripts/workflow-hmac-check.py` (SE-501 AC-6): en un workflow `pull_request_target`, un paso posterior que usa la ref descargada por el paso de datos (`git checkout refs/remotes/pr/head`, `switch`, una acción con `ref:`, un guion con la ref por env) ya es hallazgo `pr-head`. Único consumo permitido: un paso `bats base/tests/<fichero>.bats` que recibe la ref solo como valor exacto de una variable de entorno (control-epoch). Test negativo en `tests/test-se501-derived.bats`. Límite conocido: una ref construida por concatenación de variables no se detecta.
