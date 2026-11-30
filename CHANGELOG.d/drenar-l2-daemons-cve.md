---
version_bump: patch
section: Security
---
- **`scripts/always-on/detectors/dependency-cve-watch.sh`**: los recuentos de npm audit, pip-audit y trivy se calculan con un programa Python constante y se validan con `lib/uint.sh`; una salida no analizable o un recuento no entero sale como `errors` con `triggered: true`, nunca como «0 vulnerabilidades». Se usa la salida de npm audit y pip-audit también cuando salen con código 1 (hay hallazgos), que antes acababa en 0. La salida JSON se arma por argv (lecciones L2 y L8).
- **`scripts/ensure-daemons-auth.sh`**: alias y rutas (cuentas, estado) van por argv a programas constantes; resuelve `python3` o `python`, y con `source` solo carga funciones.
- **`scripts/pm-backend-health.sh`**: proyecto, org, notas y banderas pasan por el entorno a un programa constante; una comilla ya no rompe el JSON ni ejecuta código.
- **`tests/test-daemons-cve-argv.bats`**: 12 casos con stubs de npm, pip-audit, trivy, curl y sleep; sin red ni daemons reales.
