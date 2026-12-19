---
version_bump: patch
section: Fixed
---

### Fixed

- Guards (HOLD de Codex sobre la PR #1775): el respaldo de `block-force-push` (bash y TS) exigía `git push` pegado, y `echo 'git -C dir push --force origin feat' | sh` pasaba; ahora admite las opciones globales de git (`-C`, `-c`, `--git-dir`, `--work-tree`, `--no-pager`…) entre `git` y la subórden en todas las reglas del respaldo (push, reset, checkout, rebase) y en la mención de `--all`. `unwrapSandbox` (tres copias: hooks bash, plugin TS y savia-gates) solo reconocía `-c '…'`; ahora desenvuelve también `-c "…"` y `-lc`, de modo que `bwrap … bash -c "sudo apt install x"` se bloquea.
