---
version_bump: minor
section: Added
---

### Added

- Regla de parada de ciclos documentales (`docs/rules/domain/document-cycle-stop.md`): una versión nueva de un documento o spec solo se redacta con dato nuevo, consumidor nuevo, decisión humana, errata o seguridad; si no, el ciclo se para y solo la persona con autoridad lo reabre. Nuevo aviso `scripts/document-cycle-check.sh` (advisory en `validate-ci-local.sh`, también en `--quick`) para enmiendas de spec fechadas desde el 2026-11-28 sin «Motivo de la versión:».
