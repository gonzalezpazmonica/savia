---
version_bump: minor
section: Changed
---

### Changed

- SE-466 S3/S4: el job `dependency-audit` sale en rojo ante avisos nuevos. `scripts/osv-lockfile-audit.py --fail-on high --baseline docs/security/osv-baseline.json --ratchet-base FETCH_HEAD` sustituye los `npm audit || true`, `pip list --outdated || true` y `continue-on-error` del job `dependency-audit` de `ci.yml` y de `dependency-audit.yml`. Sale 1 ante avisos altos, críticos o sin severidad sin excepción vigente; cada excepción lleva id, motivo con prefijo («no alcanzable:», «sin versión corregida:», hasta 180 días; «pendiente de subida:», hasta 90 días) y caducidad, y una caducada vuelve a bloquear; red, OSV o línea base rota salen 2 (falla cerrado). Ratchet: una excepción nueva o una caducidad ampliada respecto a la rama destino sale 1 con «requiere revisión humana». La línea base recoge como deuda pendiente de S2/S5 solo los 40 avisos altos que siguen vigentes el 2026-12-05; las excepciones del 2026-11-28 que las subidas de versión ya dejaron sin aviso se han retirado, para que no preautoricen su vuelta y la persona que revise tenga que aprobar solo la deuda real. Checkout sin credenciales y `contents: read`.
- El check no está entre los checks requeridos de main: informa en rojo, pero no impide fusionar hasta que la operadora lo añada a los checks requeridos de la protección de rama.
