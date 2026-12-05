---
version_bump: patch
section: Fixed
---

### Fixed

- Guards (HOLD de Codex sobre la PR #1775, revisión r1): el respaldo de `block-force-push` dejaba pasar un push a `main`/`master` con refspec dentro de un `echo` canalizado a un intérprete (`echo 'git push origin HEAD:main' | sh`, `x:refs/heads/main`, `refs/heads/main`, `+HEAD:main`, con `eval` o con `git -C`); ahora el puerto TS lo bloquea y el parche del hook bash está en `parches/fix1775-forcepush.patch`. `main-fix` y `feature/main` siguen pasando.
- `savia-control.py`: la defensa de marca temporal ya no descarta toda raíz de `TMPDIR` que contiene el repo. El repo no es temporal por estar bajo esa raíz, pero un `control_dir` que cuelga de ella (hermano del repo) sí lo es y se rechaza con código 2. Se elimina una definición duplicada de `narrow`.
