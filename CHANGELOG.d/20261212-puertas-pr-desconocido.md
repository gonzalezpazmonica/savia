---
version_bump: patch
section: Fixed
---

Dos puertas de PR dejaban pasar un escaneo que no había podido medir. La puerta G7 de pr-plan daba «0 violations» si el escáner de confidencialidad devolvía «desconocido» (diff ilegible, hueco): ahora exige salida 0 y resultado «clean», y lanza el escáner con `SAVIA_GATE_UNKNOWN=block`. La comprobación de secretos de validate-ci-local daba PASS cuando grep fallaba al leer un fichero: ahora falla. Quedan pendientes de decisión de diseño: bloquear por defecto cuando falta gitleaks en el gate previo al envío, y inspeccionar contenido comprimido o codificado en el escáner.
