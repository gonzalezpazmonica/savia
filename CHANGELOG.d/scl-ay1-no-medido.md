---
version_bump: patch
section: Fixed
---

### Fixed

- SCL-001 (AY-1): en la promoción de lecciones una métrica ausente cuenta como «no medido». `learning-lifecycle.sh` registra `metric: "no medido"` con el motivo de la persona cuando `canary → active` llega sin las dos métricas numéricas (sigue saliendo con 5 y sin tocar la lección) y `metric: "medido"` cuando las trae. `meta-recalibra-ledger.sh` deja de contar como acierto de calibración las activaciones sin métrica y los intentos rechazados, y los reporta como `no_medido`.
