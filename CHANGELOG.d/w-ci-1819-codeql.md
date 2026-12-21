---
version_bump: patch
section: Security
---

### Security

- `scripts/savia-domains-cupulas.py`: al rechazar un catálogo que no acredita `confidentiality: N1` ya no escribe en el log el valor declarado (alerta CodeQL `py/clear-text-logging-sensitive-data`).
- Cuatro suites exigidas por la PR dejan de depender del entorno de quien las lanza (ancestro agente, rama `main` local, vault gitignored y un fixture sin resultado de gate) y pasan en CI sin `skip`.
