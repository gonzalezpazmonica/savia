---
version_bump: patch
section: Security
---

### Security

- `scripts/savia-domains-cupulas.py`: al rechazar un catálogo que no acredita `confidentiality: N1` ya no escribe en el log el valor declarado (alerta CodeQL `py/clear-text-logging-sensitive-data`).
