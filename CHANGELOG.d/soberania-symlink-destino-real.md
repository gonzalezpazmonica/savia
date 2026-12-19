---
version_bump: patch
section: Security
---
- **Gates de soberanía (`.opencode/plugins/guards/data-sovereignty-gate.ts`, parche pendiente para `.claude/hooks/data-sovereignty-gate.sh`)**: las exenciones por ruta (destino ignorado por git, `tests/hooks/`, `.opencode/*`, privados, shield) se juzgan ahora sobre el destino real, con los symlinks resueltos componente a componente (también en rutas aún inexistentes y enlaces colgantes). Antes `git check-ignore` y los `case` miraban la ruta léxica: un enlace ignorado bajo `projects/*` hacia un fichero público versionado dejaba omitir el clasificador, igual que un enlace bajo `tests/hooks/`. Una cadena de enlaces sin fin o sin resolutor escanea. Hallazgo P1 de Codex (fusión 9); pruebas en bun y bats.
