---
version_bump: patch
section: Fixed
---

### Fixed

- Dependency Audit bloqueaba todas las PR por GHSA-wp8c-jm64-5g84 (high) en `parse5@8.0.1`, que arrastra `jsdom` (desarrollo) en Sonora. El lockfile pnpm sube a `parse5@8.1.1`, y con él `entities` 8.0.0 a 9.0.0, que parse5 exige. Sin excepción nueva ni override permanente.
