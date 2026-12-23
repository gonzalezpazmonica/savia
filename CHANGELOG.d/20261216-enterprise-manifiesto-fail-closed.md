---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría Codex de `lib/enterprise-helpers`: `enterprise_enabled` distingue tres estados (0 activado, 1 deshabilitado o manifiesto ausente, 2 manifiesto presente pero ilegible o con JSON inválido, con mensaje a stderr) en vez de convertir el error en «módulo deshabilitado». El guard de egress (`network-egress-guard.sh`, único llamador) debe tratar el 2 como bloqueo. `enterprise-migrate.sh check` sale con código 1 cuando `compatible` es falso; su único consumidor (SE-010-03) espera 0 solo con instalación compatible.
